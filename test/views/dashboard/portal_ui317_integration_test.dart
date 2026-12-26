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
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:fl_clash/views/tutorial/portal_tutorial.dart';
import 'package:fl_clash/widgets/widgets.dart' show CommonTargetIcon;
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/scratch_temp.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

const _icon =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

PortalFilterFlow _flow(
  String name, {
  int bps = 0,
  bool active = false,
  bool reserved = false,
  PortalFilterTarget target = PortalFilterTarget.portal,
}) => PortalFilterFlow(
  name: name,
  bytesPerSecond: bps,
  uploadBytesPerSecond: bps,
  downloadBytesPerSecond: 0,
  active: active,
  reserved: reserved,
  target: target,
  openConnections: 0,
);

List<PortalFilterFlow> _directFlows() => [
  _flow('DIRECT', bps: 6144, active: true, target: PortalFilterTarget.direct),
  for (var i = 1; i <= 2; i++)
    _flow(
      'Direct$i',
      bps: 1024 * i,
      active: true,
      target: PortalFilterTarget.direct,
    ),
  for (var i = 1; i <= 2; i++) _flow('Portal$i', bps: 512, active: true),
];

/// Mirrors the production overlay frame: 16 px page margin, 8 px top inset,
/// a 48 px header row and an 8 px gap above the circuit.
PortalDirectBusGeometry _geometryAt(double bodyWidth) {
  const circuitLeft = 16.0;
  const circuitTop = 64.0;
  final width = bodyWidth - circuitLeft * 2;
  final hubLeft = bodyWidth - 16 - 48 - 48;
  return PortalDirectBusGeometry(
    width: width,
    circuitLeft: circuitLeft,
    circuitTop: circuitTop,
    circuitBottom: circuitTop + PortalCircuitLayout.height,
    flows: _directFlows(),
    hubRect: Rect.fromLTWH(hubLeft, 8, 48, 48),
  );
}

double _distanceToPolyline(List<Offset> polyline, Offset point) {
  var best = double.infinity;
  for (var i = 0; i < polyline.length - 1; i++) {
    final a = polyline[i];
    final b = polyline[i + 1];
    final ab = b - a;
    final lengthSquared = ab.dx * ab.dx + ab.dy * ab.dy;
    final t = lengthSquared < 1e-9
        ? 0.0
        : (((point.dx - a.dx) * ab.dx + (point.dy - a.dy) * ab.dy) /
                  lengthSquared)
              .clamp(0.0, 1.0);
    final closest = a + ab * t;
    final distance = (point - closest).distance;
    if (distance < best) best = distance;
  }
  return best;
}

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

Profile _profile() => const Profile(
  id: 1,
  type: ProfileType.url,
  url: 'https://sub.example.com/abc',
  label: 'P1',
  autoUpdateDuration: Duration.zero,
  providerHeaders: {},
);

Group _group(String name, List<String> proxies, {String? now, String? icon}) =>
    Group(
      type: GroupType.Selector,
      name: name,
      hidden: false,
      now: now,
      icon: icon ?? '',
      all: [for (final proxy in proxies) Proxy(name: proxy, type: 'ss')],
    );

void main() {
  setUpAll(() async {
    final home = scratchTempDir('hero-ui317-integration');
    addTearDown(() => trashDir(home));
    await useAppPaths(home);
  });

  test('the DIRECT bus anchor and the router lamps share the seam cleanly', () {
    // A's public seam contract and B's bottom-centre lamp cluster must agree.
    expect(PortalDirectBusGeometry.directCardLinkEdge, PortalCardEdge.bottom);
    // Half of the 3.2 px stub stroke painted by PortalDirectBusPainter.
    const stubHalfWidth = 3.2 / 2;
    for (final bodyWidth in [320.0, 420.0, 1200.0]) {
      final geometry = _geometryAt(bodyWidth);
      final slots = geometry.directSlots;
      expect(slots, isNotEmpty, reason: 'width $bodyWidth');
      for (final slot in slots) {
        expect(slot.direct, isTrue, reason: 'width $bodyWidth');
        final cardSize = Size(slot.rect.width, slot.rect.height);
        final lamps = portalCardLampPositions(
          cardSize: cardSize,
          direct: true,
          exitRight: false,
        );
        Offset overlay(Offset local) => Offset(
          geometry.circuitLeft + slot.rect.left + local.dx,
          geometry.circuitTop + slot.rect.top + local.dy,
        );
        final download = overlay(lamps.download);
        final upload = overlay(lamps.upload);
        final anchor = geometry.stubStart(slot);
        // The anchor is the exact centre of the card's long bottom edge.
        expect(
          anchor.dx,
          closeTo(geometry.circuitLeft + slot.rect.center.dx, 0.001),
          reason: 'width $bodyWidth',
        );
        expect(
          anchor.dy,
          closeTo(geometry.circuitTop + slot.rect.bottom, 0.001),
          reason: 'width $bodyWidth',
        );
        // B's lamp pair straddles the anchor symmetrically, inset above the
        // bottom edge, both wholly inside the card.
        expect(
          (download.dx + upload.dx) / 2,
          closeTo(anchor.dx, 0.001),
          reason: 'width $bodyWidth',
        );
        expect(download.dy, closeTo(upload.dy, 0.001), reason: 'width $bodyWidth');
        expect(
          anchor.dy - download.dy,
          closeTo(portalLampCenterInset, 0.001),
          reason: 'width $bodyWidth',
        );
        expect(
          anchor.dx - download.dx,
          closeTo(portalLampPairOffset, 0.001),
          reason: 'width $bodyWidth',
        );
        expect(
          upload.dx - anchor.dx,
          closeTo(portalLampPairOffset, 0.001),
          reason: 'width $bodyWidth',
        );
        expect(
          (download - upload).distance,
          closeTo(2 * portalLampPairOffset, 0.001),
          reason: 'width $bodyWidth',
        );
        expect(
          (download - upload).distance,
          greaterThan(2 * portalLampBezelRadius),
          reason: 'width $bodyWidth: the two bezels never touch',
        );
        final cardTop = geometry.circuitTop + slot.rect.top;
        final cardBottom = geometry.circuitTop + slot.rect.bottom;
        for (final lamp in [download, upload]) {
          expect(
            lamp.dy - portalLampBezelRadius,
            greaterThan(cardTop),
            reason: 'width $bodyWidth',
          );
          expect(
            lamp.dy + portalLampBezelRadius,
            lessThanOrEqualTo(cardBottom),
            reason: 'width $bodyWidth: lamp bezel stays inside the card',
          );
        }
        // Neither the painted stub stroke nor its entry cap may overlap or
        // occlude either lamp bezel: positive clearance on the whole path.
        final path = geometry.stubPath(slot);
        expect(path.first, anchor, reason: 'width $bodyWidth');
        expect(
          path.every((point) => point.dy >= anchor.dy - 0.001),
          isTrue,
          reason: 'width $bodyWidth: the stub never climbs into the lamps',
        );
        for (final lamp in [download, upload]) {
          final clearance =
              _distanceToPolyline(path, lamp) -
              portalLampBezelRadius -
              stubHalfWidth;
          expect(
            clearance,
            greaterThan(1.0),
            reason:
                'width $bodyWidth: lamp at $lamp must stay clear of the stub '
                '(clearance $clearance px)',
          );
        }
        // The stub drops into the row gap before bending to the rail.
        expect(
          path.last.dy,
          closeTo(anchor.dy + PortalDirectBusGeometry.stubDrop, 0.001),
          reason: 'width $bodyWidth',
        );
      }
    }
  });

  testWidgets(
    'full hero sequence keeps focus through a card tap, clears on blank and closes the pinned panel',
    (tester) async {
      Future<ProviderContainer> pumpHero(
        WidgetTester tester, {
        required Size size,
      }) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        addTearDown(() {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        });
        final container = ProviderContainer(
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            panelLogoPathProvider.overrideWith((_, _) async => null),
            profilesProvider.overrideWith(() => TestProfiles([_profile()])),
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
                xray: (
                  available: true,
                  strikes: const FeedStrikes(),
                  reason: '',
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;
        container.listen(currentProfileIdProvider, (_, _) {});
        container.read(currentProfileIdProvider.notifier).value = 1;
        container.listen(groupsProvider, (_, _) {});
        container.read(groupsProvider.notifier).value = indexGroupMembers([
          _group('Auto', ['Node A'], now: 'Node A', icon: _icon),
          _group('Beta', ['Node B'], now: 'Node B', icon: _icon),
        ]);
        container.read(appSettingProvider.notifier).update(
          (s) => s.copyWith(
            portalPingRulesEnabled: false,
            portalPingXrayEnabled: false,
          ),
        );
        container.read(runTimeProvider.notifier).value = 1;
        container
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(mode: Mode.rule));
        final now = DateTime.now();
        final sink = container.read(portalFlowProvider.notifier);
        sink.onRequest(
          TrackerInfo(
            id: 'a',
            start: DateTime.utc(2026),
            metadata: const Metadata(),
            chains: const ['Node A', 'Auto'],
            rule: 'MATCH',
            rulePayload: '',
          ),
          now.subtract(const Duration(seconds: 1)),
        );
        sink.onRequest(
          TrackerInfo(
            id: 'b',
            start: DateTime.utc(2026),
            metadata: const Metadata(host: 'panel-host.example'),
            chains: const ['Node B', 'Beta'],
            rule: 'MATCH',
            rulePayload: '',
          ),
          now.subtract(const Duration(seconds: 1)),
        );
        sink.onTraffic({
          'a': (upload: 4096, download: 0),
          'b': (upload: 0, download: 2048),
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
        await tester.pump(const Duration(milliseconds: 300));
        return container;
      }

      Finder chip(String name) => find.descendant(
        of: find.byKey(tutorialKeys[TutorialTarget.chipStrip]!),
        matching: find.text(name),
      );

      Finder card(String name) => find
          .descendant(
            of: find.byType(PortalFilterCircuit),
            matching: find.text(name),
          )
          .first;

      Finder panelCopies(String name) => find.descendant(
        of: find.byType(PortalFilterCircuit),
        matching: find.text(name),
      );

      Finder centerIcon() => find.descendant(
        of: find.byType(PortalGatewayCore),
        matching: find.byType(CommonTargetIcon),
      );

      Future<void> close(WidgetTester tester) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 10));
      }

      for (final (size, kind) in [
        (const Size(450, 900), PointerDeviceKind.touch),
        (const Size(1280, 800), PointerDeviceKind.mouse),
      ]) {
        final container = await pumpHero(tester, size: size);
        // Default: the connected group's mark sits in the portal centre.
        expect(centerIcon(), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 1. Select a strip chip: visual focus lights Beta and the centre
        // yields its group mark.
        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          container.read(portalFilterFocusProvider),
          'Beta',
          reason: '$size $kind: strip selection sets visual focus',
        );
        expect(container.read(portalGroupProvider), 'Beta');
        expect(
          centerIcon(),
          findsNothing,
          reason: '$size $kind: focus replaces the centre mark',
        );
        final routing = container.read(portalSelectionProvider);
        final pending = container.read(portalPendingProvider);
        final bypass = container.read(portalBypassProvider);

        // 2. Tap a corner card (plain tap, not long press): it is interactive
        // and must keep the visual focus, so the centre icon stays absent.
        await tester.tapAt(tester.getCenter(card('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          container.read(portalFilterFocusProvider),
          'Beta',
          reason: '$size $kind: a corner card tap is not blank',
        );
        expect(container.read(portalGroupProvider), 'Beta');
        expect(
          centerIcon(),
          findsNothing,
          reason: '$size $kind: the centre icon must stay absent after a card tap',
        );

        // 3. Tap outside blank space: only the visual focus clears; routing
        // facts and the selected group stay put; the mark returns.
        final title = tester.getRect(find.text('portal-connect'));
        await tester.tapAt(
          Offset(title.right + 10, title.center.dy),
          kind: kind,
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          container.read(portalFilterFocusProvider),
          isNull,
          reason: '$size $kind: outside blank clears visual focus',
        );
        expect(container.read(portalGroupProvider), 'Beta');
        expect(container.read(portalSelectionProvider), routing);
        expect(container.read(portalPendingProvider), pending);
        expect(container.read(portalBypassProvider), bypass);
        expect(
          centerIcon(),
          findsOneWidget,
          reason: '$size $kind: the connected mark returns once focus clears',
        );

        // 4. Select Beta again and open its pinned detail panel by long press.
        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Beta');
        expect(centerIcon(), findsNothing);
        await tester.longPressAt(
          tester.getCenter(card('Beta')),
          kind: kind,
        );
        await tester.pump();
        await tester.pump();
        expect(
          panelCopies('Beta'),
          findsNWidgets(2),
          reason: '$size $kind: long press opens the pinned detail panel',
        );
        expect(
          container.read(portalFilterFocusProvider),
          'Beta',
          reason: '$size $kind: opening the panel keeps the visual focus',
        );
        expect(centerIcon(), findsNothing);

        // 5. Tap outside the pinned panel on blank space: the panel closes,
        // the blank clears visual focus, and the group selection survives.
        await tester.tapAt(
          Offset(title.right + 10, title.center.dy),
          kind: kind,
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          panelCopies('Beta'),
          findsOneWidget,
          reason: '$size $kind: an outside tap closes the pinned panel',
        );
        expect(
          container.read(portalFilterFocusProvider),
          isNull,
          reason: '$size $kind: the same outside blank clears focus',
        );
        expect(container.read(portalGroupProvider), 'Beta');
        expect(container.read(portalSelectionProvider), routing);
        expect(container.read(portalPendingProvider), pending);
        expect(container.read(portalBypassProvider), bypass);
        expect(centerIcon(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await close(tester);
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );
}
