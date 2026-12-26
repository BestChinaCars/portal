import 'dart:io';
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
import 'package:fl_clash/views/dashboard/portal_direct_bus.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

/// Pixel proof on the real hero layout: each independent side trace runs
/// beside the viewport, meets its card at side-centre and enters its own
/// corner button from below. PNGs land in build/ui-proof/.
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

  testWidgets('individual side wires are visible on the real layout', (
    tester,
  ) async {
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
      final container = ProviderContainer(
        overrides: [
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
        ],
      );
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
      container
          .read(patchClashConfigProvider.notifier)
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

      final busPaint = find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.painter is PortalDirectBusPainter,
      );
      expect(busPaint, findsOneWidget);
      final geometry =
          (tester.widget<CustomPaint>(busPaint).painter!
                  as PortalDirectBusPainter)
              .geometry;
      expect(geometry.leftLanes, hasLength(1));
      expect(geometry.rightLanes, hasLength(1));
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
      bool laneInkNear(double x, double y) {
        final xp = (x * scale).round();
        final yp = (y * scale).round();
        for (var xx = xp - 2; xx <= xp + 2; xx++) {
          for (var yy = yp - 2; yy <= yp + 2; yy++) {
            if (xx < 0 || yy < 0 || xx >= image.width || yy >= image.height) {
              continue;
            }
            final offset = (yy * image.width + xx) * 4;
            final colors = [
              raw.getUint8(offset),
              raw.getUint8(offset + 1),
              raw.getUint8(offset + 2),
            ];
            if (colors.reduce((a, b) => a > b ? a : b) -
                    colors.reduce((a, b) => a < b ? a : b) >=
                45) {
              return true;
            }
          }
        }
        return false;
      }

      // The corner buttons sit flush with the screen's own edges.
      expect(geometry.settingsRect.left, 0);
      expect(geometry.subscriptionsRect.right, closeTo(size.width, 0.01));

      for (final lane in [...geometry.leftLanes, ...geometry.rightLanes]) {
        expect(lane.path.first, lane.cardCenter);
        expect(lane.path.last.dy, lane.hubRect.bottom);
        final centreY = lane.cardCenter.dy;
        expect(
          laneInkNear(lane.railX, centreY - 5),
          isTrue,
          reason: 'width ${size.width}: vertical edge trace at ${lane.railX}',
        );
        expect(
          laneInkNear(lane.railX, centreY),
          isTrue,
          reason: 'width ${size.width}: knee meets its own card',
        );
        expect(
          lane.path.last.dx,
          lane.railX,
          reason: 'width ${size.width}: trace enters the button vertically',
        );
        expect(
          laneInkNear(lane.railX, lane.hubRect.bottom + 1),
          isTrue,
          reason: 'width ${size.width}: trace enters corner button below',
        );
      }
      // The owner removed the upward sprouts from Apps and Connections:
      // every drawn bus point stays at or below its corner button.
      for (final lane in [...geometry.leftLanes, ...geometry.rightLanes]) {
        expect(lane.path.every((p) => p.dy >= lane.hubRect.bottom), isTrue);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    }
  });
}
