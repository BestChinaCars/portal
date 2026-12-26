import 'dart:convert';
import 'dart:io';

import '../helpers/scratch_temp.dart';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/manager/core_manager.dart';
import 'package:fl_clash/manager/status_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/route_state.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart'
    show engineDelayProvider;
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/app_paths.dart';
import '../helpers/preferences.dart';
import '../helpers/test_database_providers.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

const _nullProfileSetupState = SetupState(
  profileId: null,
  profileLastUpdateDate: null,
  profileType: ProfileType.file,
  extendType: ExtendType.standard,
  rules: [],
  proxyGroups: [],
  addedRules: [],
  script: null,
  overrides: ProfileOverrides(),
);

const _crash = CoreEvent(type: CoreEventType.crash, data: 'boom');

CoreEvent _geoUpdate({
  bool updating = false,
  bool skipped = false,
  String? error,
}) {
  return CoreEvent(
    type: CoreEventType.geoUpdate,
    data: <String, dynamic>{
      'type': 'MMDB',
      'updating': updating,
      'skipped': skipped,
      'error': error,
    },
  );
}

class _ApplyRecordingSetupAction extends SetupAction {
  int updates = 0;
  int applies = 0;
  int globalRulesApplies = 0;
  final List<bool> appliedForce = [];

  @override
  void applyIfGlobalRulesUsed() => globalRulesApplies++;

  @override
  Future<void> updateConfigDebounce() async {
    updates++;
  }

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applies++;
    appliedForce.add(force);
  }
}

class _CrashRecordingCoreAction extends CoreAction {
  final List<String> crashes = [];

  @override
  Future<void> restartAfterCrash(String reason) async => crashes.add(reason);
}

_MockCoreHandlerInterface _coreInterface() {
  final coreInterface = _MockCoreHandlerInterface();
  when(() => coreInterface.startLog()).thenAnswer((_) {});
  when(() => coreInterface.stopLog()).thenAnswer((_) {});
  return coreInterface;
}

List<String> _crashesOf(ProviderContainer container) =>
    (container.read(coreActionProvider.notifier) as _CrashRecordingCoreAction)
        .crashes;

/// TUN is on by default, and authorizing it has no place in a test.
const _tunOff = PatchClashConfig(tun: Tun(enable: false));
/// The Network (Mihomo) engine path: the Simple portal skips the Core, so
/// engine-behaviour tests pin the mode instead of inheriting the fresh-install
/// Simple default.
const _tunOffRule = PatchClashConfig(mode: Mode.rule, tun: Tun(enable: false));

Future<ProviderContainer> _pumpCoreManager(
  WidgetTester tester,
  CoreHandlerInterface coreInterface, {
  List<Override> overrides = const [],
  PatchClashConfig patchConfig = _tunOff,
}) async {
  final container = ProviderContainer(
    overrides: [
      coreHandlerProvider.overrideWithValue(
        CoreController.scoped(coreInterface),
      ),
      patchClashConfigProvider.overrideWithBuild((_, _) => patchConfig),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: globalState.navigatorKey,
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        builder: (context, child) {
          globalState.measure = Measure.of(context, 1);
          return StatusManager(child: child!);
        },
        home: const CoreManager(child: SizedBox()),
      ),
    ),
  );
  return container;
}

// Loading.stop leaves a minDuration timer (up to 1000ms) pending after
// setupConfig resolves. Polling on the actual outcome instead of a fixed
// pump budget avoids racing it, and draining past it here keeps its
// callback from firing on a disposed container.
Future<void> _waitForSetupToSettle(
  WidgetTester tester,
  bool Function() condition,
) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final drainDeadline = DateTime.now().add(
      const Duration(milliseconds: 1100),
    );
    while (DateTime.now().isBefore(drainDeadline)) {
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
}

void main() {
  late Directory profileSwitchTempDir;

  setUpAll(() async {
    registerFallbackValue(const SetupParams(selectedMap: {}, testUrl: ''));
    await AppLocalizations.load(const Locale('en'));
    profileSwitchTempDir = scratchTempDir('core_manager');
    await useAppPaths(profileSwitchTempDir);
  });

  tearDownAll(() => trashDir(profileSwitchTempDir));

  testWidgets('Android quick setup keeps new delay events on the active trail', (
    tester,
  ) async {
    final oldMd5 = globalState.lastConfigMd5;
    final oldCounts = globalState.lastConfigCounts;
    system.setAndroidForTesting(true);
    addTearDown(() {
      system.setAndroidForTesting(null);
      globalState.lastConfigMd5 = oldMd5;
      globalState.lastConfigCounts = oldCounts;
    });
    await mockPreferences();
    final prefs = await SharedPreferences.getInstance();
    final profile = Profile.normal(label: 'network');
    final core = _coreInterface();
    when(() => core.setupConfig(any())).thenAnswer((_) async => '');
    when(core.getExternalProviders).thenAnswer((_) async => []);
    when(core.getProxies).thenAnswer(
      (_) async => const ProxiesData(
        all: ['Auto'],
        proxies: {
          'Auto': {
            'name': 'Auto',
            'type': 'URLTest',
            'all': ['node'],
          },
          'node': {'name': 'node', 'type': 'ss'},
        },
      ),
    );
    final container = await _pumpCoreManager(
      tester,
      core,
      patchConfig: _tunOffRule,
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        setupStateProvider.overrideWith((_, _) => _nullProfileSetupState),
      ],
    );
    globalState.container = container;
    container.listen(sharedStateProvider, (_, _) {});
    await tester.runAsync(
      () async => (await profile.file).writeAsString(
        'proxies: [{name: node, type: direct}]',
      ),
    );
    SetupParams? saved;
    final applying = container
        .read(setupActionProvider.notifier)
        .applyProfile(
          force: true,
          silence: true,
          preloadInvoke: () async {
            // Android can read the stored state as soon as the service starts.
            saved = SharedState.fromJson(
              jsonDecode(prefs.getString('sharedState')!),
            ).setupParams!;
          },
        );
    await _waitForSetupToSettle(tester, () => saved != null);
    expect(await applying, isTrue);
    final applied =
        verify(() => core.setupConfig(captureAny())).captured.single
            as SetupParams;
    void emit(SetupParams params, int ms, int generation) {
      coreEventManager.sendEvent(
        CoreEvent(
          type: CoreEventType.delay,
          data: {
            'name': 'node',
            'url': 'http://localhost/204',
            'record-id': 'node-$ms',
            'value': ms,
            'profile-id': params.profileId,
            'history-scope': params.historyScope,
            'generation': generation,
          },
        ),
      );
    }

    for (final ms in [532, 418, 435]) {
      emit(applied, ms, 1);
    }
    await tester.pump();
    expect(container.read(engineDelayProvider)['node'], [435, 418, 532]);
    emit(saved!, 502, 2);
    await tester.pump();
    expect(container.read(engineDelayProvider)['node'], [502, 435, 418]);
    // Later debounced saves must retain the very same scope.
    final refreshed = container.read(sharedStateProvider).setupParams!;
    expect(refreshed.profileId, profile.id);
    expect(refreshed.historyScope, applied.historyScope);
    await tester.pump(const Duration(milliseconds: 350));
    debouncer.cancel(FunctionTag.updateDelay);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'native Auto group reports shift older slots instead of replacing',
    (tester) async {
      final core = _MockCoreHandlerInterface();
      when(() => core.startLog()).thenAnswer((_) {});
      when(() => core.stopLog()).thenAnswer((_) {});
      final container = await _pumpCoreManager(
        tester,
        core,
        patchConfig: const PatchClashConfig(
          mode: Mode.rule,
          tun: Tun(enable: false),
        ),
      );
      container.read(engineDelayProvider);
      final scope = container
          .read(portalDelayReportsProvider.notifier)
          .activate(null);
      for (final id in const ['first', 'second', 'third']) {
        coreEventManager.sendEvent(
          CoreEvent(
            type: CoreEventType.delay,
            data: {
              'name': 'Auto',
              'url': 'https://example.invalid/204',
              'value': 210,
              'record-id': 'Auto|$id',
              'history-scope': scope,
              'generation': 1,
            },
          ),
        );
        await tester.pump();
        expect(
          container.read(portalDelayReportsProvider),
          contains('Auto'),
          reason:
              'profile=${container.read(currentProfileIdProvider)} mode=${container.read(patchClashConfigProvider).mode} scope=$scope',
        );
      }
      expect(container.read(engineDelayProvider)['Auto'], [210, 210, 210]);
      await tester.pump(const Duration(milliseconds: 350));
      debouncer.cancel(FunctionTag.updateDelay);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('duplicate crash events disconnect the core only once', (
    tester,
  ) async {
    final coreInterface = _MockCoreHandlerInterface();
    when(() => coreInterface.stopLog()).thenAnswer((_) {});
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(
          CoreController.scoped(coreInterface),
        ),
        coreActionProvider.overrideWith(_CrashRecordingCoreAction.new),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: CoreManager(child: SizedBox())),
      ),
    );
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    final transitions = <CoreStatus>[];
    final subscription = container.listen<CoreStatus>(
      coreStatusProvider,
      (_, next) => transitions.add(next),
    );
    addTearDown(subscription.close);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

    coreEventManager.sendEvent(_crash);
    coreEventManager.sendEvent(_crash);
    await tester.pump();

    expect(container.read(coreStatusProvider), CoreStatus.disconnected);
    expect(transitions, [CoreStatus.disconnected]);
    expect(_crashesOf(container), ['boom']);
    verifyNever(() => coreInterface.stop());

    await tester.pumpWidget(const SizedBox());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('a crash while the app is visible surfaces the message', (
    tester,
  ) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(
      tester,
      coreInterface,
      overrides: [
        coreActionProvider.overrideWith(_CrashRecordingCoreAction.new),
      ],
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;

    coreEventManager.sendEvent(_crash);
    await tester.pump();

    expect(container.read(coreStatusProvider), CoreStatus.disconnected);
    expect(find.text('boom'), findsOneWidget);
    expect(_crashesOf(container), ['boom']);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a crash is ignored when the core is not connected', (
    tester,
  ) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(
      tester,
      coreInterface,
      overrides: [
        coreActionProvider.overrideWith(_CrashRecordingCoreAction.new),
      ],
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    container.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    final transitions = <CoreStatus>[];
    final subscription = container.listen<CoreStatus>(
      coreStatusProvider,
      (_, next) => transitions.add(next),
    );
    addTearDown(subscription.close);

    coreEventManager.sendEvent(_crash);
    await tester.pump();

    expect(container.read(coreStatusProvider), CoreStatus.connecting);
    expect(transitions, isEmpty);
    expect(find.text('boom'), findsNothing);
    expect(_crashesOf(container), isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the log stream follows the openLogs setting', (tester) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(tester, coreInterface);
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pump();

    verify(() => coreInterface.stopLog()).called(1);
    verifyNever(() => coreInterface.startLog());

    container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(openLogs: true));
    await tester.pump();

    verify(() => coreInterface.startLog()).called(1);

    container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(openLogs: false));
    await tester.pump();

    verify(() => coreInterface.stopLog()).called(1);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the log stream waits for the core and is restored on '
      'every connection', (tester) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(tester, coreInterface);
    container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(openLogs: true));
    await tester.pump();

    verifyNever(() => coreInterface.startLog());
    verifyNever(() => coreInterface.stopLog());

    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pump();

    verify(() => coreInterface.startLog()).called(1);

    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await tester.pump();
    container.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    await tester.pump();

    verifyNever(() => coreInterface.startLog());

    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pump();

    verify(() => coreInterface.startLog()).called(1);
    verifyNever(() => coreInterface.stopLog());

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a setting the Core patches live is not re-applied', (
    tester,
  ) async {
    final setupAction = _ApplyRecordingSetupAction();
    final container = await _pumpCoreManager(
      tester,
      _coreInterface(),
      overrides: [setupActionProvider.overrideWith(() => setupAction)],
    );

    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global, mixedPort: 8899));
    await tester.pump();

    expect(setupAction.updates, 1);
    expect(setupAction.applies, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a setting only a setup carries re-applies the profile', (
    tester,
  ) async {
    final setupAction = _ApplyRecordingSetupAction();
    final container = await _pumpCoreManager(
      tester,
      _coreInterface(),
      overrides: [setupActionProvider.overrideWith(() => setupAction)],
    );

    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(hosts: const {'a.test': '1.1.1.1'}));
    await tester.pump();
    container
        .read(networkSettingProvider.notifier)
        .update(
          (state) => state.copyWith(appendSystemDns: !state.appendSystemDns),
        );
    await tester.pump();

    expect(setupAction.applies, 2);
    expect(setupAction.updates, 0);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a test URL change forces the apply, which alone hands it '
      'over', (tester) async {
    final setupAction = _ApplyRecordingSetupAction();
    final container = await _pumpCoreManager(
      tester,
      _coreInterface(),
      overrides: [setupActionProvider.overrideWith(() => setupAction)],
    );

    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(hosts: const {'a.test': '1.1.1.1'}));
    await tester.pump();
    container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(testUrl: 'https://probe.test/204'));
    await tester.pump();

    expect(setupAction.appliedForce, [false, true]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a change to the global added rules, not their first load, '
      'asks for an apply', (tester) async {
    final setupAction = _ApplyRecordingSetupAction();
    final container = await _pumpCoreManager(
      tester,
      _coreInterface(),
      overrides: [
        setupActionProvider.overrideWith(() => setupAction),
        globalRulesProvider.overrideWith(() => TestGlobalRules()),
      ],
    );
    await tester.pump();
    expect(setupAction.globalRulesApplies, 0);

    container.read(globalRulesProvider.notifier).value = [
      const Rule(id: 1, content: 'a.test', ruleTarget: 'DIRECT'),
    ];
    await tester.pump();

    expect(setupAction.globalRulesApplies, 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('request events drive subscription filter traffic, not demo labels', (tester) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(tester, coreInterface);
    coreEventManager.sendEvent(CoreEvent(
      type: CoreEventType.request,
      data: {
        ...TrackerInfo(
          id: 'real-filter-flow',
          start: DateTime.now(),
          metadata: const Metadata(),
          chains: const ['Exit node', 'Subscribed Filter'],
          rule: 'MATCH',
          rulePayload: '',
        ).toJson(),
        'metadata': <String, dynamic>{},
      },
    ));
    await tester.pump();
    coreEventManager.sendEvent(const CoreEvent(
      type: CoreEventType.requestTraffic,
      data: [{'id': 'real-filter-flow', 'upload': 1024, 'download': 2048}],
    ));
    await tester.pump();
    final names = container.read(portalFlowProvider.notifier)
        .visible(['Subscribed Filter'], DateTime.now())
        .map((row) => row.name);
    expect(names, ['DIRECT', 'Subscribed Filter']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('traffic for a connection the feed never announced never invents a row', (tester) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(tester, coreInterface);
    coreEventManager.sendEvent(const CoreEvent(
      type: CoreEventType.requestTraffic,
      data: [{'id': 'never-announced', 'upload': 4096, 'download': 0}],
    ));
    await tester.pump();
    // Unknown ids only ask for a snapshot baseline; they cannot fabricate
    // movement from counters that may predate the ledger.
    expect(
      container
          .read(portalFlowProvider.notifier)
          .visible(['Subscribed Filter'], DateTime.now())
          .map((row) => row.name),
      ['DIRECT'],
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('core logs are recorded for the logs view', (tester) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(tester, coreInterface);

    coreEventManager.sendEvent(
      const CoreEvent(
        type: CoreEventType.log,
        data: {'LogLevel': 'info', 'Payload': 'hello'},
      ),
    );
    await tester.pump();

    expect(
      container.read(logsProvider).list.map((log) => log.payload),
      contains('hello'),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('core dns queries are recorded and counted', (tester) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(tester, coreInterface);

    for (final domain in ['alpha.test', 'beta.test']) {
      coreEventManager.sendEvent(
        CoreEvent(
          type: CoreEventType.dns,
          data: {
            'domain': domain,
            'type': 'A',
            'answers': ['1.1.1.1'],
            'delay': 3,
            'time': '2026-09-18T04:30:01Z',
          },
        ),
      );
    }
    await tester.pump();

    expect(
      container.read(dnsQueriesProvider).list.map((query) => query.domain),
      ['alpha.test', 'beta.test'],
    );
    expect(container.read(dnsQueryCountProvider), 2);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('geo events are forwarded to the geo resource action', (
    tester,
  ) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(tester, coreInterface);
    final key = GeoResource.MMDB.updatingKey;
    final subscription = container.listen<bool>(
      isUpdatingProvider(key),
      (_, _) {},
    );
    addTearDown(subscription.close);

    coreEventManager.sendEvent(_geoUpdate(updating: true));
    await tester.pump();

    expect(container.read(isUpdatingProvider(key)), isTrue);

    coreEventManager.sendEvent(_geoUpdate(error: 'background failure'));
    await tester.pump();

    expect(container.read(isUpdatingProvider(key)), isFalse);
    expect(find.text('background failure'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('route events reach the route tracker', (tester) async {
    final coreInterface = _coreInterface();
    final container = await _pumpCoreManager(tester, coreInterface);

    coreEventManager.sendEvent(
      const CoreEvent(
        type: CoreEventType.routeChanged,
        data: {'core-epoch': 7, 'route-version': 42},
      ),
    );
    await tester.pump();

    final route = container.read(routeTrackerProvider);
    expect(route.coreEpoch, 7);
    expect(route.routeVersion, 42);
    expect(route.synced, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('non-geo Core errors retain global notifications', (
    tester,
  ) async {
    final coreInterface = _coreInterface();
    await _pumpCoreManager(tester, coreInterface);

    coreEventManager.sendEvent(
      const CoreEvent(
        type: CoreEventType.log,
        data: {'LogLevel': 'error', 'Payload': 'core failure'},
      ),
    );
    await tester.pump();

    expect(find.text('core failure'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('profile switch failure', () {
    late Profile previous;
    late Profile next;
    List<Override> profileOverrides() => [
      initProvider.overrideWithBuild((_, _) => true),
      profilesProvider.overrideWith(() => TestProfiles([previous, next])),
      currentProfileIdProvider.overrideWithBuild((_, _) => previous.id),
      setupStateProvider.overrideWith((_, _) => _nullProfileSetupState),
    ];

    setUp(() {
      previous = Profile.normal(label: 'previous');
      next = Profile.normal(label: 'next');
    });

    testWidgets('keeps the selected profile when Core rejects it', (
      tester,
    ) async {
      final coreInterface = _coreInterface();
      var setupCalls = 0;
      when(() => coreInterface.setupConfig(any())).thenAnswer((_) async {
        setupCalls++;
        return 'rejected';
      });
      final container = await _pumpCoreManager(
        tester,
        coreInterface,
        patchConfig: _tunOffRule,
        overrides: profileOverrides(),
      );
      globalState.container = container;

      container.read(currentProfileIdProvider.notifier).value = next.id;
      await _waitForSetupToSettle(tester, () => setupCalls >= 1);

      expect(container.read(currentProfileIdProvider), next.id);
      expect(setupCalls, 1);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('rapid A -> B -> C settles on C even when both are rejected', (
      tester,
    ) async {
      final coreInterface = _coreInterface();
      var setupCalls = 0;
      when(() => coreInterface.setupConfig(any())).thenAnswer((_) async {
        setupCalls++;
        return 'rejected';
      });
      final a = Profile.normal(label: 'a');
      final b = Profile.normal(label: 'b');
      final c = Profile.normal(label: 'c');
      final container = await _pumpCoreManager(
        tester,
        coreInterface,
        patchConfig: _tunOffRule,
        overrides: [
          initProvider.overrideWithBuild((_, _) => true),
          profilesProvider.overrideWith(() => TestProfiles([a, b, c])),
          currentProfileIdProvider.overrideWithBuild((_, _) => a.id),
          setupStateProvider.overrideWith((_, _) => _nullProfileSetupState),
        ],
      );
      globalState.container = container;

      container.read(currentProfileIdProvider.notifier).value = b.id;
      container.read(currentProfileIdProvider.notifier).value = c.id;
      await _waitForSetupToSettle(tester, () => setupCalls >= 2);

      expect(container.read(currentProfileIdProvider), c.id);
      expect(setupCalls, 2);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'a missing profile id recovers to a fallback without looping when '
      'the fallback is also rejected',
      (tester) async {
        final coreInterface = _coreInterface();
        var setupCalls = 0;
        when(() => coreInterface.setupConfig(any())).thenAnswer((_) async {
          setupCalls++;
          return 'rejected';
        });
        const missingId = -1;
        final container = await _pumpCoreManager(
          tester,
          coreInterface,
          overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            profilesProvider.overrideWith(() => TestProfiles([previous])),
            currentProfileIdProvider.overrideWithBuild((_, _) => null),
            setupStateProvider.overrideWith((_, _) => _nullProfileSetupState),
          ],
        );
        globalState.container = container;

        container.read(currentProfileIdProvider.notifier).value = missingId;
        await _waitForSetupToSettle(
          tester,
          () => container.read(currentProfileIdProvider) == previous.id,
        );

        expect(setupCalls, lessThanOrEqualTo(3));
        expect(container.read(currentProfileIdProvider), previous.id);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
