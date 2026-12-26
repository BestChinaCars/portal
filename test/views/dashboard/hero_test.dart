
import 'dart:async';

import '../../helpers/scratch_temp.dart';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart' show routedOutbound;
import 'package:fl_clash/core/portal_feed.dart' show FeedStrikes;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/ip_quality.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/views/views.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/hero.dart';
import 'package:fl_clash/views/profiles/add.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/dashboard/portal_direct_bus.dart';
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/views/tutorial/portal_tutorial.dart';
import 'package:fl_clash/views/tutorial/tutorial_bus.dart'
    show
        TutorialBus,
        tourSimulatesSimple,
        tutorialScreenClosed,
        tutorialScreenCloser,
        tutorialScreenOpened;
import 'package:fl_clash/views/dashboard/widgets/widgets.dart';
import 'package:fl_clash/widgets/widgets.dart' show CommonTargetIcon;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/glyph_finders.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

const _ip = '203.0.113.9';

class _RecordingSetupAction extends SetupAction {
  final requests = <bool>[];

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) {
    requests.add(running);
    ref.read(runTimeProvider.notifier).value = running ? 1 : null;
    return Future.value(true);
  }
}

class _Ips extends OutboundIpProbe {
  final refreshed = <String>[];

  @override
  void refresh(Iterable<String> targets) {
    refreshed.addAll(targets);
  }

  @override
  RoutedProbeState<String, IpInfo> build() => const RoutedProbeState({
    routedOutbound: ProbeEntry(
      phase: ProbePhase.fresh,
      value: IpInfo(ip: _ip, countryCode: 'GB'),
    ),
  });

  @override
  void watch(String target) {}

  @override
  void unwatch(String target) {}
}

Profile _profile({Map<String, String> headers = const {}}) => Profile(
  id: 1,
  type: ProfileType.url,
  url: 'https://sub.example.com/abc',
  label: 'P1',
  autoUpdateDuration: Duration.zero,
  providerHeaders: headers,
);

Group _group(String name, List<String> proxies, {String? now}) => Group(
  type: GroupType.Selector,
  name: name,
  hidden: false,
  now: now,
  all: [for (final proxy in proxies) Proxy(name: proxy, type: 'ss')],
);

void main() {
  late ProviderContainer container;

  setUpAll(() async {
    final home = scratchTempDir('hero');
    addTearDown(() => trashDir(home));
    await useAppPaths(home);
  });

  void setUp_({
    List<Profile> profiles = const [],
    List<Group> groups = const [],
    bool running = false,
    String? logoPath,
    DateTime Function()? clock,
  }) {
    container = ProviderContainer(
      overrides: [
        initProvider.overrideWithBuild((_, _) => true),
        panelLogoPathProvider.overrideWith((_, _) async => logoPath),
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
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
        viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
        // The working screen's engine controls (filter strip, mode reasons) read
        // availability from the selected subscription's document. The tests seed the
        // groups directly, so treat both modes as usable: the strip then shows its
        // chips instead of the "unusable format" sentence.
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
        portalFilterClockProvider.overrideWithValue(clock ?? DateTime.now),
      ],
    );
    globalState.container = container;
    addTearDown(container.dispose);
    container.listen(currentProfileIdProvider, (_, _) {});
    container.read(currentProfileIdProvider.notifier).value =
        profiles.firstOrNull?.id;
    container.listen(groupsProvider, (_, _) {});
    container.read(groupsProvider.notifier).value = indexGroupMembers(groups);
    // No background ping loop in tests: the periodic timer would outlive the widget
    // tree and fail the pending-timer invariant.
    container.read(appSettingProvider.notifier).update(
      (s) => s.copyWith(
        portalPingRulesEnabled: false,
        portalPingXrayEnabled: false,
      ),
    );
    if (running) {
      container.read(runTimeProvider.notifier).value = 1;
    }
  }

  Future<void> pump(
    WidgetTester tester, {
    Widget? child,
    String locale = 'en',
  }) async {
    tester.view.physicalSize = const Size(450, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: Locale(locale),
          child: child ?? const Scaffold(body: HeroDashboard()),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets(
    'remaining Simple subscription keeps the work screen after legacy selection is cleared',
    (tester) async {
      setUp_(profiles: [_profile()]);
      container.read(currentProfileIdProvider.notifier).value = null;
      container
          .read(portalProfileSlotsProvider.notifier)
          .selectSimple(1, SimplePortalFormat.xray);
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.global));
      await pump(tester);
      expect(find.byType(AddProfileForm), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets('off gateway keeps action accessible but shows a timer below', (tester) async {
    setUp_(profiles: [_profile()]);
    await pump(tester);
    expect(find.text('00:00:00'), findsOneWidget);
    expect(find.text('Open portal'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('network gateway uses actual subscription filter names in corner rows', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
      _group('Other Filter', ['Node B'], now: 'Node B'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    final now = DateTime.now();
    final flow = container.read(portalFlowProvider.notifier);
    flow.onRequest(TrackerInfo(
      id: 'real', start: now, metadata: const Metadata(),
      chains: const ['Node A', 'Panel Filter'], rule: 'MATCH', rulePayload: '',
    ), now.subtract(const Duration(seconds: 1)));
    flow.onTraffic({'real': (upload: 4096, download: 0)}, now);
    await pump(tester);
    final circuit = find.byType(PortalFilterCircuit);
    expect(circuit, findsOneWidget);
    // No separate DIRECT card: the «Прямо» hub label lives in the header.
    expect(find.descendant(of: circuit, matching: find.text('DIRECT')), findsNothing);
    expect(find.text('Direct'), findsOneWidget);
    expect(find.descendant(of: circuit, matching: find.text('Panel Filter')), findsOneWidget);
    expect(find.descendant(of: circuit, matching: find.text('Other Filter')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the header hub shows the DIRECT aggregate rate and still opens connections', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    final now = DateTime.now();
    final flow = container.read(portalFlowProvider.notifier);
    flow.onRequest(TrackerInfo(
      id: 'real', start: now, metadata: const Metadata(),
      chains: const ['DIRECT', 'Panel Filter'], rule: 'MATCH', rulePayload: '',
    ), now.subtract(const Duration(seconds: 1)));
    flow.onTraffic({'real': (upload: 4096, download: 2048)}, now);
    await pump(tester);
    // The hub occupies the old connections button: label plus aggregate.
    // The rate appears twice: on the hub and on the named direct card that
    // feeds it.
    expect(find.text('Direct'), findsOneWidget);
    expect(find.text('6.0 KB/s'), findsNWidgets(2));
    // A tap still opens the connections destination: the pushed page on a
    // phone, the root page switch on a desktop.
    await tester.tap(find.text('Direct'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // The double-tap deadline delays the tap by 300 ms, so the push lands at
    // the end of the advance and the entrance builds on the next frames.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final opened = find.byType(ConnectionFeedsView).evaluate().isNotEmpty ||
        container.read(currentPageLabelProvider) == PageLabel.connections;
    expect(opened, isTrue);
    // Close the opened destination so its poll timers do not outlive the test.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    if (navigator.canPop()) {
      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the hub rate expires to zero after the direct flow goes idle', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    var now = DateTime.now();
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
    ], clock: () => now);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    final flow = container.read(portalFlowProvider.notifier);
    flow.onRequest(TrackerInfo(
      id: 'real', start: now, metadata: const Metadata(),
      chains: const ['DIRECT', 'Panel Filter'], rule: 'MATCH', rulePayload: '',
    ), now.subtract(const Duration(seconds: 1)));
    flow.onTraffic({'real': (upload: 4096, download: 2048)}, now);
    await pump(tester);
    // Live: the hub and the named direct card both show the aggregate rate.
    expect(find.text('6.0 KB/s'), findsNWidgets(2));

    // The wire goes silent. After the live window expires, the existing
    // one-second circuit refresh must bring the hub to an honest zero —
    // no new traffic event, no new timer.
    now = now.add(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0.0 KB/s'), findsNWidgets(2));
    expect(find.text('6.0 KB/s'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the bus packet ticker stops when the direct flow goes idle', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    var now = DateTime.now();
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
    ]);
    final flow = container.read(portalFlowProvider.notifier);
    flow.onRequest(TrackerInfo(
      id: 'real', start: now, metadata: const Metadata(),
      chains: const ['DIRECT', 'Panel Filter'], rule: 'MATCH', rulePayload: '',
    ), now.subtract(const Duration(seconds: 1)));
    flow.onTraffic({'real': (upload: 4096, download: 2048)}, now);
    final hubKey = GlobalKey();
    final circuitKey = GlobalKey();
    try {
      await pump(tester, child: PortalVisualFocusScope(
        child: PortalDirectBusOverlay(
          hubKey: hubKey,
          circuitKey: circuitKey,
          subscriptionFilters: const ['Panel Filter'],
          clock: () => now,
          child: Column(
            children: [
              SizedBox(key: hubKey, width: 48, height: 48),
              const SizedBox(height: 8),
              PortalFilterCircuit(
                key: circuitKey,
                subscriptionFilters: const ['Panel Filter'],
                clock: () => now,
                child: const SizedBox(width: 168, height: 204),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
      // Live: both motion consumers run their packet tickers.
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Silent wire: the shared refresh must stop the bus packets together
      // with the circuit's own lanes, with no new traffic event.
      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    }
  });

  testWidgets('the session bytes stay visible above the group mark', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      const Group(
        type: GroupType.Selector,
        name: 'Auto',
        hidden: false,
        now: 'Node 0',
        icon: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
        all: [Proxy(name: 'Node 0', type: 'ss')],
      ),
    ]);
    container.read(totalTrafficProvider.notifier).value =
        const Traffic(up: 1258291, down: 300000);
    await pump(tester);
    // The session counter stays at the top of the lit portal, and the
    // group's own art stays in the centre.
    expect(find.text('↓ 293KB · ↑ 1.2MB'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(PortalGatewayCore),
        matching: find.byType(CommonTargetIcon),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('tapping any blank space clears the visual focus only', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Auto', ['Node 0'], now: 'Node 0'),
      _group('Beta', ['Node 1'], now: 'Node 1'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    await pump(tester);
    container.read(portalGroupProvider.notifier).pick('Auto');
    container.read(portalFilterFocusProvider.notifier).select('Auto');
    await tester.pump();
    expect(container.read(portalFilterFocusProvider), 'Auto');
    // Blank space far from the strip: just right of the header title.
    final title = tester.getRect(find.text('portal-connect'));
    await tester.tapAt(Offset(title.right + 10, title.center.dy));
    await tester.pump();
    // Visual focus cleared; the group selection never moved.
    expect(container.read(portalFilterFocusProvider), isNull);
    expect(container.read(portalGroupProvider), 'Auto');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the hub label follows the app locale', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    await pump(tester, locale: 'ru');
    expect(find.text('Прямо'), findsOneWidget);
    expect(find.text('Direct'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the hub keeps the double-tap badge trick', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    await pump(tester);
    expect(container.read(portalConnectionsBadgeProvider), isFalse);
    await tester.tap(find.text('Direct'));
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('Direct'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(portalConnectionsBadgeProvider), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the lit portal shows the session transferred bytes on top, elapsed below', (tester) async {
    setUp_(profiles: [_profile()], running: true);
    container.read(totalTrafficProvider.notifier).value =
        const Traffic(up: 1258291, down: 300000);
    await pump(tester);
    // Top: the session's download+upload from the core's own counters.
    expect(find.text('↓ 293KB · ↑ 1.2MB'), findsOneWidget);
    // Bottom: the elapsed time stays.
    expect(find.textContaining(RegExp(r'^00:')), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the strip focus takes the group mark out of the portal centre', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      const Group(
        type: GroupType.Selector,
        name: 'Auto',
        hidden: false,
        now: 'Node 0',
        icon: 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
        all: [Proxy(name: 'Node 0', type: 'ss')],
      ),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    await pump(tester);
    expect(
      find.descendant(
        of: find.byType(PortalGatewayCore),
        matching: find.byType(CommonTargetIcon),
      ),
      findsOneWidget,
    );
    container.read(portalFilterFocusProvider.notifier).select('Auto');
    await tester.pump();
    // Selected: the mark leaves; the portal still shows its connected art.
    expect(
      find.descendant(
        of: find.byType(PortalGatewayCore),
        matching: find.byType(CommonTargetIcon),
      ),
      findsNothing,
    );
    expect(find.byType(PortalGatewayCore), findsOneWidget);
    container.read(portalFilterFocusProvider.notifier).clear();
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(PortalGatewayCore),
        matching: find.byType(CommonTargetIcon),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('tapping the strip blank space clears the visual focus only', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Auto', ['Node 0'], now: 'Node 0'),
      _group('Beta', ['Node 1'], now: 'Node 1'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    await pump(tester);
    tester.view.physicalSize = const Size(1280, 800);
    container.read(viewSizeProvider.notifier).value = const Size(1280, 800);
    await tester.pump();
    container.read(portalGroupProvider.notifier).pick('Auto');
    container.read(portalFilterFocusProvider.notifier).select('Auto');
    await tester.pump();
    expect(container.read(portalFilterFocusProvider), 'Auto');
    // Tap the strip's own blank area, right of the chips.
    final strip = find.byKey(tutorialKeys[TutorialTarget.chipStrip]!);
    final rect = tester.getRect(strip);
    await tester.tapAt(Offset(rect.right - 8, rect.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    // Visual focus cleared; the group selection never moved.
    expect(container.read(portalFilterFocusProvider), isNull);
    expect(container.read(portalGroupProvider), 'Auto');
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('on TV the hub stays out of focus traversal and the portal stays reachable', (tester) async {
    system.setTVForTesting(true);
    addTearDown(() => system.setTVForTesting(false));
    setUp_(profiles: [_profile()], groups: [
      _group('Auto', ['Node 0'], now: 'Node 0'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    await pump(tester);
    // The hub button is excluded from D-pad traversal on TV.
    expect(
      find.ancestor(
        of: find.text('Direct'),
        matching: find.byWidgetPredicate(
          (widget) => widget is ExcludeFocus && widget.excluding,
        ),
      ),
      findsWidgets,
    );
    // The portal connect button is still reachable and interactive: no
    // exclusion above it, and a press still starts the portal.
    final connect = find.byKey(tutorialKeys[TutorialTarget.start]!);
    expect(connect, findsOneWidget);
    expect(
      find.ancestor(
        of: connect,
        matching: find.byWidgetPredicate(
          (widget) => widget is ExcludeFocus && widget.excluding,
        ),
      ),
      findsNothing,
    );
    // D-pad traversal: the portal button stays in the focus graph (its ink
    // well can request focus and nothing above it excludes it) and Select
    // still starts the portal.
    final ink = find.descendant(of: connect, matching: find.byType(InkWell)).first;
    final inkWell = tester.widget<InkWell>(ink);
    expect(inkWell.canRequestFocus, isTrue,
        reason: 'the portal button must stay in the D-pad traversal graph');
    expect(inkWell.onTap, isNotNull);
    await tester.tap(connect);
    await tester.pump();
    final action =
        container.read(setupActionProvider.notifier) as _RecordingSetupAction;
    expect(action.requests, [true]);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('simple mode shows no corner rows even while the portal runs', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global));
    await pump(tester);
    expect(find.byType(PortalFilterCircuit), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the corner rows leave the dashboard when the portal stops', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    await pump(tester);
    expect(find.byType(PortalFilterCircuit), findsOneWidget);
    container.read(runTimeProvider.notifier).value = null;
    await tester.pump();
    expect(find.byType(PortalFilterCircuit), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('desktop server scrolling keeps connection controls stationary', (
    tester,
  ) async {
    setUp_(
      profiles: [_profile()],
      running: true,
      groups: [
        _group('Auto', [for (var i = 0; i < 45; i++) 'Node $i'], now: 'Node 0'),
      ],
    );
    container
        .read(patchClashConfigProvider.notifier)
        .update((s) => s.copyWith(mode: Mode.rule));
    await pump(tester);
    tester.view.physicalSize = const Size(1280, 800);
    container.read(viewSizeProvider.notifier).value = const Size(1280, 800);
    await tester.pump();
    final control = find.byType(PortalPlanCard);
    final mode = tester.getRect(find.byType(PortalModeSwitch));
    final list = tester.getRect(find.byType(PortalServerList));
    expect(list.top, greaterThanOrEqualTo(mode.bottom));
    expect(list.width, greaterThan(1100));
    expect(list.left, closeTo(mode.left, 1));
    final before = tester.getTopLeft(control);
    final chipStrip = find.byKey(tutorialKeys[TutorialTarget.chipStrip]!);
    expect(chipStrip, findsOneWidget);
    final chipsBefore = tester.getTopLeft(chipStrip);
    final listBefore = tester.getTopLeft(find.byType(PortalServerList));
    await tester.dragFrom(
      Offset(list.center.dx, list.top + 120),
      const Offset(0, -420),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.getTopLeft(chipStrip),
      chipsBefore,
      reason: 'Wide filter tiles must remain pinned above server scrolling.',
    );
    expect(
      tester.getTopLeft(control),
      before,
      reason: 'Scrolling servers must not move the connection controls.',
    );
    expect(
      tester.getTopLeft(find.byType(PortalServerList)).dy,
      lessThan(listBefore.dy),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('dashboard fills the available width across its layout breakpoint', (
    tester,
  ) async {
    setUp_(profiles: [_profile()]);
    await pump(tester);
    for (final width in <double>[450, 640, 687, 688, 1000]) {
      tester.view.physicalSize = Size(width, 800);
      container.read(viewSizeProvider.notifier).value = Size(width, 800);
      await tester.pump();
      final list = tester.getRect(find.byType(PortalServerList));
      expect(list.width, closeTo(width - 32, 1), reason: 'window width $width');
      expect(list.left, closeTo(16, 1), reason: 'window width $width');
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('desktop settings shortcut selects the existing tools tab', (
    tester,
  ) async {
    setUp_(profiles: [_profile()]);
    navigationPort = navigation;
    addTearDown(() => navigationPort = null);
    await pump(tester);
    tester.view.physicalSize = const Size(1280, 800);
    container.read(viewSizeProvider.notifier).value = const Size(1280, 800);
    await tester.pump();
    await tester.tap(find.byGlyph(AppGlyphs.settings).first);
    await tester.pump();
    expect(container.read(currentPageLabelProvider), PageLabel.tools);
    expect(
      find.byType(ToolsView),
      findsNothing,
      reason:
          'The shortcut must not push a second Tools route over the dashboard.',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('portal network globe opens its existing sidebar destination', (
    tester,
  ) async {
    setUp_(
      profiles: [_profile()],
      groups: [
        _group('Auto', ['Node 0'], now: 'Node 0'),
      ],
    );
    container
        .read(patchClashConfigProvider.notifier)
        .update((s) => s.copyWith(mode: Mode.rule));
    navigationPort = navigation;
    addTearDown(() => navigationPort = null);
    await pump(tester);
    tester.view.physicalSize = const Size(1280, 800);
    container.read(viewSizeProvider.notifier).value = const Size(1280, 800);
    await tester.pump();
    final globe = find.byKey(tutorialKeys[TutorialTarget.modeLabel]!);
    expect(globe, findsOneWidget);
    await tester.tap(globe);
    await tester.pump();
    expect(container.read(currentPageLabelProvider), PageLabel.proxies);
    expect(find.byType(ProxiesView), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('offers to add a profile when there is none', (tester) async {
    setUp_();
    await pump(tester);

    // The empty screen carries the form, not a hidden "Add profile" gate, and no
    // portal connect control exists yet.
    expect(find.byType(AddProfileForm), findsOneWidget);
    expect(find.text(appName), findsOneWidget);
    expect(find.byTooltip('Open portal'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('names the service, its support page and the plan', (
    tester,
  ) async {
    setUp_(
      profiles: [
        _profile(
          headers: const {
            'flclashx-servicename': 'Proxeyed',
            'support-url': 'https://help.example.com',
          },
        ),
      ],
      groups: [
        _group('Auto', [
          '🇳🇱 Amsterdam',
          '🇩🇪 Berlin',
        ], now: '🇳🇱 Amsterdam'),
      ],
    );
    await pump(tester);

    // The service name sits in the header and the plan card; the app's own name
    // yields to it. The support door is on the plan card, the "Update" door is gone.
    expect(find.text('Proxeyed', findRichText: true), findsWidgets);
    expect(find.text(appName), findsNothing);
    expect(find.byTooltip('Support'), findsOneWidget);
    expect(find.byTooltip('Update'), findsNothing);
    expect(find.text(_ip), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the app name stands in and the support button stays away', (
    tester,
  ) async {
    setUp_(profiles: [_profile()]);
    await pump(tester);

    // A bare subscription has no service name, so the header falls back to the
    // portal's own label, and without a support-url there is no support door.
    expect(find.text(appName), findsNothing);
    expect(find.byTooltip('Support'), findsNothing);
    expect(find.text('portal-connect', findRichText: true), findsOneWidget);
    expect(find.byTooltip('Open portal'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the portal connect button toggles the shared running state', (
    tester,
  ) async {
    setUp_(profiles: [_profile()]);
    await pump(tester);
    final action =
        container.read(setupActionProvider.notifier) as _RecordingSetupAction;
    final connect = find.byKey(tutorialKeys[TutorialTarget.start]!);
    expect(connect, findsOneWidget);
    expect(find.byTooltip('Open portal'), findsOneWidget);

    await tester.tap(connect);
    await tester.pump();
    expect(action.requests, [true]);
    expect(find.byTooltip('Close portal'), findsOneWidget);

    await tester.tap(connect);
    await tester.pump();
    expect(action.requests, [true, false]);
    expect(find.byTooltip('Open portal'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the mode control is the segmented switch, not an app-bar button', (
    tester,
  ) async {
    setUp_(profiles: [_profile()]);
    await pump(tester);

    // The enhanced screen's mode lives in the segmented Simple/Portal Network
    // control, and the original app-bar "Outbound mode" button is not on it.
    expect(find.byType(PortalModeSwitch), findsOneWidget);
    expect(
      find.byKey(tutorialKeys[TutorialTarget.modeSwitch]!),
      findsOneWidget,
    );
    expect(find.byTooltip('Outbound mode: Rule'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('the dashboard swaps its grid for the hero in enhanced style', (
    tester,
  ) async {
    setUp_(profiles: [_profile()]);
    container.listen(themeSettingProvider, (_, _) {});
    container
        .read(themeSettingProvider.notifier)
        .update((state) => state.copyWith(style: ThemeStyle.enhanced));
    await pump(tester, child: const DashboardView());
    await tester.pump();

    expect(find.byType(HeroDashboard), findsOneWidget);
    expect(find.byType(CurrentOutboundCard), findsNothing);
    expect(find.byTooltip('Edit dashboard'), findsNothing);

    container
        .read(themeSettingProvider.notifier)
        .update((state) => state.copyWith(style: ThemeStyle.original));
    await tester.pump();
    await tester.pump();

    expect(find.byType(HeroDashboard), findsNothing);
    expect(find.byType(CurrentOutboundCard), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('dashboard controls share one focus scope and one window gate', (tester) async {
    setUp_(profiles: [_profile()], running: true, groups: [
      _group('Panel Filter', ['Node A'], now: 'Node A'),
    ]);
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    try {
      await pump(tester);
      final scope = find.byType(PortalVisualFocusScope);
      expect(scope, findsOneWidget);
      expect(find.descendant(of: scope, matching: find.byType(PortalGatewayCore)), findsOneWidget);
      expect(find.descendant(of: scope, matching: find.byType(PortalFilterCircuit)), findsOneWidget);
      expect(find.byType(PortalVisualFocusScope), findsOneWidget);
      // Let the dashboard's one-shot entry animations settle so the count
      // below measures only the gated motion clocks.
      await tester.pump(const Duration(milliseconds: 600));
      // A connected portal animates even at zero traffic.
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Window blur through the provider WindowManager owns: the one scope
      // closes the gate for both motion consumers at once.
      container.read(portalWindowVisualProvider.notifier).setFocused(false);
      await tester.pump();
      expect(
        PortalVisualFocusScope.isActiveOf(tester.element(find.byType(PortalGatewayCore))),
        isFalse,
      );
      expect(
        PortalVisualFocusScope.isActiveOf(tester.element(find.byType(PortalFilterCircuit))),
        isFalse,
      );
      expect(tester.binding.transientCallbackCount, 0);

      container.read(portalWindowVisualProvider.notifier).setFocused(true);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }
  });

  testWidgets('an open tutorial overlay pauses portal frames and the circuit timer immediately', (tester) async {
    setUp_(running: true);
    TutorialBus.last.value = null;
    tourIsShowing = false;
    tourSimulatesSimple.value = false;
    tourScrollLocked.value = false;
    tutorialScreenOpened.value = 0;
    tutorialScreenClosed.value = 0;
    tutorialScreenCloser = null;
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    final now = DateTime.now();
    final flow = container.read(portalFlowProvider.notifier);
    flow.onRequest(TrackerInfo(
      id: 'real',
      start: now,
      metadata: const Metadata(),
      chains: const ['Node A', 'Panel Filter'],
      rule: 'MATCH',
      rulePayload: '',
    ), now.subtract(const Duration(seconds: 1)));
    flow.onTraffic({'real': (upload: 4096, download: 0)}, now);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    var periodicCreated1s = 0;
    var periodicFired1s = 0;
    try {
      await runZoned(
        () async {
          await pump(tester, child: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 420,
                height: 600,
                child: PortalVisualFocusScope(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PortalGatewayCore(
                        isStart: true,
                        suspended: false,
                        runTime: 0,
                      ),
                      SizedBox(
                        height: PortalCircuitLayout.height,
                        child: PortalFilterCircuit(
                          subscriptionFilters: ['Panel Filter'],
                          child: SizedBox(width: 168, height: 204),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ));
          // Let the one-shot entry animations settle so the frame count
          // reflects only the gated motion clocks.
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          expect(periodicCreated1s, 1);
          await tester.pump(const Duration(seconds: 2));
          final firedBeforeTour = periodicFired1s;
          expect(firedBeforeTour, greaterThanOrEqualTo(1));

          await showPortalTutorial(
            tester.element(find.byType(PortalGatewayCore)),
            fromStep: 1,
          );
          await tester.pump();
          expect(find.byType(PortalTutorial), findsOneWidget);
          // The tour is a root OverlayEntry, not a route: it must still close
          // the shared gate for both consumers immediately.
          expect(tester.binding.transientCallbackCount, 0);
          await tester.pump(const Duration(seconds: 3));
          expect(periodicFired1s, firedBeforeTour);
          expect(periodicCreated1s, 1);

          await tester.tap(find.byKey(tutorialCloseKey));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byType(PortalTutorial), findsNothing);
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          expect(periodicCreated1s, 2);
          await tester.pump(const Duration(seconds: 2));
          expect(periodicFired1s, greaterThan(firedBeforeTour));
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (zone, parent, zoneSpecification, duration, callback) {
            if (duration == const Duration(seconds: 1)) {
              periodicCreated1s++;
              return parent.createPeriodicTimer(zone, duration, (timer) {
                periodicFired1s++;
                callback(timer);
              });
            }
            return parent.createPeriodicTimer(zone, duration, callback);
          },
        ),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }
  });

  testWidgets('disposing an open tutorial overlay releases its pause lease', (tester) async {
    setUp_(running: true);
    TutorialBus.last.value = null;
    tourIsShowing = false;
    tourSimulatesSimple.value = false;
    tourScrollLocked.value = false;
    tutorialScreenOpened.value = 0;
    tutorialScreenClosed.value = 0;
    tutorialScreenCloser = null;
    container.read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    try {
      await pump(tester, child: const SizedBox(
        width: 200,
        height: 200,
        child: PortalVisualFocusScope(child: SizedBox()),
      ));
      await showPortalTutorial(
        tester.element(find.byType(PortalVisualFocusScope)),
        fromStep: 1,
      );
      await tester.pump();
      expect(find.byType(PortalTutorial), findsOneWidget);
      expect(PortalOverlayPause.instance.isPaused, isTrue);
      expect(PortalOverlayPause.instance.activeCount, 1);

      // Tearing the app down without tapping close must still release the
      // lease, so the next mounted dashboard is not stuck paused.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
      expect(PortalOverlayPause.instance.isPaused, isFalse);
      expect(PortalOverlayPause.instance.activeCount, 0);
    } finally {
      tourIsShowing = false;
      tourSimulatesSimple.value = false;
      tourScrollLocked.value = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }
  });
}
