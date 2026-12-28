import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/core/xray_subscription.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/portal_runtime.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/hero.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/views/profiles/subscription_lights.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/ui/loading.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/scratch_temp.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

Profile _profile(int id) => Profile(
  id: id,
  type: ProfileType.url,
  url: 'https://example.invalid/subscription/$id',
  label: 'Subscription $id',
  autoUpdateDuration: Duration.zero,
);

void main() {
  testWidgets('first Network entry waits for the subscription rows before showing the dashboard', (tester) async {
    final rows = Completer<List<PortalRow>>();
    final groups = Completer<List<Group>>();
    final profile = _profile(1);
    final container = ProviderContainer(overrides: [
      profilesProvider.overrideWith(() => TestProfiles()),
      currentProfileIdProvider.overrideWithBuild((_, _) => null),
      profilePortalRowsProvider.overrideWith((ref) => rows.future),
      profilePortalGroupsProvider.overrideWith((ref) => groups.future),
      portalNoteIndexProvider.overrideWith((ref) async => const PortalNoteIndex.empty()),
      viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
    ]);
    globalState.container = container;
    container.read(themeSettingProvider.notifier).update(
      (state) => state.copyWith(style: ThemeStyle.enhanced),
    );
    container.read(patchClashConfigProvider.notifier).update(
      (state) => state.copyWith(mode: Mode.rule),
    );
    container.read(appSettingProvider.notifier).update(
      (state) => state.copyWith(tutorialSeen: true, portalSimpleIntroSeen: true),
    );
    try {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: DashboardView()),
      ));
      expect(find.byType(PortalServerList), findsNothing);
      container.read(profilesProvider.notifier).put(profile);
      container.read(currentProfileIdProvider.notifier).value = profile.id;
      await tester.pump();
      expect(find.byType(CommonCircleLoading), findsOneWidget);
      expect(find.byType(PortalServerList), findsNothing);
      expect(find.textContaining('Subscription 1'), findsNothing);
      await tester.pump(const Duration(seconds: 45));
      expect(find.byType(PortalServerList), findsNothing,
          reason: 'A slow parse must not reveal an empty working screen.');
      groups.complete([const Group(name: 'VPN - Main', type: GroupType.Selector,
          hidden: false, all: [Proxy(name: 'First node', type: 'ss')])]);
      await tester.pump();
      expect(find.byType(PortalServerList), findsNothing);
      rows.complete([const PortalRow(name: 'First node', type: 'ss')]);
      await tester.pump();
      await tester.pump();
      expect(find.byType(PortalServerList), findsOneWidget);
      expect(find.textContaining('Subscription 1'), findsWidgets);
      expect(find.text('First node'), findsWidgets);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    }
  });

  testWidgets('Simple entry waits for its child servers, not Network rows', (tester) async {
    final servers = Completer<List<XrayServerConfig>>();
    final profile = _profile(2);
    final container = ProviderContainer(overrides: [
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      xrayServersProvider.overrideWith((ref) => servers.future),
      profilePortalRowsProvider.overrideWith((ref) async => const []),
      portalNoteIndexProvider.overrideWith((ref) async => const PortalNoteIndex.empty()),
      viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
    ]);
    globalState.container = container;
    container.read(themeSettingProvider.notifier).update(
      (state) => state.copyWith(style: ThemeStyle.enhanced),
    );
    container.read(appSettingProvider.notifier).update(
      (state) => state.copyWith(tutorialSeen: true, portalSimpleIntroSeen: true),
    );
    container.read(patchClashConfigProvider.notifier).update(
      (state) => state.copyWith(mode: Mode.global),
    );
    container.read(portalProfileSlotsProvider.notifier).selectSimple(
      profile.id, SimplePortalFormat.xray,
    );
    try {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: DashboardView()),
      ));
      expect(find.byType(CommonCircleLoading), findsOneWidget);
      expect(find.byType(PortalServerList), findsNothing);
      await tester.pump(const Duration(seconds: 45));
      expect(find.byType(PortalServerList), findsNothing);
      servers.complete([const XrayServerConfig(name: 'Child node', protocol: 'vless',
        address: 'example.invalid', port: 443, config: {})]);
      await tester.pump();
      await tester.pump();
      expect(find.byType(PortalServerList), findsOneWidget);
      expect(find.text('Child node'), findsWidgets);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    }
  });

  testWidgets('a failed subscription parse leaves loading and shows the normal empty state', (tester) async {
    final rows = Completer<List<PortalRow>>();
    final groups = Completer<List<Group>>();
    final profile = _profile(3);
    final container = ProviderContainer(overrides: [
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      profilePortalRowsProvider.overrideWith((ref) => rows.future),
      profilePortalGroupsProvider.overrideWith((ref) => groups.future),
      portalNoteIndexProvider.overrideWith((ref) async => const PortalNoteIndex.empty()),
      viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
    ]);
    globalState.container = container;
    container.read(themeSettingProvider.notifier).update(
      (state) => state.copyWith(style: ThemeStyle.enhanced),
    );
    container.read(appSettingProvider.notifier).update(
      (state) => state.copyWith(tutorialSeen: true, portalSimpleIntroSeen: true),
    );
    container.read(patchClashConfigProvider.notifier).update(
      (state) => state.copyWith(mode: Mode.rule),
    );
    try {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: DashboardView()),
      ));
      expect(find.byType(PortalServerList), findsNothing);
      groups.complete(const []);
      rows.completeError(const FormatException('unreadable profile'));
      await tester.pump();
      await tester.pump();
      expect(container.read(profilePortalGroupsProvider).isLoading, isFalse);
      expect(container.read(profilePortalRowsProvider).hasError, isTrue);
      expect(find.byType(CommonCircleLoading), findsNothing);
      expect(find.byType(PortalServerList), findsOneWidget);
      expect(find.text('Proxy group is empty'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    }
  });

  testWidgets('cold entry uses primed subscription rows without waiting for another file read', (tester) async {
    final rows = Completer<List<PortalRow>>();
    final groups = Completer<List<Group>>();
    final profile = _profile(4);
    final container = ProviderContainer(overrides: [
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
      profilePortalRowsProvider.overrideWith((ref) => rows.future),
      profilePortalGroupsProvider.overrideWith((ref) => groups.future),
      portalNoteIndexProvider.overrideWith((ref) async => const PortalNoteIndex.empty()),
      viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
    ]);
    globalState.container = container;
    container.read(themeSettingProvider.notifier).update(
      (state) => state.copyWith(style: ThemeStyle.enhanced),
    );
    container.read(appSettingProvider.notifier).update(
      (state) => state.copyWith(tutorialSeen: true, portalSimpleIntroSeen: true),
    );
    container.read(patchClashConfigProvider.notifier).update(
      (state) => state.copyWith(mode: Mode.rule),
    );
    container.read(portalSavedRowsProvider.notifier).remember(profile.id, null,
      [const PortalRow(name: 'Saved node', type: 'ss')]);
    try {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: DashboardView()),
      ));
      expect(find.byType(PortalServerList), findsOneWidget);
      expect(find.text('Saved node'), findsWidgets);
    } finally {
      rows.complete(const []);
      groups.complete(const []);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    }
  });

  testWidgets(
    'a different variant of the same ticket replaces held Simple rows',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([_profile(1)])),
          currentProfileIdProvider.overrideWithBuild((_, _) => 1),
          xrayServersProvider.overrideWith((ref) async {
            final id = ref
                .watch(portalProfileSlotsProvider)
                .simpleProfileVariantId;
            return [
              XrayServerConfig(
                name: id == 'xray-0' ? 'First node' : 'Second node',
                protocol: 'vless',
                address: 'example.invalid',
                port: 443,
                config: const {},
              ),
            ];
          }),
          profilePortalRowsProvider.overrideWith((ref) async => const []),
          profilePortalGroupsProvider.overrideWith((ref) async => const []),
          portalNoteIndexProvider.overrideWith(
            (ref) async => const PortalNoteIndex.empty(),
          ),
          viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      final previous = portalRuntime.status.value;
      addTearDown(() => portalRuntime.status.value = previous);
      portalRuntime.status.value = const PortalRuntimeStatus(
        generation: 1,
        phase: 'Active',
        owner: PortalOwner.xray,
      );
      container
          .read(patchClashConfigProvider.notifier)
          .update((s) => s.copyWith(mode: Mode.global));
      final slots = container.read(portalProfileSlotsProvider.notifier);
      slots.selectSimple(1, SimplePortalFormat.xray, variantId: 'xray-0');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(
            locale: Locale('en'),
            child: Scaffold(body: PortalServerList(showFilterStrip: false)),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('First node'), findsOneWidget);
      portalRuntime.status.value = previous;
      await tester.pump();
      slots.selectSimple(1, SimplePortalFormat.xray, variantId: 'xray-1');
      await tester.pump();
      expect(find.text('First node'), findsNothing);
      await tester.pump();
      expect(find.text('First node'), findsNothing);
      expect(find.text('Second node'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a hidden selection cannot feed the dashboard from live or saved rows', (
    tester,
  ) async {
    final groups = [
      for (final name in ['One', 'Two', 'Three'])
        Group(
          name: name,
          type: GroupType.Selector,
          hidden: false,
          all: [Proxy(name: 'Live $name', type: 'ss')],
        ),
    ];
    final container = ProviderContainer(overrides: [
      profilesProvider.overrideWith(() => TestProfiles([_profile(1)])),
      currentProfileIdProvider.overrideWithBuild((_, _) => 1),
      groupsProvider.overrideWithValue(groups),
      profilePortalRowsProvider.overrideWith((ref) async => const []),
      portalNoteIndexProvider.overrideWith((ref) async => const PortalNoteIndex.empty()),
    ]);
    globalState.container = container;
    container.read(patchClashConfigProvider.notifier).update(
      (state) => state.copyWith(mode: Mode.rule),
    );
    container.read(portalGroupProvider.notifier).pick('Two');
    for (final group in groups) {
      container.read(portalSavedRowsProvider.notifier).remember(1, group.name, [
        PortalRow(name: 'Node ${group.name}', type: 'ss'),
        if (group.name == 'One') const PortalRow(name: 'Two', type: 'Selector'),
      ]);
    }
    try {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: Scaffold(body: PortalServerList(showFilterStrip: false))),
      ));
      expect(find.text('Node Two'), findsOneWidget);
      container.read(portalFiltersProvider.notifier).toggle('Two');
      await tester.pump();
      expect(find.text('Node Two'), findsNothing);
      expect(find.text('Two'), findsNothing);
      expect(find.text('Node One'), findsOneWidget);

      final previous = portalRuntime.status.value;
      addTearDown(() => portalRuntime.status.value = previous);
      portalRuntime.status.value = const PortalRuntimeStatus(
        generation: 1, phase: 'Active', owner: PortalOwner.mihomo,
      );
      await tester.pump();
      expect(find.text('Live One'), findsOneWidget);
      final filters = container.read(portalFiltersProvider.notifier);
      filters.toggle('Two');
      await tester.pump();
      expect(find.text('Live Two'), findsOneWidget);
      filters.toggle('Two');
      await tester.pump();
      expect(find.text('Live Two'), findsNothing);
      expect(find.text('Live One'), findsOneWidget);
      // A stale held answer for One must not win when Two becomes visible
      // again with the tunnel closed.
      portalRuntime.status.value = previous;
      filters.toggle('Two');
      await tester.pump();
      expect(find.text('Live One'), findsNothing);
      expect(find.text('Node Two'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    }
  });

  test('saved file projection follows the selected filter after async read', () async {
    final root = scratchTempDir('portal-selected-filter-');
    await useAppPaths(root);
    final profile = _profile(3);
    await (await profile.file).writeAsString('''
proxy-groups:
  - {name: VPN - Main, type: select, proxies: [Main node]}
  - {name: Special, type: select, proxies: [Special node]}
proxies:
  - {name: Main node, type: vless}
  - {name: Special node, type: trojan}
rules: [MATCH,VPN - Main]
''');
    final container = ProviderContainer(overrides: [
      profilesProvider.overrideWith(() => TestProfiles([profile])),
    ]);
    try {
      container.listen(currentProfileIdProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = profile.id;
      container.read(appSettingProvider.notifier).update(
        (settings) => withPortalGroup(settings, profile.id, false, 'Special'),
      );
      final rows = await container.read(profilePortalRowsProvider.future);
      expect(rows.map((row) => row.name), ['Special node']);
    } finally {
      container.dispose();
      await trashDir(root);
    }
  });

  testWidgets(
    'cold dashboard paints primed Network rows before availability and filters answer',
    (tester) async {
      final root = scratchTempDir('portal-dashboard-first-frame-');
      final profile = _profile(1);
      await tester.runAsync(() async {
        await useAppPaths(root);
        await (await profile.file).writeAsString('''
proxy-groups:
  - {name: VPN - Main, type: select, proxies: [First frame server, Second frame server]}
proxies:
  - {name: First frame server, type: vless, server: saved.invalid, port: 443}
  - {name: Second frame server, type: vless, server: second.invalid, port: 443}
rules: [MATCH,VPN - Main]
''');
      });
      final pendingRows = Completer<List<PortalRow>>();
      final pendingGroups = Completer<List<Group>>();
      final pendingHealth = Completer<FormatHealth>();
      final container = ProviderContainer(
        overrides: [
          initProvider.overrideWithBuild((_, _) => true),
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          profilePortalRowsProvider.overrideWith((ref) => pendingRows.future),
          profilePortalGroupsProvider.overrideWith(
            (ref) => pendingGroups.future,
          ),
          selectedModeHealthProvider(Mode.rule).overrideWith(
            (ref) => pendingHealth.future,
          ),
          xrayServersProvider.overrideWith((ref) async => const []),
          portalNoteIndexProvider.overrideWith(
            (ref) async => const PortalNoteIndex.empty(),
          ),
          viewSizeProvider.overrideWithBuild((_, _) => const Size(500, 550)),
        ],
      );
      try {
        globalState.container = container;
        container.listen(currentProfileIdProvider, (_, _) {});
        container.read(currentProfileIdProvider.notifier).value = profile.id;
        container.read(portalProfileSlotsProvider.notifier).restore((
          networkProfileId: profile.id,
          simpleProfileId: null,
          simpleProfileFormat: null,
          simpleProfileVariantId: null,
        ));
        container
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(mode: Mode.rule));
        container
            .read(appSettingProvider.notifier)
            .update(
              (settings) => settings.copyWith(
                portalPingRulesEnabled: false,
                portalPingXrayEnabled: false,
                tutorialSeen: true,
              ),
            );
        await tester.runAsync(() => primePortalSavedRows(container, profile));
        expect(container.read(portalSavedRowsProvider)['1:null']?.length, 2);
        expect(container.read(availableModesProvider), contains(Mode.rule));
        expect(
          container.read(portalAvailabilityProvider).engine.reason,
          'portal-format-pending',
        );
        tester.view.physicalSize = const Size(500, 550);
        tester.view.devicePixelRatio = 1;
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
        expect(find.byType(PortalModeSwitch), findsOneWidget);
        expect(find.byType(PortalServerList), findsOneWidget);
        final row = find.widgetWithText(ListTile, 'First frame server');
        expect(row, findsOneWidget);
        expect(tester.getRect(row).bottom, lessThan(550));
        final secondRow = find.byKey(
          const ValueKey('engine:Second frame server'),
        );
        expect(secondRow, findsOneWidget);
        expect(
          tester
              .getRect(find.widgetWithText(ListTile, 'Second frame server'))
              .top,
          lessThan(550),
        );
        expect(
          tester
              .widget<AnimatedOpacity>(
                find
                    .descendant(
                      of: secondRow,
                      matching: find.byType(AnimatedOpacity),
                    )
                    .first,
              )
              .opacity,
          1,
          reason:
              'Saved rows must paint on the first frame, not wait for entrance timers.',
        );
      } finally {
        await tester.pump(const Duration(milliseconds: 400));
        pendingRows.complete(const []);
        pendingGroups.complete(const []);
        pendingHealth.complete(const FormatHealth(1, null));
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.pump();
        await tester.runAsync(() => trashDir(root));
      }
    },
  );

  testWidgets('cold start keeps saved Network rows while refresh is pending', (
    tester,
  ) async {
    final root = scratchTempDir('portal-cold-rows-');
    final profile = _profile(1);
    await tester.runAsync(() async {
      await useAppPaths(root);
      await (await profile.file).writeAsString('''
proxy-groups:
  - name: VPN - Main
    type: select
    proxies: [Saved Network node]
  - name: Special
    type: select
    proxies: [Saved Special node]
proxies:
  - {name: Saved Network node, type: vless, server: saved.invalid, port: 443}
  - {name: Saved Special node, type: trojan, server: special.invalid, port: 443}
rules: [MATCH,VPN - Main]
''');
    });
    final pendingRefresh = Completer<List<PortalRow>>();
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        profilePortalRowsProvider.overrideWith((ref) => pendingRefresh.future),
        engineFormatStatusProvider.overrideWith((ref) async {
          await Future<void>.delayed(const Duration(seconds: 10));
          return (status: EngineFormatStatus.ok, reason: '');
        }),
        xrayServersProvider.overrideWith((ref) async => const []),
        profilePortalGroupsProvider.overrideWith((ref) async => const []),
        portalNoteIndexProvider.overrideWith(
          (ref) async => const PortalNoteIndex.empty(),
        ),
        viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
      ],
    );
    try {
      globalState.container = container;
      container.listen(currentProfileIdProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = profile.id;
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.rule));
      await tester.runAsync(() => primePortalSavedRows(container, profile));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(
            locale: Locale('en'),
            child: Scaffold(body: PortalServerList(showFilterStrip: false)),
          ),
        ),
      );
      expect(find.text('Saved Network node'), findsOneWidget);
      // A metadata change during refresh must not clear the projection.
      container
          .read(profilesProvider.notifier)
          .put(profile.copyWith(lastUpdateDate: DateTime.now()));
      await tester.pump();
      expect(find.text('Saved Network node'), findsOneWidget);
      container
          .read(appSettingProvider.notifier)
          .update(
            (settings) =>
                withPortalGroup(settings, profile.id, false, 'Special'),
          );
      await tester.pump();
      expect(find.text('Saved Special node'), findsOneWidget);
      expect(find.text('Saved Network node'), findsNothing);
    } finally {
      pendingRefresh.complete(const []);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
      await tester.runAsync(() => trashDir(root));
    }
  });

  testWidgets(
    'cold Simple list shows saved Xray rows before refresh finishes',
    (tester) async {
      final root = scratchTempDir('portal-cold-simple-');
      final profile = _profile(2);
      await tester.runAsync(() async {
        await useAppPaths(root);
        final file = await profile.file;
        await File('${file.path}.xray.txt').writeAsString(
          await File('test/fixtures/xray_happ.json').readAsString(),
        );
      });
      final pendingRefresh = Completer<List<XrayServerConfig>>();
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          xrayServersProvider.overrideWith((ref) => pendingRefresh.future),
          profilePortalRowsProvider.overrideWith((ref) async => const []),
          profilePortalGroupsProvider.overrideWith((ref) async => const []),
          portalNoteIndexProvider.overrideWith(
            (ref) async => const PortalNoteIndex.empty(),
          ),
          viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
        ],
      );
      try {
        globalState.container = container;
        container.listen(currentProfileIdProvider, (_, _) {});
        container.read(currentProfileIdProvider.notifier).value = profile.id;
        container.read(portalProfileSlotsProvider.notifier).restore((
          networkProfileId: null,
          simpleProfileId: profile.id,
          simpleProfileFormat: SimplePortalFormat.xray,
          simpleProfileVariantId: null,
        ));
        container
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(mode: Mode.global));
        await tester.runAsync(() => primePortalSavedRows(container, profile));
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(
              locale: Locale('en'),
              child: Scaffold(body: PortalServerList(showFilterStrip: false)),
            ),
          ),
        );
        expect(find.text('🇪🇪 Эстония'), findsOneWidget);
        container
            .read(profilesProvider.notifier)
            .put(profile.copyWith(lastUpdateDate: DateTime.now()));
        await tester.pump();
        expect(find.text('🇪🇪 Эстония'), findsOneWidget);
      } finally {
        pendingRefresh.complete(const []);
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump();
        await tester.runAsync(() => trashDir(root));
      }
    },
  );

  testWidgets(
    'cold Network list shows saved rows before the second format check resolves',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([_profile(1)])),
          engineFormatStatusProvider.overrideWith((ref) async {
            await Future<void>.delayed(const Duration(seconds: 10));
            return (status: EngineFormatStatus.ok, reason: '');
          }),
          profilePortalRowsProvider.overrideWith(
            (ref) async => const [
              PortalRow(name: 'Cached Network node', type: 'vless'),
            ],
          ),
          xrayServersProvider.overrideWith((ref) async => const []),
          profilePortalGroupsProvider.overrideWith((ref) async => const []),
          portalNoteIndexProvider.overrideWith(
            (ref) async => const PortalNoteIndex.empty(),
          ),
          viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
        ],
      );
      globalState.container = container;
      container.listen(currentProfileIdProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = 1;
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.rule));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(
            locale: Locale('en'),
            child: Scaffold(body: PortalServerList(showFilterStrip: false)),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Cached Network node'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'a different subscription never inherits the previous engine rows',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(
            () => TestProfiles([_profile(1), _profile(2)]),
          ),
          engineFormatStatusProvider.overrideWith((ref) async {
            return ref.watch(currentProfileIdProvider) == 1
                ? (status: EngineFormatStatus.ok, reason: '')
                : (
                    status: EngineFormatStatus.empty,
                    reason: 'no engine document',
                  );
          }),
          xrayServersProvider.overrideWith((ref) async => const []),
          profilePortalRowsProvider.overrideWith((ref) async => const []),
          profilePortalGroupsProvider.overrideWith((ref) async => const []),
          portalNoteIndexProvider.overrideWith(
            (ref) async => const PortalNoteIndex.empty(),
          ),
          viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container.listen(currentProfileIdProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = 1;
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.rule));
      container.listen(groupsProvider, (_, _) {});
      container.read(groupsProvider.notifier).value = [
        const Group(
          type: GroupType.Selector,
          name: 'PORTAL',
          all: [Proxy(name: 'Previous engine server', type: 'vless')],
        ),
      ];
      container.read(runTimeProvider.notifier).value = 1;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(
            locale: Locale('en'),
            child: Scaffold(body: PortalServerList(showFilterStrip: false)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Previous engine server'), findsOneWidget);

      container.read(runTimeProvider.notifier).value = null;
      container.read(groupsProvider.notifier).value = const [];
      container.read(currentProfileIdProvider.notifier).value = 2;
      await tester.pump();
      expect(
        find.text('Previous engine server'),
        findsNothing,
        reason:
            'The selected subscription has no Mihomo document or cached rows.',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 350));
    },
  );

  testWidgets(
    'mode control drops its held group when the subscription changes',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(
            () => TestProfiles([_profile(1), _profile(2)]),
          ),
          engineFormatStatusProvider.overrideWith((ref) async {
            return ref.watch(currentProfileIdProvider) == 1
                ? (status: EngineFormatStatus.ok, reason: '')
                : (
                    status: EngineFormatStatus.empty,
                    reason: 'no engine document',
                  );
          }),
          xrayServersProvider.overrideWith((ref) async => const []),
          profilePortalRowsProvider.overrideWith((ref) async => const []),
          profilePortalGroupsProvider.overrideWith((ref) async => const []),
          portalNoteIndexProvider.overrideWith(
            (ref) async => const PortalNoteIndex.empty(),
          ),
          viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container.listen(currentProfileIdProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = 1;
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.rule));
      container.listen(groupsProvider, (_, _) {});
      container.read(groupsProvider.notifier).value = [
        const Group(
          type: GroupType.Selector,
          name: 'PORTAL',
          all: [Proxy(name: 'Previous engine server', type: 'vless')],
        ),
      ];
      container.read(runTimeProvider.notifier).value = 1;
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(portalPingRulesEnabled: false));
      container.read(delayTestingGroupsProvider.notifier).start('PORTAL');
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(
            locale: Locale('en'),
            child: Scaffold(body: PortalModeSwitch()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(CommonCircleLoading), findsOneWidget);

      container.read(runTimeProvider.notifier).value = null;
      container.read(groupsProvider.notifier).value = const [];
      container.read(currentProfileIdProvider.notifier).value = 2;
      await tester.pump();
      expect(
        find.byType(CommonCircleLoading),
        findsNothing,
        reason: 'The old profile group cannot keep the mode control testing.',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 350));
    },
  );

  testWidgets(
    'selecting X-Ray from another subscription shows only its servers on mode entry',
    (tester) async {
      const chosenServer = XrayServerConfig(
        name: 'Chosen X-Ray server',
        protocol: 'vless',
        address: 'chosen.example.invalid',
        port: 443,
        config: <String, dynamic>{},
      );
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(
            () => TestProfiles([_profile(1), _profile(2)]),
          ),
          engineFormatStatusProvider.overrideWith(
            (ref) async => (
              status: ref.watch(currentProfileIdProvider) == 1
                  ? EngineFormatStatus.ok
                  : EngineFormatStatus.empty,
              reason: '',
            ),
          ),
          xrayServersProvider.overrideWith(
            (ref) async => ref.watch(currentProfileIdProvider) == 2
                ? const [chosenServer]
                : const <XrayServerConfig>[],
          ),
          profilePortalRowsProvider.overrideWith((ref) async => const []),
          profilePortalGroupsProvider.overrideWith((ref) async => const []),
          portalNoteIndexProvider.overrideWith(
            (ref) async => const PortalNoteIndex.empty(),
          ),
          viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container.listen(currentProfileIdProvider, (_, _) {});
      container.listen(groupsProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = 1;
      container.read(portalProfileSlotsProvider.notifier).restore((
        networkProfileId: 1,
        simpleProfileId: 1,
        simpleProfileFormat: SimplePortalFormat.xray,
        simpleProfileVariantId: null,
      ));
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.rule));
      container.read(groupsProvider.notifier).value = [
        const Group(
          type: GroupType.Selector,
          name: 'PORTAL',
          all: [Proxy(name: 'Previous engine server', type: 'vless')],
        ),
      ];
      container.read(runTimeProvider.notifier).value = 1;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            locale: const Locale('en'),
            child: Scaffold(
              body: Column(
                children: [
                  SubscriptionFormatsLights(
                    profile: _profile(2),
                    readHealth: (_) async => (
                      mihomo: const FormatHealth(0, FormatProblem.missing),
                      xray: const FormatHealth(1, null),
                      wireguard: const FormatHealth(0, FormatProblem.missing),
                      amnezia: false,
                    ),
                  ),
                  const Expanded(
                    child: PortalServerList(showFilterStrip: false),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Previous engine server'), findsOneWidget);
      await tester.tap(find.byKey(const Key('format-select-xray')));
      await tester.pump();
      expect(container.read(currentProfileIdProvider), 1);
      expect(find.text('Previous engine server'), findsOneWidget);

      container.read(runTimeProvider.notifier).value = null;
      container.read(groupsProvider.notifier).value = const [];
      container.read(setupActionProvider.notifier).changeMode(Mode.global);
      await tester.pump(const Duration(milliseconds: 350));
      expect(container.read(currentProfileIdProvider), 2);
      expect(find.text('Chosen X-Ray server'), findsOneWidget);
      expect(find.text('Previous engine server'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 350));
    },
  );
}
