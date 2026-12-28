import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/home.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/edit.dart';
import 'package:fl_clash/views/dashboard/hero.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/views/dashboard/wide.dart';
import 'package:fl_clash/views/dashboard/widgets/widgets.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _defaults = [
  DashboardWidget.currentOutbound,
  DashboardWidget.networkSpeed,
  DashboardWidget.outboundMode,
  DashboardWidget.serviceStatus,
  DashboardWidget.intranetIp,
  DashboardWidget.memoryInfo,
  DashboardWidget.connectionStats,
];

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  required Size size,
  PageLabel initial = PageLabel.tools,
  ThemeStyle theme = ThemeStyle.space,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  navigationPort = navigation;
  addTearDown(() => navigationPort = null);
  final container = ProviderContainer(
    overrides: [
      profilesProvider.overrideWith(TestProfiles.new),
      announcementProvider.overrideWithValue('Home only'),
    ],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  container.read(viewSizeProvider.notifier).value = size;
  container
      .read(themeSettingProvider.notifier)
      .update((s) => s.copyWith(style: theme));
  container.read(currentPageLabelProvider.notifier).toPage(initial);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const TestApp(child: HomePage()),
    ),
  );
  await tester.pump();
  return container;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump();
}

void main() {
  testWidgets('a hidden or inactive diagnostic grid stops memory polling', (
    tester,
  ) async {
    var polls = 0;
    await runZoned(
      () async {
        final container = await _pump(
          tester,
          size: const Size(1440, 960),
          initial: PageLabel.diagnostics,
        );
        final window = container.read(portalWindowVisualProvider.notifier);
        const period = Duration(seconds: 2);
        await tester.pump(period);
        expect(polls, greaterThan(0));
        final beforeHide = polls;
        window.setVisible(false);
        await tester.pump();
        await tester.pump(period);
        expect(polls, beforeHide);
        window.setVisible(true);
        await tester.pump();
        await tester.pump(period);
        expect(polls, greaterThan(beforeHide));
        container
            .read(currentPageLabelProvider.notifier)
            .toPage(PageLabel.tools);
        await _settle(tester);
        final beforeLeave = polls;
        await tester.pump(period);
        expect(polls, beforeLeave);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(period);
        expect(polls, beforeLeave);
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (zone, parent, _, duration, callback) =>
            parent.createTimer(zone, duration, () {
              if (duration == const Duration(seconds: 2)) polls++;
              callback();
            }),
      ),
    );
  });

  testWidgets(
    'wide edits persist separately and do not claim the home layout',
    (tester) async {
      final container = await _pump(
        tester,
        size: const Size(1440, 960),
        initial: PageLabel.diagnostics,
      );
      final before = container.read(appSettingProvider);
      await tester.tap(find.byTooltip('Edit diagnostics'));
      await _settle(tester);
      expect(
        tester.widget<DashboardEditor>(find.byType(DashboardEditor)).widgets,
        _defaults,
      );
      await tester.tap(find.byTooltip('Remove Network speed'));
      await _settle(tester);
      final remaining = [..._defaults]..remove(DashboardWidget.networkSpeed);
      expect(container.read(appSettingProvider).diagnosticsWidgets, remaining);
      final list = tester.widget<SliverReorderableList>(
        find.byType(SliverReorderableList),
      );
      list.onReorderItem!(2, 1);
      await _settle(tester);
      final ordered = [...remaining];
      ordered.insert(1, ordered.removeAt(2));
      await tester.tap(find.byTooltip('Done'));
      await _settle(tester);
      final after = container.read(appSettingProvider);
      expect(after.dashboardWidgets, before.dashboardWidgets);
      expect(after.dashboardWidgetsChosen, before.dashboardWidgetsChosen);
      expect(after.ownedSettings, before.ownedSettings);
      expect(
        AppSettingProps.fromJson(
          jsonDecode(jsonEncode(after)),
        ).diagnosticsWidgets,
        ordered,
      );
      expect(
        tester.widget<WideDashboard>(find.byType(WideDashboard)).cards,
        ordered,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'phone: Tools opens the same ordered diagnostic cards in every theme',
    (tester) async {
      final container = await _pump(tester, size: const Size(390, 844));
      expect(find.byType(ToolsView), findsOneWidget);
      expect(find.byType(DiagnosticsView), findsNothing);
      await tester.tap(find.text('Diagnostics'));
      await _settle(tester);
      final diagnostics = find.byType(DiagnosticsView);
      expect(diagnostics, findsOneWidget);
      expect(
        find.descendant(of: diagnostics, matching: find.text('Diagnostics')),
        findsOneWidget,
      );
      for (final style in ThemeStyle.values) {
        container
            .read(themeSettingProvider.notifier)
            .update((s) => s.copyWith(style: style));
        await tester.pump();
        expect(find.byType(HeroDashboard), findsNothing);
        expect(find.byType(WideDashboard), findsNothing);
        expect(find.byType(ProfilesCard), findsNothing);
        expect(find.byType(AnnouncementCard), findsNothing);
        final positions = [
          for (final type in [
            CurrentOutboundCard,
            NetworkSpeedCard,
            OutboundModeCard,
            ServiceStatusCard,
            IntranetIpCard,
            MemoryInfo,
            ConnectionStatsCard,
          ])
            tester.getTopLeft(find.byType(type)).dy,
        ];
        expect(positions, orderedEquals([...positions]..sort()));
        expect(
          PortalVisualFocusScope.dataVisibleOf(
            tester.element(find.byType(MemoryInfo)),
          ),
          isTrue,
        );
      }
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.byType(DiagnosticsView), findsNothing);
      expect(find.byType(ToolsView), findsOneWidget);
      expect(container.read(currentPageLabelProvider), PageLabel.tools);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'sidebar: original dashboard and diagnostic grid stay separate, Back releases probes',
    (tester) async {
      final container = await _pump(
        tester,
        size: const Size(1440, 960),
        initial: PageLabel.dashboard,
        theme: ThemeStyle.original,
      );
      expect(find.byType(AnnouncementCard), findsOneWidget);
      final home = tester
          .widget<WideDashboard>(find.byType(WideDashboard))
          .cards;
      expect(home, contains(DashboardWidget.profiles));
      await tester.tap(find.byKey(const ValueKey('Diagnostics')));
      await _settle(tester);
      expect(container.read(shownPageLabelProvider), PageLabel.diagnostics);
      expect(
        tester.widget<WideDashboard>(find.byType(WideDashboard)).cards,
        _defaults,
      );
      expect(find.byType(AnnouncementCard), findsNothing);
      expect(find.byType(ProfilesCard), findsNothing);
      expect(
        PortalVisualFocusScope.dataVisibleOf(
          tester.element(find.byType(MemoryInfo)),
        ),
        isTrue,
      );
      await tester.tap(find.byTooltip('Back'));
      await _settle(tester);
      expect(container.read(shownPageLabelProvider), PageLabel.dashboard);
      expect(
        tester.widget<WideDashboard>(find.byType(WideDashboard)).cards,
        home,
      );
      expect(
        find.descendant(
          of: find.byType(DiagnosticsView, skipOffstage: false),
          matching: find.byType(ServiceStatusCard, skipOffstage: false),
          skipOffstage: false,
        ),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'new and upgraded settings start with diagnostic cards, not home cards',
    () {
      final old = AppSettingProps.fromJson({
        'dashboardWidgetsChosen': true,
        'dashboardWidgets': ['currentOutbound', 'profiles', 'proxyGroups'],
      });
      for (final settings in [const AppSettingProps(), old]) {
        expect(
          settings.toJson()['diagnosticsWidgets'],
          _defaults.map((w) => w.name),
        );
        expect(settings.dashboardWidgets, isNot(_defaults));
      }
      expect(old.dashboardWidgetsChosen, isTrue);
      expect(old.dashboardWidgets.last, DashboardWidget.proxyGroups);
    },
  );

  test(
    'diagnostic card order survives a restore without duplicate or retired cards',
    () {
      final settings = AppSettingProps.fromJson({
        'diagnosticsWidgets': [
          'memoryInfo',
          'unknown',
          'memoryInfo',
          'currentOutbound',
        ],
      });
      expect(settings.toJson()['diagnosticsWidgets'], [
        'memoryInfo',
        'currentOutbound',
      ]);
      expect(settings.dashboardWidgetsChosen, isFalse);
    },
  );

  test(
    'Diagnostics has its own destination without replacing the dashboard',
    () {
      for (final network in [true, false]) {
        final items = navigation.getItems(
          hasProxies: true,
          portalNetwork: network,
        );
        expect(items.first.label, PageLabel.dashboard);
        final diagnostics = items.where(
          (item) => item.label == PageLabel.diagnostics,
        );
        expect(diagnostics, hasLength(1));
        expect(diagnostics.single.modes, contains(NavigationItemMode.desktop));
        expect(
          diagnostics.single.modes,
          isNot(contains(NavigationItemMode.mobile)),
        );
      }
    },
  );
}
