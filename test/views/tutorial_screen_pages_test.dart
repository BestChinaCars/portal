// The two globe lessons share the real Portals destination. Each desktop page
// has its own Navigator and the tour is drawn in the window's root overlay.
//
// These are integration tests, not gate tests: they fail when the tour stops moving even though
// the screen opened, the power was pressed and the hint's OK was pressed.
//
//   flutter test test/views/tutorial_screen_pages_test.dart

import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;

import 'package:fl_clash/core/portal_feed.dart' show FeedStrikes;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/app_glyphs.dart';
import 'package:fl_clash/ui/inherited.dart' show sheetScrollController;
import 'package:fl_clash/views/dashboard/hero.dart'
    show HeroDashboard, heroScroll, tourScrollLocked;
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart'
    show PortalVisualFocusScope;
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/proxies/common.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/views/tutorial/portal_tutorial.dart';
import 'package:fl_clash/views/tutorial/tutorial_bus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

Group _group(String name, String server) => Group(
  type: GroupType.Selector,
  name: name,
  hidden: false,
  now: server,
  all: [
    Proxy(name: server, type: 'ss'),
    const Proxy(name: 'DIRECT', type: 'Direct'),
  ],
);

/// One page of the window's shell with the Navigator `_NavigationPage` gives it on a desktop:
/// every page owns a navigator of its own, so a route opened from a page is not on the window's.
class _PageSlot extends StatelessWidget {
  const _PageSlot({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Navigator(
      pages: [MaterialPage(child: child)],
      onDidRemovePage: (_) {},
    );
  }
}

/// The working screen, built from the dashboard's own controls.
class _DashboardPage extends StatelessWidget {
  const _DashboardPage();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PortalModeSwitch(),
              SizedBox(height: 12),
              SizedBox(height: 44, child: PortalFilterStrip()),
            ],
          ),
        ),
      ),
    );
  }
}

class _Shell extends ConsumerWidget {
  const _Shell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = ref.watch(currentPageLabelProvider);
    // Both pages stay mounted, as the real shell keeps them.
    return Stack(
      children: [
        Offstage(
          offstage: label == PageLabel.proxies,
          child: const _PageSlot(child: _DashboardPage()),
        ),
        Offstage(
          offstage: label != PageLabel.proxies,
          child: const _PageSlot(child: ProxiesView()),
        ),
      ],
    );
  }
}

class _WideDashboardShell extends ConsumerWidget {
  const _WideDashboardShell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = ref.watch(currentPageLabelProvider);
    return Stack(
      children: [
        Offstage(
          offstage: label != PageLabel.dashboard,
          child: const _PageSlot(
            child: PortalVisualFocusScope(
              child: Scaffold(body: SafeArea(child: HeroDashboard())),
            ),
          ),
        ),
        if (label == PageLabel.proxies) const _PageSlot(child: ProxiesView()),
      ],
    );
  }
}

class _ScrollingDashboardShell extends ConsumerStatefulWidget {
  const _ScrollingDashboardShell();

  @override
  ConsumerState<_ScrollingDashboardShell> createState() =>
      _ScrollingDashboardShellState();
}

class _ScrollingDashboardShellState extends ConsumerState<_ScrollingDashboardShell> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
    heroScroll = _controller;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = ref.watch(currentPageLabelProvider);
    return Stack(
      children: [
        Offstage(
          offstage: label != PageLabel.dashboard,
          child: _PageSlot(
            child: Scaffold(
              body: SingleChildScrollView(
                controller: _controller,
                child: const Column(
                  children: [
                    PortalModeSwitch(),
                    SizedBox(height: 320),
                    PortalServerList(showFilterStrip: false),
                    SizedBox(height: 500),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (label == PageLabel.proxies) const _PageSlot(child: ProxiesView()),
      ],
    );
  }
}

ProviderContainer _container(Profile profile, {bool rootPortals = true}) {
  final groups = [
    _group('Alpha', 'Server A'),
    _group('Beta', 'Server B'),
    _group('Gamma', 'Server C'),
  ];
  return ProviderContainer(
    overrides: [
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      groupsProvider.overrideWithValue(groups),
      currentGroupsStateProvider.overrideWithValue(GroupsState(value: groups)),
      portalAvailabilityProvider.overrideWith(
        (ref) => (
          engine: (available: true, strikes: const FeedStrikes(), reason: ''),
          xray: (available: true, strikes: const FeedStrikes(), reason: ''),
        ),
      ),
      // With Portals in the sidebar the globe switches destinations;
      // otherwise it has to push Portals onto the current page navigator.
      navigationStateProvider.overrideWithValue(
        NavigationState(
          pageLabel: PageLabel.dashboard,
          navigationItems: [
            NavigationItem(
              glyph: AppGlyphs.dashboard,
              label: PageLabel.dashboard,
              builder: (_) => const SizedBox.shrink(),
            ),
            if (rootPortals)
              NavigationItem(
                glyph: AppGlyphs.proxies,
                label: PageLabel.proxies,
                builder: (_) => const SizedBox.shrink(),
                modes: const [
                  NavigationItemMode.mobile,
                  NavigationItemMode.desktop,
                ],
              ),
          ],
          viewMode: ViewMode.desktop,
          locale: null,
          currentIndex: 0,
        ),
      ),
    ],
  );
}

Future<void> _pumpApp(
  WidgetTester tester,
  ProviderContainer container, {
  Widget shell = const _Shell(),
}) async {
  globalState.container = container;
  container
      .read(patchClashConfigProvider.notifier)
      .update((state) => state.copyWith(mode: Mode.rule));
  // The auto-ping period is a real periodic timer; these pages are about leaving a screen.
  container
      .read(appSettingProvider.notifier)
      .update((state) => state.copyWith(portalPingRulesEnabled: false));
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(locale: const Locale('ru'), child: shell),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _startTour(WidgetTester tester, {required int fromStep}) async {
  // Opened from the dashboard's own context, as the Settings item does; the overlay is the
  // window's, which is where `Overlay.of(..., rootOverlay: true)` puts the tour.
  final origin = tester.element(
    find.byKey(tutorialKeys[TutorialTarget.autoPing]!),
  );
  unawaited(showPortalTutorial(origin, fromStep: fromStep));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Finder _pageLabel(String text) => find.text(text);

Finder get _ok => find.widgetWithText(FilledButton, 'ОК');

void main() {
  setUp(() {
    tourIsShowing = false;
    TutorialBus.last.value = null;
    tutorialScreenOpened.value = 0;
    tutorialScreenClosed.value = 0;
    tourSimulatesSimple.value = false;
    tourScrollLocked.value = false;
  });

  tearDown(() {
    tourIsShowing = false;
    TutorialBus.last.value = null;
    tutorialScreenOpened.value = 0;
    tutorialScreenClosed.value = 0;
    tourResetTiles.value = 0;
  });

  testWidgets('Portals omits hidden filters and their expanded server rows', (
    tester,
  ) async {
    final container = _container(Profile.normal(url: 'https://example.invalid/list'));
    addTearDown(container.dispose);
    await _pumpApp(tester, container, shell: const ProxiesView());
    container.read(proxiesActionProvider.notifier).setShownGroupsUnfolded(true);
    await tester.pumpAndSettle();
    expect(find.text('Server B', findRichText: true), findsWidgets);
    container.read(portalFiltersProvider.notifier).toggle('Beta');
    await tester.pumpAndSettle();
    expect(find.text('Beta', findRichText: true), findsNothing);
    expect(find.text('Server B', findRichText: true), findsNothing);
    expect(find.text('Server A', findRichText: true), findsWidgets);
  });

  testWidgets('Back from a pushed Portals lesson ends filter mode', (tester) async {
    final container = _container(
      Profile.normal(url: 'https://example.invalid/tour-pushed'),
      rootPortals: false,
    );
    addTearDown(container.dispose);
    await _pumpApp(tester, container, shell: const _PageSlot(child: _DashboardPage()));
    await _startTour(tester, fromStep: 3);
    await tester.longPress(find.byKey(tutorialKeys[TutorialTarget.globe]!));
    await tester.pumpAndSettle();
    expect(find.byType(PortalFilterSwitch), findsWidgets);
    expect(find.byType(ProxiesView), findsOneWidget);
    expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(ProxiesView), findsNothing);
    expect(_pageLabel('5 из 8'), findsOneWidget);
    expect(container.read(portalFilterModeProvider), isFalse);
    expect(tutorialScreenClosed.value, 1);
  });

  testWidgets('the filter-list page (4 of 8) advances when its OK is pressed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = _container(
      Profile.normal(url: 'https://example.invalid/tour-filter'),
    );
    addTearDown(container.dispose);

    container.read(proxiesStyleSettingProvider.notifier).update(
      (state) => state.copyWith(type: ProxiesType.tab),
    );
    await _pumpApp(tester, container);
    await _startTour(tester, fromStep: 3);

    // The owner is on the filter-list page, and it is the fourth page he reads: eight pages on
    // a desktop, the quick-settings one is Android only.
    expect(_pageLabel('4 из 8'), findsOneWidget);
    expect(find.text('Видимость фильтров'), findsOneWidget);
    expect(find.textContaining('карточки свернутся', findRichText: true), findsWidgets);

    // A hold opens the same destination as a tap, in visibility mode.
    final globe = find.byKey(tutorialKeys[TutorialTarget.globe]!);
    await tester.longPress(globe);
    await tester.pumpAndSettle();
    expect(container.read(currentPageLabelProvider), PageLabel.proxies);
    expect(find.byType(ProxiesView), findsOneWidget);
    expect(
      find.byType(PortalFilterSwitch),
      findsWidgets,
      reason: 'the editor did not open',
    );
    expect(find.byKey(tutorialCardKey), findsNothing);

    // One filter toggled: the hint offers its OK.
    await tester.tap(find.byType(Switch).last);
    await tester.pump();
    await tester.pump();
    expect(
      _ok,
      findsOneWidget,
      reason: 'the hint must offer OK after a toggle',
    );

    await tester.tap(_ok);
    await tester.pumpAndSettle();

    // The list is gone and the tour moved on to the fifth page.
    expect(find.byType(PortalFilterSwitch), findsNothing);
    expect(_pageLabel('5 из 8'), findsOneWidget);
    expect(container.read(portalFiltersProvider).hidden, {'Gamma'});
    expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
    await tester.longPress(globe);
    await tester.pump();
    expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
    await tester.tap(globe);
    await tester.pumpAndSettle();
    expect(find.byType(ProxiesView), findsOneWidget);
    expect(find.byType(PortalFilterSwitch), findsNothing);
    // The power lesson needs the real list even for a tab-layout user. It
    // must not change the stored preference to make the power button appear.
    expect(tutorialSpotlightRegistry.keysOf(TutorialScreenTarget.portalPowerButton), isNotEmpty);
    expect(container.read(proxiesStyleSettingProvider).type, ProxiesType.tab);
  });

  testWidgets(
    'the server-list page (5 of 8) advances on a desktop, where the list is a destination',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = _container(
        Profile.normal(url: 'https://example.invalid/tour-list'),
      );
      addTearDown(container.dispose);

      await _pumpApp(tester, container);
      await _startTour(tester, fromStep: 4);

      expect(_pageLabel('5 из 8'), findsOneWidget);
      expect(find.text('Все фильтры сразу'), findsOneWidget);

      // A short tap opens the normal routing list without pushing a route.
      await tester.tap(find.byKey(tutorialKeys[TutorialTarget.globe]!));
      await tester.pumpAndSettle();
      expect(container.read(currentPageLabelProvider), PageLabel.proxies);
      expect(find.byType(ProxiesView), findsOneWidget);
      expect(find.byKey(tutorialCardKey), findsNothing);

      final powers = tutorialSpotlightRegistry.keysOf(TutorialScreenTarget.portalPowerButton);
      await tester.tap(find.byKey(powers.first));
      await tester.pump();
      await tester.pump();
      expect(_ok, findsOneWidget, reason: 'the first tap unlocks OK');

      await tester.tap(_ok);
      await tester.pumpAndSettle();

      // OK leaves the destination the page opened and the tour moves on to the sixth page.
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      expect(find.byType(ProxiesView), findsNothing);
      expect(_pageLabel('6 из 8'), findsOneWidget);
    },
  );

  testWidgets(
    'desktop step 7 bolt hold stays on dashboard and reaches the next lesson',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = _container(
        Profile.normal(url: 'https://example.invalid/tour-bolt'),
      );
      addTearDown(container.dispose);
      container
          .read(appSettingProvider.notifier)
          .update(
            (s) => s.copyWith(
              tutorialSeen: true,
              tutorialStep: 7,
              tutorialVersion: tutorialVersion,
            ),
          );

      await _pumpApp(tester, container, shell: const _WideDashboardShell());
      expect(find.byType(HeroDashboard, skipOffstage: false), findsOneWidget);
      expect(
        find.byType(PortalServerList, skipOffstage: false),
        findsOneWidget,
      );
      await _startTour(tester, fromStep: 6);
      expect(_pageLabel('7 из 8'), findsOneWidget);
      TutorialBus.fire(TutorialEvent.pingAllStarted);
      await tester.pump();
      // Even if a desktop shortcut activates the Portals action while the
      // ping lesson is up, this lesson must stay on the dashboard.
      final portalsAction = tester.widget<IconButton>(
        find.byKey(tutorialKeys[TutorialTarget.globe]!),
      );
      portalsAction.onPressed!();
      await tester.pump();
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      portalsAction.onLongPress!();
      await tester.pump();
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      TutorialBus.fire(TutorialEvent.pingRowHeld);
      await tester.pump();
      TutorialBus.fire(TutorialEvent.pingRowHeld);
      await tester.pump();
      await tester.tap(_ok);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('Теперь удерживайте кнопку молнии'),
        findsOneWidget,
      );

      // A Windows primary mouse hold must reach the same menu as touch long-press.
      final bolt = find.byKey(tutorialKeys[TutorialTarget.autoPing]!);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final center = tester.getCenter(bolt);
      await mouse.addPointer(location: center);
      await mouse.down(center);
      await tester.pump(const Duration(milliseconds: 800));
      await mouse.up();
      await tester.pump();
      expect(find.text('Интервал автопинга'), findsOneWidget);
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      expect(find.byType(ProxiesView), findsNothing);
      expect(find.byKey(tutorialCardKey), findsNothing);
      // Close the period dialog via its real action, then the next page must be usable.
      await tester.tap(find.widgetWithText(TextButton, 'Подтвердить'));
      await tester.pumpAndSettle();
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      expect(find.byType(ProxiesView), findsNothing);
      expect(_pageLabel('8 из 8'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Позже'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Позже'));
      await tester.pump();
      expect(find.byType(PortalTutorial), findsNothing);
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      expect(container.read(appSettingProvider).tutorialSeen, isTrue);
      expect(container.read(appSettingProvider).tutorialStep, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'scrolling desktop keeps Portals blocked while step 7 reveals the bolt',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = _container(
        Profile.normal(url: 'https://example.invalid/tour-narrow'),
      );
      addTearDown(container.dispose);
      container
          .read(appSettingProvider.notifier)
          .update(
            (s) => s.copyWith(
              tutorialSeen: true,
              tutorialVersion: tutorialVersion,
            ),
          );
      await _pumpApp(
        tester,
        container,
        shell: const _ScrollingDashboardShell(),
      );
      await _startTour(tester, fromStep: 6);
      TutorialBus.fire(TutorialEvent.pingAllStarted);
      await tester.pump(const Duration(milliseconds: 500));
      TutorialBus.fire(TutorialEvent.pingRowHeld);
      await tester.pump();
      TutorialBus.fire(TutorialEvent.pingRowHeld);
      await tester.pump();
      expect(_ok, findsOneWidget);
      expect(heroScroll.hasClients, isTrue);
      expect(heroScroll.position.maxScrollExtent, greaterThan(0));
      heroScroll.jumpTo(heroScroll.position.maxScrollExtent);
      await tester.pump();
      await tester.tap(_ok);
      await tester.pump(const Duration(milliseconds: 16));
      // While the dashboard scrolls back to the bolt, the spotlight must
      // continue blocking the adjacent Portals action.
      await tester.pump(const Duration(milliseconds: 180));
      final globe = find.byKey(tutorialKeys[TutorialTarget.globe]!);
      final globeCenter = tester.getCenter(globe);
      expect(globeCenter.dy, inInclusiveRange(0, 600));
      await tester.tapAt(globeCenter);
      await tester.pump();
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      expect(find.byKey(tutorialSpotlightKey), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('Теперь удерживайте кнопку молнии'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}