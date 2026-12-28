// R-066: the filter editor rows carry exactly one leading drag handle — never a second,
// trailing handle the desktop default would add. The platform is forced to macOS so the
// default `ReorderableListView` would otherwise paint a right-hand handle per row.
//
//   flutter test test/views/dashboard/filter_editor_handle_test.dart

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/card.dart' show CommonCard;
import 'package:fl_clash/views/proxies/common.dart';
import 'package:fl_clash/views/proxies/list.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/views/proxies/tab.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

Group _group(String name) => Group(
  type: GroupType.Selector,
  name: name,
  hidden: false,
  now: 'Server $name',
  all: [Proxy(name: 'Server $name', type: 'ss')],
);

void main() {
  testWidgets('a hidden card keeps its column when the neighbours close', (
    tester,
  ) async {
    const size = Size(1320, 900);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final profile = Profile.normal();
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        viewSizeProvider.overrideWithBuild((_, _) => size),
        groupsProvider.overrideWithValue([
          for (var i = 0; i < 9; i++) _group('G$i'),
        ]),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(patchClashConfigProvider.notifier)
        .update((config) => config.copyWith(mode: Mode.rule));
    container
        .read(proxiesStyleSettingProvider.notifier)
        .update((style) => style.copyWith(type: ProxiesType.list));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: ProxiesView()),
      ),
    );
    await tester.pumpAndSettle();
    Finder header(String name) =>
        find.byWidgetPredicate((w) => w is ListHeader && w.group.name == name);
    final neighbour = header('G7');
    final before = tester.getTopLeft(neighbour);
    expect(before.dx, greaterThan(tester.getTopLeft(header('G6')).dx));
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: header('G4'), matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Portals'));
    await tester.pumpAndSettle();
    expect(header('G4'), findsNothing);
    expect(tester.getTopLeft(neighbour).dx, before.dx);
    expect(tester.getTopLeft(neighbour).dy, lessThan(before.dy));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a narrow inline card grows with the system text size', (
    tester,
  ) async {
    const size = Size(340, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final profile = Profile.normal();
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue([
          _group('Alpha'),
          _group('Beta'),
          _group('Gamma'),
        ]),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(patchClashConfigProvider.notifier)
        .update((config) => config.copyWith(mode: Mode.rule));
    container.read(portalFilterModeProvider.notifier).setEditing(true);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          locale: Locale('en'),
          child: MediaQuery(
            data: MediaQueryData(size: size, textScaler: TextScaler.linear(3)),
            child: ProxiesView(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(ListHeader).first).height,
      greaterThan(80),
    );
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(container.read(portalFiltersProvider).hidden, {'Alpha'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final reduceMotion in [false, true]) {
    testWidgets('eye keeps the server cards and closes the gap in place '
        '(reduced motion: $reduceMotion)', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final profile = Profile.normal().copyWith(unfoldSet: {'Gamma'});
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
          groupsProvider.overrideWithValue([
            _group('Alpha'),
            _group('Beta'),
            _group('Gamma'),
          ]),
        ],
      );
      globalState.container = container;
      container
          .read(patchClashConfigProvider.notifier)
          .update((config) => config.copyWith(mode: Mode.rule));
      container
          .read(proxiesStyleSettingProvider.notifier)
          .update((style) => style.copyWith(type: ProxiesType.list));
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            locale: const Locale('en'),
            child: MediaQuery(
              data: MediaQueryData.fromView(
                tester.view,
              ).copyWith(disableAnimations: reduceMotion),
              child: const ProxiesView(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder header(String name) => find.byWidgetPredicate(
        (w) => w is ListHeader && w.group.name == name,
      );
      final alpha = header('Alpha');
      final beta = header('Beta');
      final gamma = header('Gamma');
      final list = tester.state(find.byType(ProxiesListView));
      final original = tester.element(alpha);
      final card = find.descendant(
        of: alpha,
        matching: find.byType(CommonCard),
      );
      final originalCard = tester.element(card);
      final eye = tester.getCenter(find.byTooltip('Filters'));
      final height = tester.getSize(alpha).height;
      final route = ModalRoute.of(original);
      double gap() =>
          tester.getTopLeft(gamma).dy - tester.getBottomLeft(alpha).dy;
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      expect(find.byType(ReorderableListView), findsNothing);
      expect(tester.state(find.byType(ProxiesListView)), same(list));
      expect(tester.element(alpha), same(original));
      expect(ModalRoute.of(tester.element(beta)), same(route));
      expect(tester.getCenter(find.byTooltip('Portals')), eye);
      expect(tester.element(card), same(originalCard));
      expect(tester.getSize(alpha).height, lessThan(height));
      expect(tester.widget<ListHeader>(gamma).isExpand, isFalse);
      expect(find.byType(Switch), findsNWidgets(3));
      final toggle = find.descendant(of: beta, matching: find.byType(Switch));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).value, isFalse);
      final open = gap();
      await tester.tap(find.byTooltip('Portals'));
      await tester.pump();
      if (!reduceMotion) {
        expect(beta, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 120));
        expect(gap(), inExclusiveRange(12, open));
        expect(
          tester.getTopLeft(beta).dy,
          lessThan(tester.getBottomLeft(alpha).dy),
        );
        await tester.pumpAndSettle();
      }
      expect(beta, findsNothing);
      expect(tester.widget<ListHeader>(gamma).isExpand, isTrue);
      expect(tester.getSize(alpha).height, height);
      final closed = gap();
      expect(closed, lessThan(open));
      await tester.tap(find.byTooltip('Filters'));
      await tester.pump();
      if (!reduceMotion) {
        await tester.pump(const Duration(milliseconds: 120));
        expect(gap(), inExclusiveRange(closed, open));
        await tester.pumpAndSettle();
      }
      expect(gap(), closeTo(open, 0.1));
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(tester.element(alpha), same(original));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }

  testWidgets(
    'the filter editor rows have one leading handle and no right handle',
    (tester) async {
      // Must be reset inside the body: the binding asserts every foundation debug
      // variable is unset before the package-level tearDowns run.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final profile = Profile.normal(
          url: 'https://example.invalid/editor-handle',
        );
        final container = ProviderContainer(
          overrides: [
            profilesProvider.overrideWith(() => TestProfiles([profile])),
            currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
            groupsProvider.overrideWithValue([
              _group('Alpha'),
              _group('Beta'),
              _group('Gamma'),
            ]),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;
        container
            .read(proxiesStyleSettingProvider.notifier)
            .update((state) => state.copyWith(type: ProxiesType.tab));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(locale: Locale('en'), child: ProxiesView()),
          ),
        );
        await tester.pumpAndSettle();
        final portals = tester.state(find.byType(ProxiesView));
        final tabs = tester.state(find.byType(ProxiesTabView));
        final route = ModalRoute.of(portals.context);
        await tester.tap(find.byTooltip('Filters'));
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(ProxiesView)), same(portals));
        expect(
          ModalRoute.of(tester.element(find.byType(ProxiesTabView))),
          same(route),
        );

        expect(tester.state(find.byType(ProxiesTabView)), same(tabs));
        // One leading drag handle per tab, no trailing default handle.
        expect(
          find.byType(FilterDragHandle),
          findsNWidgets(3),
          reason: 'one leading handle per row, no second handle on the right',
        );
        // The trailing slot holds the visibility switch, not a drag handle.
        expect(find.byType(Switch), findsNWidgets(3));
        final beta = find.byWidgetPredicate(
          (w) => w is PortalFilterSwitch && w.name == 'Beta',
        );
        await tester.tap(beta);
        await tester.pumpAndSettle();
        expect(container.read(portalFiltersProvider).hidden, {'Beta'});
        expect(beta, findsOneWidget);
        await tester.tap(find.byTooltip('Portals'));
        await tester.pumpAndSettle();
        expect(find.text('Beta', findRichText: true), findsNothing);
        expect(tester.state(find.byType(ProxiesTabView)), same(tabs));
        expect(find.byType(ReorderableListView), findsNothing);
        expect(route!.willHandlePopInternally, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
