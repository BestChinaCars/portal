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

  // The superseded bottom-centre DIRECT spine is exercised as independent
  // side-edge traces in portal_side_bus_contract_test.dart. This integration
  // suite continues to cover card focus, detail panels and portal gestures.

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
        container
            .read(appSettingProvider.notifier)
            .update(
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
        // Network mode never overlays a selected filter icon on the portal.
        expect(centerIcon(), findsNothing);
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
          reason:
              '$size $kind: the centre icon must stay absent after a card tap',
        );

        // 3. Tap outside blank space: only visual focus clears; routing
        // facts and the selected group stay put; no mark returns.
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
          findsNothing,
          reason:
              '$size $kind: clearing focus never restores a network filter icon',
        );

        // 4. Select Beta again and open its pinned detail panel by long press.
        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Beta');
        expect(centerIcon(), findsNothing);
        await tester.longPressAt(tester.getCenter(card('Beta')), kind: kind);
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
        expect(centerIcon(), findsNothing);
        expect(tester.takeException(), isNull);
        await close(tester);
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );
}
