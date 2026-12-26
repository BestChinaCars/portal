import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../helpers/scratch_temp.dart';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart' show routedOutbound;
import 'package:fl_clash/core/portal_feed.dart' show FeedStrikes;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/ip_quality.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/hero.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

/// Pixel proof on the real hero layout: the DIRECT serial bus enters the hub
/// button's exact bottom-centre, the outgoing channel exits its left side,
/// elbows and runs out through the top edge of the visible interface, and
/// the bus rail hugs the right side of the direct column. Every assertion
/// reads the actual rendered pixels; PNGs land in build/ui-proof/.
class _RecordingSetupAction extends SetupAction {
  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) {
    ref.read(runTimeProvider.notifier).value = running ? 1 : null;
    return Future.value(true);
  }
}

class _Ips extends OutboundIpProbe {
  @override
  void refresh(Iterable<String> targets) {}

  @override
  RoutedProbeState<String, IpInfo> build() => const RoutedProbeState({
    routedOutbound: ProbeEntry(
      phase: ProbePhase.fresh,
      value: IpInfo(ip: '203.0.113.9', countryCode: 'GB'),
    ),
  });

  @override
  void watch(String target) {}

  @override
  void unwatch(String target) {}
}

Group _group(String name) => Group(
  type: GroupType.Selector,
  name: name,
  hidden: false,
  now: 'Node $name',
  all: [Proxy(name: 'Node $name', type: 'ss')],
);

void main() {
  setUpAll(() async {
    final home = scratchTempDir('bus-proof');
    addTearDown(() => trashDir(home));
    await useAppPaths(home);
  });

  testWidgets('the DIRECT bus is visible pixel-perfect on the real layout', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    for (final size in const [Size(450, 900), Size(1280, 800)]) {
      const profile = Profile(
        id: 1,
        type: ProfileType.url,
        url: 'https://sub.example.com/abc',
        label: 'P1',
        autoUpdateDuration: Duration.zero,
        providerHeaders: {},
      );
      final container = ProviderContainer(overrides: [
        initProvider.overrideWithBuild((_, _) => true),
        panelLogoPathProvider.overrideWith((_, _) async => null),
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        outboundIpProbeProvider.overrideWith(_Ips.new),
        ipQualityProvider.overrideWith(
          (_, ip) async => IpQuality(
            ip: ip,
            source: IpQualitySource.ipInfo,
            type: IpType.residential,
            organization: 'Example',
            asn: 64500,
          ),
        ),
        setupActionProvider.overrideWith(_RecordingSetupAction.new),
        suspendProvider.overrideWithValue(false),
        viewSizeProvider.overrideWithBuild((_, _) => size),
        portalAvailabilityProvider.overrideWith(
          (ref) => (
            engine: (
              available: true,
              strikes: const FeedStrikes(),
              reason: '',
            ),
            xray: (available: true, strikes: const FeedStrikes(), reason: ''),
          ),
        ),
      ]);
      addTearDown(container.dispose);
      globalState.container = container;
      container.listen(currentProfileIdProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = profile.id;
      container.listen(groupsProvider, (_, _) {});
      container.read(groupsProvider.notifier).value = indexGroupMembers([
        _group('Panel Filter'),
        _group('Chat'),
      ]);
      container.read(runTimeProvider.notifier).value = 1;
      container.read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.rule));
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        TrackerInfo(
          id: 'direct-a',
          start: now,
          metadata: const Metadata(),
          chains: const ['DIRECT', 'Panel Filter'],
          rule: 'MATCH',
          rulePayload: '',
        ),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        TrackerInfo(
          id: 'portal-b',
          start: now,
          metadata: const Metadata(),
          chains: const ['Node Chat', 'Chat'],
          rule: 'MATCH',
          rulePayload: '',
        ),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({
        'direct-a': (upload: 4096, download: 2048),
        'portal-b': (upload: 1024, download: 0),
      }, now);

      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(
            locale: Locale('en'),
            child: PortalVisualFocusScope(
              child: Scaffold(body: HeroDashboard()),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Measured anchors, in logical pixels.
      final hub = tester.getRect(
        find.ancestor(
          of: find.text('Direct'),
          matching: find.byType(InkWell),
        ).first,
      );
      final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
      final heroElement = tester.element(find.byType(HeroDashboard));

      final image = (await tester.runAsync(() async {
        final captured = await captureImage(heroElement);
        final bytes = await captured.toByteData(format: ui.ImageByteFormat.png);
        final dir = Directory('build/ui-proof');
        dir.createSync(recursive: true);
        File(
          '${dir.path}/hero-bus-${size.width.round()}.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        return captured;
      }))!;
      addTearDown(image.dispose);
      final raw = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      final scale = image.width / size.width;
      int r(int x, int y) => raw.getUint8(((y * image.width + x) * 4));
      int g(int x, int y) => raw.getUint8(((y * image.width + x) * 4 + 1));
      int b(int x, int y) => raw.getUint8(((y * image.width + x) * 4 + 2));
      int distance((int, int, int) a, (int, int, int) c) =>
          (a.$1 - c.$1).abs() + (a.$2 - c.$2).abs() + (a.$3 - c.$3).abs();
      (int, int, int) rgbAt(double x, double y) {
        final xp = (x * scale).round();
        final yp = (y * scale).round();
        return (r(xp, yp), g(xp, yp), b(xp, yp));
      }

      // The DIRECT lane green (0xFF00F5A0) has a near-zero red channel, so
      // the cable reads as a red drop against any theme, light or dark.
      bool cableAt(double x, double y) {
        final xp = (x * scale).round();
        final yp = (y * scale).round();
        final rv = r(xp, yp);
        final gv = g(xp, yp);
        return rv < 160 && gv > rv + 40;
      }

      bool anyCable(Iterable<(double, double)> points) =>
          points.any((point) => cableAt(point.$1, point.$2));

      // Any saturated lane ink: a card link carries the card's own lane
      // colour, not necessarily the DIRECT green.
      bool laneInkAt(double x, double y) {
        final xp = (x * scale).round();
        final yp = (y * scale).round();
        final rgb = [r(xp, yp), g(xp, yp), b(xp, yp)];
        return rgb.reduce(math.max) - rgb.reduce(math.min) >= 60;
      }

      bool anyLaneInk(Iterable<(double, double)> points) =>
          points.any((point) => laneInkAt(point.$1, point.$2));

      // The inlet enters the exact bottom-centre of the hub button and runs
      // down from it.
      final inletPoints = <(double, double)>[
        for (var dy = 1; dy <= 6; dy++) (hub.center.dx, hub.bottom + dy),
      ];
      expect(anyCable(inletPoints), isTrue,
          reason: 'width ${size.width}: bus must enter the hub bottom-centre');

      // The outgoing channel exits the hub's LEFT side (horizontal run just
      // left of the button), elbows and rises through the top edge of the
      // visible interface (y == 0).
      final runPoints = <(double, double)>[
        for (var dx = 3; dx <= 10; dx++) (hub.left - dx, hub.center.dy),
      ];
      final risePoints = <(double, double)>[
        for (var dx = 4; dx <= 14; dx += 2)
          for (var dy = 2.0; dy <= hub.center.dy - 8; dy += 6)
            (hub.left - dx, dy),
      ];
      final topPoints = <(double, double)>[
        for (var dx = 4; dx <= 14; dx++) (hub.left - dx, 0),
        for (var dx = 4; dx <= 14; dx++) (hub.left - dx, 1),
      ];
      expect(anyCable(runPoints), isTrue,
          reason: 'width ${size.width}: channel must leave the left side');
      expect(anyCable(risePoints), isTrue,
          reason: 'width ${size.width}: channel must rise vertically');
      expect(anyCable(topPoints), isTrue,
          reason: 'width ${size.width}: channel must exit the interface top');

      // The DIRECT hub renders as a real button: an opaque fill distinct
      // from the page behind it and a visible border along its edge.
      final fill = rgbAt(hub.left + 5, hub.center.dy);
      final outside = rgbAt(hub.center.dx, hub.top - 6);
      expect(distance(fill, outside), greaterThanOrEqualTo(30),
          reason: 'width ${size.width}: hub must have a visible fill');
      var borderContrast = 0;
      for (var dy = -1.0; dy <= 2.0; dy += 0.5) {
        final sample = rgbAt(hub.center.dx, hub.top + dy);
        final contrast = distance(sample, fill);
        if (contrast > borderContrast) borderContrast = contrast;
      }
      expect(borderContrast, greaterThanOrEqualTo(80),
          reason: 'width ${size.width}: hub must have a visible border');

      // The bus rail hugs the right side of the direct column, clear of the
      // portal disc, with each card's stub plugging in.
      final railX = circuitRect.right - 2;
      // The rail runs from just below the hub (circuit top - 4) down to the
      // lowest direct card's stub, inside the circuit's top rows.
      final railPoints = <(double, double)>[
        for (var dy = -4.0; dy <= 24; dy += 4) (railX, circuitRect.top + dy),
        (railX - 3, circuitRect.top + 23),
      ];
      expect(anyCable(railPoints), isTrue,
          reason: 'width ${size.width}: the rail must run down the right side');

      // Each DIRECT card's link leaves the exact centre of its long bottom
      // horizontal edge: the pixels just under that centre are cable.
      final probeLayout = PortalCircuitLayout(
        width: circuitRect.width,
        flows: const [],
      );
      final cardWidth = probeLayout.cardWidth;
      final directCard = Rect.fromLTWH(
        circuitRect.left +
            circuitRect.width -
            cardWidth -
            PortalCircuitLayout.cardGap,
        circuitRect.top + PortalCircuitLayout.rowTop,
        cardWidth,
        PortalCircuitLayout.cardHeight,
      );
      final exitPoints = <(double, double)>[
        (directCard.center.dx, directCard.bottom + 0.5),
        (directCard.center.dx, directCard.bottom + 1.0),
      ];
      expect(anyLaneInk(exitPoints), isTrue,
          reason:
              'width ${size.width}: direct card link must leave the horizontal-edge centre');

      // The lane never crosses the portal disc's interior: the disc's right
      // rim band must not carry the cable's dark-red signature.
      final discCenter = Offset(
        circuitRect.center.dx,
        circuitRect.top + PortalCircuitLayout.portalCenterYDefault,
      );
      final rimX = discCenter.dx + PortalCircuitLayout.portalRadius - 8;
      final rimPoints = <(double, double)>[
        for (var dy = -12; dy <= 12; dy += 4) (rimX, discCenter.dy + dy),
      ];
      expect(anyCable(rimPoints), isFalse,
          reason: 'width ${size.width}: no bus pixel may touch the disc');

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    }
  });
}
