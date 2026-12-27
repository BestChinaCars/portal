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

class _RecordingProxiesAction extends ProxiesAction {
  final picks = <(String, String)>[];

  @override
  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
    bool reportFailure = true,
  }) async {
    picks.add((groupName, proxyName));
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

TrackerInfo _connection(
  String id,
  List<String> chains, {
  Metadata metadata = const Metadata(),
}) => TrackerInfo(
  id: id,
  start: DateTime.utc(2026),
  metadata: metadata,
  chains: chains,
  rule: 'MATCH',
  rulePayload: '',
);

void main() {
  setUpAll(() async {
    final home = scratchTempDir('hero-focus-pointer');
    addTearDown(() => trashDir(home));
    await useAppPaths(home);
  });

  Future<ProviderContainer> pumpHero(
    WidgetTester tester, {
    required Size size,
    bool space = false,
    bool reduceMotion = false,
    bool betaDirect = false,
    DateTime Function()? clock,
    List<String>? filterNames,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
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
        if (betaDirect)
          proxiesActionProvider.overrideWith(_RecordingProxiesAction.new),
        suspendProvider.overrideWithValue(false),
        viewSizeProvider.overrideWithBuild((_, _) => size),
        portalAvailabilityProvider.overrideWith(
          (ref) => (
            engine: (available: true, strikes: const FeedStrikes(), reason: ''),
            xray: (available: true, strikes: const FeedStrikes(), reason: ''),
          ),
        ),
        if (clock != null) portalFilterClockProvider.overrideWithValue(clock),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.listen(currentProfileIdProvider, (_, _) {});
    container.read(currentProfileIdProvider.notifier).value = 1;
    container.listen(groupsProvider, (_, _) {});
    container.read(groupsProvider.notifier).value = indexGroupMembers(
      filterNames == null
          ? [
              _group('Auto', ['Node A'], now: 'Node A', icon: _icon),
              _group('Beta', ['Node B'], now: betaDirect ? 'DIRECT' : 'Node B'),
            ]
          : [
              for (final (index, name) in filterNames.indexed)
                _group(name, ['Node $index'], now: 'Node $index'),
            ],
    );
    container
        .read(appSettingProvider.notifier)
        .update(
          (s) => s.copyWith(
            portalPingRulesEnabled: false,
            portalPingXrayEnabled: false,
            // Focus tests model a returning user; first-run tour has its own tests.
            tutorialSeen: true,
          ),
        );
    container.read(runTimeProvider.notifier).value = 1;
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.rule));
    final now = clock?.call() ?? DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    if (filterNames == null) {
      sink.onRequest(
        _connection('a', ['Node A', 'Auto']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        _connection('b', [
          'Node B',
          'Beta',
        ], metadata: const Metadata(host: 'panel-host.example')),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({
        'a': (upload: 4096, download: 0),
        'b': (upload: 0, download: 2048),
      }, now);
    } else {
      for (final (index, name) in filterNames.indexed) {
        sink.onRequest(
          _connection('$index', ['Node $index', name]),
          now.subtract(const Duration(seconds: 1)),
        );
        sink.onTraffic({
          '$index': (upload: 1024 * (index + 1), download: 0),
        }, now);
      }
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: const Locale('en'),
          homeBuilder: reduceMotion
              ? (child) => Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(disableAnimations: true),
                    child: child,
                  ),
                )
              : (child) => child,
          child: PortalVisualFocusScope(
            child: Scaffold(body: HeroDashboard(space: space)),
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

  Finder centerIcon() => find.descendant(
    of: find.byType(PortalGatewayCore),
    matching: find.byType(CommonTargetIcon),
  );

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  }

  for (final space in [false, true]) {
    testWidgets(
      'a card brings its off-screen chip into the filter strip (space=$space)',
      (tester) async {
        final names = [
          for (var index = 0; index < 10; index++) 'Filter $index',
        ];
        final container = await pumpHero(
          tester,
          size: const Size(450, 900),
          filterNames: names,
          space: space,
        );
        final strip = find.byKey(tutorialKeys[TutorialTarget.chipStrip]!);
        final controller = tester
            .widget<SingleChildScrollView>(strip)
            .controller!;
        final viewport = tester.getRect(strip);
        expect(controller.position.maxScrollExtent, greaterThan(0));
        expect(
          tester.getRect(chip('Filter 9')).left,
          greaterThan(viewport.right),
        );
        final selection = container.read(portalSelectionProvider);
        final pending = container.read(portalPendingProvider);
        final bypass = container.read(portalBypassProvider);
        final group = container.read(portalGroupProvider);

        Future<void> tapCard(String name) async {
          await tester.tapAt(
            tester.getCenter(card(name)),
            kind: PointerDeviceKind.touch,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          await tester.pump(const Duration(milliseconds: 400));
          expect(container.read(portalFilterFocusProvider), name);
          final rect = tester.getRect(chip(name));
          expect(rect.left, greaterThanOrEqualTo(viewport.left - 1));
          expect(rect.right, lessThanOrEqualTo(viewport.right + 1));
          expect(container.read(portalSelectionProvider), selection);
          expect(container.read(portalPendingProvider), pending);
          expect(container.read(portalBypassProvider), bypass);
          expect(container.read(portalGroupProvider), group);
        }

        await tapCard('Filter 9');
        expect(controller.offset, greaterThan(0));
        // Partially clipped chips must be fully brought back, not left at the edge.
        final partialOffset =
            controller.offset +
            tester.getRect(chip('Filter 4')).left -
            viewport.left +
            40;
        controller.jumpTo(partialOffset);
        await tester.pump();
        expect(tester.getRect(chip('Filter 4')).left, lessThan(viewport.left));
        expect(
          tester.getRect(chip('Filter 4')).right,
          greaterThan(viewport.left),
        );
        await tapCard('Filter 4');
        final centeredChip = find
            .ancestor(of: chip('Filter 4'), matching: find.byType(ChoiceChip))
            .first;
        expect(
          tester.getRect(centeredChip).center.dx,
          closeTo(viewport.center.dx, 2),
        );
        await tapCard('Filter 1');
        expect(controller.offset, lessThan(350));
        // Selecting the same card again must work after a manual strip scroll.
        await tapCard('Filter 9');
        controller.jumpTo(0);
        await tester.pump();
        expect(
          tester.getRect(chip('Filter 9')).left,
          greaterThan(viewport.right),
        );
        await tapCard('Filter 9');
        // Direct chip taps continue to select the chip without a card request.
        await tester.tapAt(tester.getCenter(chip('Filter 8')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Filter 8');
        expect(tester.takeException(), isNull);
        await close(tester);
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      },
    );
  }

  testWidgets('TV card taps never request a strip scroll', (tester) async {
    system.setTVForTesting(true);
    addTearDown(() => system.setTVForTesting(false));
    final names = [for (var index = 0; index < 10; index++) 'Filter $index'];
    final container = await pumpHero(
      tester,
      size: const Size(450, 900),
      filterNames: names,
    );
    final strip = find.byKey(tutorialKeys[TutorialTarget.chipStrip]!);
    expect(tester.widget<Wrap>(strip), isA<Wrap>());
    expect(container.read(portalCardChipScrollProvider), isNull);
    await tester.tapAt(tester.getCenter(card('Filter 9')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(portalFilterFocusProvider), isNull);
    expect(container.read(portalCardChipScrollProvider), isNull);
    expect(tester.takeException(), isNull);
    await close(tester);
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('strip keeps exactly one selected tile when portal badge resets', (tester) async {
    final container = await pumpHero(tester, size: const Size(450, 900));
    final tiles = find.byType(ChoiceChip);
    expect(tester.widgetList<ChoiceChip>(tiles).where((tile) => tile.selected).length, 1);
    await tester.tapAt(tester.getCenter(chip('Beta')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(portalGroupProvider), 'Beta');
    expect(tester.widgetList<ChoiceChip>(tiles).where((tile) => tile.selected).length, 1);
    container.read(portalFilterFocusProvider.notifier).clear();
    await tester.pump();
    expect(container.read(portalFilterFocusProvider), isNull);
    expect(tester.widgetList<ChoiceChip>(tiles).where((tile) => tile.selected).length, 1);
    expect(tester.widget<ChoiceChip>(
      find.ancestor(of: chip('Beta'), matching: tiles).first,
    ).selected, isTrue);
    await close(tester);
  });

  testWidgets('hiding the active filter selects a visible tile', (tester) async {
    final container = await pumpHero(
      tester, size: const Size(450, 900), filterNames: ['Auto', 'Beta', 'Gamma'],
    );
    await tester.tapAt(tester.getCenter(chip('Beta')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(portalGroupProvider), 'Beta');
    container.read(portalFiltersProvider.notifier).toggle('Beta');
    await tester.pump();
    await tester.pump();
    expect(container.read(portalGroupProvider), 'Auto');
    final selected = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .where((tile) => tile.selected);
    expect(selected.length, 1);
    await close(tester);
  });

  testWidgets(
    'blank taps clear only the visual focus on narrow touch and wide desktop',
    (tester) async {
      for (final (size, kind) in [
        (const Size(450, 900), PointerDeviceKind.touch),
        (const Size(1280, 800), PointerDeviceKind.mouse),
      ]) {
        final container = await pumpHero(tester, size: size);
        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Beta');
        expect(container.read(portalGroupProvider), 'Beta');
        final routing = container.read(portalSelectionProvider);
        final pending = container.read(portalPendingProvider);
        final bypass = container.read(portalBypassProvider);

        final heroRect = tester.getRect(find.byType(HeroDashboard));
        final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
        final stripRect = tester.getRect(
          find.byKey(tutorialKeys[TutorialTarget.chipStrip]!),
        );
        final blanks = <Offset>[
          if (kind == PointerDeviceKind.touch)
            Offset(heroRect.center.dx, heroRect.bottom - 16),
          Offset(circuitRect.center.dx, circuitRect.bottom - 10),
          Offset(stripRect.right - 8, stripRect.center.dy),
          Offset(heroRect.center.dx, heroRect.top + 32),
        ];
        for (final point in blanks) {
          container.read(portalFilterFocusProvider.notifier).select('Beta');
          await tester.pump();
          await tester.tapAt(point, kind: kind);
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            container.read(portalFilterFocusProvider),
            isNull,
            reason: '$size $kind blank at $point must clear visual focus',
          );
          expect(container.read(portalGroupProvider), 'Beta');
          expect(container.read(portalSelectionProvider), routing);
          expect(container.read(portalPendingProvider), pending);
          expect(container.read(portalBypassProvider), bypass);
        }
        await close(tester);
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );

  testWidgets(
    'tapping a corner card is interactive and keeps the selected filter focus',
    (tester) async {
      for (final (size, kind) in [
        (const Size(450, 900), PointerDeviceKind.touch),
        (const Size(1280, 800), PointerDeviceKind.mouse),
      ]) {
        final container = await pumpHero(tester, size: size);
        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Beta');
        expect(container.read(portalGroupProvider), 'Beta');
        expect(centerIcon(), findsNothing);
        bool selectedChip(String name) => tester
            .widget<ChoiceChip>(
              find
                  .ancestor(of: chip(name), matching: find.byType(ChoiceChip))
                  .first,
            )
            .selected;
        expect(selectedChip('Beta'), isTrue);
        await tester.tapAt(tester.getCenter(card('Auto')), kind: kind);
        await tester.pump();
        expect(
          container.read(portalFilterFocusProvider),
          'Auto',
          reason: '$size $kind: card tap focuses its matching filter',
        );
        expect(selectedChip('Auto'), isFalse);
        expect(selectedChip('Beta'), isTrue);
        expect(
          container.read(portalGroupProvider),
          'Beta',
          reason: 'card focus must not change routing/list selection',
        );
        await tester.tapAt(tester.getCenter(card('Beta')), kind: kind);
        await tester.pump();
        expect(container.read(portalFilterFocusProvider), 'Beta');
        expect(selectedChip('Beta'), isTrue);
        expect(container.read(portalGroupProvider), 'Beta');
        expect(centerIcon(), findsNothing);
        final header = tester.getRect(find.byType(HeroDashboard));
        await tester.tapAt(
          Offset(header.center.dx, header.top + 32),
          kind: kind,
        );
        await tester.pump();
        expect(container.read(portalFilterFocusProvider), isNull);
        expect(selectedChip('Auto'), isFalse);
        expect(selectedChip('Beta'), isTrue);
        expect(container.read(portalGroupProvider), 'Beta');
        await close(tester);
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );

  testWidgets(
    'tapping another chip switches focus and the selected chip clears only focus',
    (tester) async {
      for (final (size, kind) in [
        (const Size(450, 900), PointerDeviceKind.touch),
        (const Size(1280, 800), PointerDeviceKind.mouse),
      ]) {
        final container = await pumpHero(tester, size: size);
        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Beta');
        expect(container.read(portalGroupProvider), 'Beta');

        await tester.tapAt(tester.getCenter(chip('Auto')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Auto');
        expect(container.read(portalGroupProvider), 'Auto');

        final routing = container.read(portalSelectionProvider);
        final pending = container.read(portalPendingProvider);
        await tester.tapAt(tester.getCenter(chip('Auto')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          container.read(portalFilterFocusProvider),
          isNull,
          reason: '$size $kind: tapping the focused selected chip clears it',
        );
        expect(container.read(portalGroupProvider), 'Auto');
        expect(container.read(portalSelectionProvider), routing);
        expect(container.read(portalPendingProvider), pending);

        await tester.tapAt(tester.getCenter(chip('Auto')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Auto');
        await close(tester);
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );

  testWidgets(
    'a tapped filter keeps its card framed across rank changes and idle traffic',
    (tester) async {
      var now = DateTime.now();
      final container = await pumpHero(
        tester,
        size: const Size(450, 900),
        clock: () => now,
      );
      Color borderOf(String name) {
        final cardContainer = tester.widget<Container>(
          find.ancestor(of: card(name), matching: find.byType(Container)).first,
        );
        final decoration = cardContainer.decoration! as ShapeDecoration;
        return (decoration.shape as RoundedSuperellipseBorder).side.color;
      }

      await tester.tapAt(
        tester.getCenter(chip('Beta')),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(container.read(portalFilterFocusProvider), 'Beta');
      expect(borderOf('Beta').a, closeTo(1, 0.01));
      final originalPosition = tester.getRect(card('Beta')).topLeft;

      // Beta overtakes Auto; the circuit rebuilds with Beta in a new slot.
      now = now.add(const Duration(seconds: 1));
      container.read(portalFlowProvider.notifier).onTraffic({
        'b': (upload: 0, download: 8192),
      }, now);
      await tester.pump();
      expect(tester.getRect(card('Beta')).topLeft, isNot(originalPosition));
      expect(borderOf('Beta').a, closeTo(1, 0.01));

      // Auto overtakes Beta again; then Beta's live rate expires in its slot.
      now = now.add(const Duration(seconds: 1));
      container.read(portalFlowProvider.notifier).onTraffic({
        'a': (upload: 16384, download: 0),
      }, now);
      await tester.pump();
      expect(tester.getRect(card('Beta')).topLeft, originalPosition);
      expect(borderOf('Beta').a, closeTo(1, 0.01));
      now = now.add(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 1));
      expect(card('Beta'), findsOneWidget);
      expect(borderOf('Beta').a, closeTo(1, 0.01));
      expect(container.read(portalFilterFocusProvider), 'Beta');
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );

  testWidgets(
    'repeating a selected DIRECT chip clears focus while enabling its route',
    (tester) async {
      for (final (size, kind) in [
        (const Size(450, 900), PointerDeviceKind.touch),
        (const Size(1280, 800), PointerDeviceKind.mouse),
      ]) {
        final container = await pumpHero(tester, size: size, betaDirect: true);
        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(container.read(portalFilterFocusProvider), 'Beta');
        expect(container.read(portalGroupProvider), 'Beta');

        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          container.read(portalFilterFocusProvider),
          isNull,
          reason: '$size $kind: a repeated tap clears visual focus',
        );
        expect(container.read(portalGroupProvider), 'Beta');
        expect(container.read(portalPendingProvider)['Beta'], 'Node B');
        expect(
          (container.read(proxiesActionProvider.notifier)
                  as _RecordingProxiesAction)
              .picks,
          contains(('Beta', 'Node B')),
        );
        await close(tester);
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );

  testWidgets(
    'outside taps dismiss the pinned detail panel without swallowing the action',
    (tester) async {
      for (final (size, kind) in [
        (const Size(450, 900), PointerDeviceKind.touch),
        (const Size(1280, 800), PointerDeviceKind.mouse),
      ]) {
        final container = await pumpHero(tester, size: size);
        container.read(portalGroupProvider.notifier).pick('Auto');
        await tester.pump();
        expect(container.read(portalGroupProvider), 'Auto');

        Future<void> openPanel() async {
          await tester.longPressAt(tester.getCenter(card('Beta')), kind: kind);
          await tester.pump();
          await tester.pump();
        }

        // Open the pinned panel, then tap a chip outside it: the panel closes
        // and the chip's own action still lands (group and focus switch).
        await openPanel();
        expect(
          find.descendant(
            of: find.byType(PortalFilterCircuit),
            matching: find.text('Beta'),
          ),
          findsNWidgets(2),
          reason: 'long press opens the detail panel',
        );
        await tester.tapAt(tester.getCenter(chip('Beta')), kind: kind);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.descendant(
            of: find.byType(PortalFilterCircuit),
            matching: find.text('Beta'),
          ),
          findsOneWidget,
        );
        expect(container.read(portalGroupProvider), 'Beta');
        expect(container.read(portalFilterFocusProvider), 'Beta');

        // A blank outside tap closes the panel and keeps the routing choice.
        await openPanel();
        expect(
          find.descendant(
            of: find.byType(PortalFilterCircuit),
            matching: find.text('Beta'),
          ),
          findsNWidgets(2),
        );
        final header = tester.getRect(find.byType(HeroDashboard));
        await tester.tapAt(
          Offset(header.center.dx, header.top + 32),
          kind: kind,
        );
        await tester.pump();
        expect(
          find.descendant(
            of: find.byType(PortalFilterCircuit),
            matching: find.text('Beta'),
          ),
          findsOneWidget,
        );
        expect(container.read(portalGroupProvider), 'Beta');

        // A repeated long press on the same card still toggles the panel shut.
        await openPanel();
        expect(
          find.descendant(
            of: find.byType(PortalFilterCircuit),
            matching: find.text('Beta'),
          ),
          findsNWidgets(2),
        );
        await tester.longPressAt(tester.getCenter(card('Beta')), kind: kind);
        await tester.pump();
        await tester.pump();
        expect(
          find.descendant(
            of: find.byType(PortalFilterCircuit),
            matching: find.text('Beta'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await close(tester);
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );

  testWidgets(
    'reduced motion keeps visible filter data live while particles stay still',
    (tester) async {
      var now = DateTime.now();
      final container = await pumpHero(
        tester,
        size: const Size(450, 900),
        reduceMotion: true,
        clock: () => now,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.binding.transientCallbackCount,
        0,
        reason: 'reduced motion must keep the particle ticker off',
      );
      expect(find.text('2.0 KB/s'), findsOneWidget);
      Color borderOf(String name) {
        final container = tester.widget<Container>(
          find.ancestor(of: card(name), matching: find.byType(Container)).first,
        );
        final decoration = container.decoration! as ShapeDecoration;
        return (decoration.shape as RoundedSuperellipseBorder).side.color;
      }

      final dimmed = borderOf('Beta');
      expect(dimmed.a, closeTo(0.65, 0.01));

      await tester.tapAt(
        tester.getCenter(chip('Beta')),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(container.read(portalFilterFocusProvider), 'Beta');
      expect(find.text('↑ 0.0 · ↓ 2.0 KB/s'), findsOneWidget);
      // Let the chip's ink feedback finish before probing idle frame callbacks.
      await tester.pump(const Duration(seconds: 1));
      final selected = borderOf('Beta');
      expect(
        selected.a,
        closeTo(1.0, 0.01),
        reason:
            'the selected filter keeps its full contour under reduced motion',
      );
      expect(
        tester.binding.transientCallbackCount,
        0,
        reason: 'selecting a chip must not wake the particle ticker',
      );

      // Fresh traffic while the screen is visible updates the card rate even
      // though reduced motion keeps all animation clocks stopped.
      now = now.add(const Duration(seconds: 1));
      container.read(portalFlowProvider.notifier).onTraffic({
        'b': (upload: 4096, download: 8192),
      }, now);
      await tester.pump();
      expect(find.text('↑ 4.0 · ↓ 6.0 KB/s'), findsOneWidget);
      expect(
        borderOf('Beta').a,
        closeTo(1.0, 0.01),
        reason: 'the live card stays selected while its rate refreshes',
      );
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(seconds: 2));
      expect(
        tester.binding.transientCallbackCount,
        0,
        reason:
            'the particle ticker stays off across time under reduced motion',
      );

      // Hidden screen: background traffic must not wake the circuit; restore
      // reads the newest ledger state at once.
      container.read(portalWindowVisualProvider.notifier).setVisible(false);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      now = now.add(const Duration(seconds: 1));
      container.read(portalFlowProvider.notifier).onTraffic({
        'b': (upload: 12288, download: 8192),
      }, now);
      await tester.pump();
      expect(
        find.text('↑ 4.0 · ↓ 6.0 KB/s'),
        findsOneWidget,
        reason: 'blurred circuit must not wake for hidden traffic',
      );
      expect(find.text('↑ 8.0 · ↓ 0.0 KB/s'), findsNothing);
      container.read(portalWindowVisualProvider.notifier).setVisible(true);
      await tester.pump();
      expect(
        find.text('↑ 8.0 · ↓ 0.0 KB/s'),
        findsOneWidget,
        reason: 'refocus must show the latest rates',
      );
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
      await close(tester);
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
