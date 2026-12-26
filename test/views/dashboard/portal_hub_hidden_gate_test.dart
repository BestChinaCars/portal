import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart' show routedOutbound;
import 'package:fl_clash/core/portal_feed.dart' show FeedStrikes;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/ip_quality.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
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
import '../../helpers/scratch_temp.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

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

Group _group(String name, List<String> proxies, {String? now}) => Group(
  type: GroupType.Selector,
  name: name,
  hidden: false,
  now: now,
  all: [for (final proxy in proxies) Proxy(name: proxy, type: 'ss')],
);

void main() {
  setUpAll(() async {
    final home = scratchTempDir('hub-hidden-gate');
    addTearDown(() => trashDir(home));
    await useAppPaths(home);
  });

  testWidgets(
    'the DIRECT hub ignores traffic while the shared visual gate is hidden',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      var now = DateTime.now();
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
          portalFilterClockProvider.overrideWithValue(() => now),
          viewSizeProvider.overrideWithBuild(
            (_, _) => const Size(450, 900),
          ),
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
      container.read(currentProfileIdProvider.notifier).value = 1;
      container.listen(groupsProvider, (_, _) {});
      container.read(groupsProvider.notifier).value = indexGroupMembers([
        _group('Panel Filter', ['Node A'], now: 'Node A'),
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
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        TrackerInfo(
          id: 'real',
          start: now,
          metadata: const Metadata(),
          chains: const ['DIRECT', 'Panel Filter'],
          rule: 'MATCH',
          rulePayload: '',
        ),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'real': (upload: 4096, download: 2048)}, now);
      tester.view.physicalSize = const Size(450, 900);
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

      final hub = find.ancestor(
        of: find.text('Direct'),
        matching: find.byWidgetPredicate(
          (widget) => widget is SizedBox && widget.width == 52 && widget.height == 48,
        ),
      );
      expect(find.descendant(of: hub, matching: find.text('Direct')), findsOneWidget);
      expect(
        find.descendant(of: hub, matching: find.text('6.0 KB/s')),
        findsOneWidget,
      );

      // Minimize the window: the shared gate closes (TickerMode off).
      container.read(portalWindowVisualProvider.notifier).setVisible(false);
      await tester.pump();
      await tester.pump();
      final hubBefore = tester.element(hub).widget;

      // Traffic keeps arriving while hidden. The hub must not rebuild from
      // the hidden wake-up and must keep its last painted rate.
      final stateBefore = container.read(portalFlowProvider);
      now = now.add(const Duration(seconds: 1));
      final outcome = sink.onTraffic({
        'real': (upload: 4096 + 8192, download: 2048 + 4096),
      }, now);
      expect(outcome.moved, isTrue, reason: 'the ledger still records traffic');
      expect(
        container.read(portalFlowProvider),
        greaterThan(stateBefore),
        reason: 'the flow provider still notifies its listeners',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(
        identical(tester.element(hub).widget, hubBefore),
        isTrue,
        reason: 'hidden traffic must not rebuild the DIRECT hub button',
      );
      expect(
        find.descendant(of: hub, matching: find.text('6.0 KB/s')),
        findsOneWidget,
        reason: 'the hidden hub keeps its last painted rate',
      );

      // Restoring the window rehydrates the hub from the ledger, including
      // the traffic that arrived while hidden.
      container.read(portalWindowVisualProvider.notifier).setVisible(true);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.descendant(of: hub, matching: find.text('12.0 KB/s')),
        findsOneWidget,
        reason: 'a restored window reads the latest DIRECT rate',
      );
      final visibleBefore = tester.element(hub).widget;
      now = now.add(const Duration(seconds: 1));
      sink.onTraffic({
        'real': (upload: 4096 + 8192 + 10240, download: 2048 + 4096),
      }, now);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(
        identical(tester.element(hub).widget, visibleBefore),
        isFalse,
        reason: 'visible traffic still rebuilds the hub',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
