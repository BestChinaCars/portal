import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/portal_feed.dart' show FeedStrikes;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/portal_runtime.dart'
    show PortalRuntimeStatus, portalRuntime;
import 'package:fl_clash/plugins/xray.dart' show PortalCoreResult;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/loading.dart';
import 'package:fl_clash/ui/segmented_control.dart';
import 'package:fl_clash/views/dashboard/hero.dart' show HeroDashboard;
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:fl_clash/views/dashboard/portal_stage.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

const Profile _profile = Profile(
  id: 1,
  type: ProfileType.url,
  url: 'https://example.invalid/mode-switch-race',
  label: 'Switch race',
  autoUpdateDuration: Duration.zero,
);

class _DelayedApplySetupAction extends SetupAction {
  final List<bool> setRunningCalls = [];
  final Completer<void> applyEntered = Completer<void>();
  Completer<bool>? stopGate;
  Completer<bool>? applyGate;
  Object? _intent;

  @override
  Object? get runIntent => _intent;

  @override
  Future<PortalCoreResult> pickMode(Mode mode, {bool ask = true}) async {
    ref
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: mode));
    return const PortalCoreResult.ok();
  }

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    if (!applyEntered.isCompleted) {
      applyEntered.complete();
    }
    final gate = applyGate;
    if (gate != null) {
      return gate.future;
    }
    return true;
  }

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    setRunningCalls.add(running);
    if (!running && stopGate != null && !await stopGate!.future) return false;
    _intent = Object();
    ref.read(runTimeProvider.notifier).value = running ? 1000 : null;
    return true;
  }
}

ProviderContainer _makeContainer(_DelayedApplySetupAction setup) {
  final container = ProviderContainer(
    overrides: [
      profilesProvider.overrideWith(() => TestProfiles(const [_profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => 1),
      setupActionProvider.overrideWith(() => setup),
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
  container
      .read(patchClashConfigProvider.notifier)
      .update((state) => state.copyWith(mode: Mode.global));
  container
      .read(portalProfileSlotsProvider.notifier)
      .restore((
        networkProfileId: 1,
        simpleProfileId: 1,
        simpleProfileFormat: SimplePortalFormat.xray,
        simpleProfileVariantId: null,
      ));
  container
      .read(appSettingProvider.notifier)
      .update(
        (state) => state.copyWith(
          portalPingRulesEnabled: false,
          portalPingXrayEnabled: false,
          portalSimpleIntroSeen: true,
        ),
      );
  container.read(runTimeProvider.notifier).value = 5000;
  return container;
}

Future<void> _pumpSwitch(
  WidgetTester tester,
  ProviderContainer container, {
  bool hero = false,
}) async {
  tester.view.physicalSize = const Size(500, 900);
  tester.view.devicePixelRatio = 1;
  if (hero) tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: const Locale('en'),
        child: hero
            ? const PortalVisualFocusScope(
                child: Scaffold(body: HeroDashboard(space: true)),
              )
            : const Scaffold(body: Center(child: PortalModeSwitch())),
      ),
    ),
  );
  if (hero) tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
}

void main() {
  testWidgets('dashboard stage and gateway close in the old scene before reigniting', (
    tester,
  ) async {
    final setup = _DelayedApplySetupAction();
    final container = _makeContainer(setup);
    container.read(appSettingProvider.notifier).update(
      (state) => state.copyWith(tutorialSeen: true),
    );
    await _pumpSwitch(tester, container, hero: true);

    PortalStage stage() => tester.widget<PortalStage>(find.byType(PortalStage));
    PortalGatewayCore gateway() =>
        tester.widget<PortalGatewayCore>(find.byType(PortalGatewayCore));
    expect(stage().flight, false);
    expect(stage().powered, true);
    final gateContext = tester.element(find.byType(PortalGatewayCore));
    expect(PortalVisualFocusScope.dataVisibleOf(gateContext), true);
    await tester.tap(find.text('Portal\nnetwork'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(setup.setRunningCalls, [false]);
    expect(container.read(isStartProvider), false);
    expect(gateway().isStart, false);
    expect(stage().flight, false);
    expect(stage().powered, false);
    expect(gateway().closedAtMs, isNotNull);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(stage().flight, false);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(stage().flight, true);
    expect(stage().powered, true);
    expect(gateway().isStart, true);
    expect(gateway().openedAtMs, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a busy stop keeps the old mode and shows progress on the target segment',
    (tester) async {
      final setup = _DelayedApplySetupAction()..stopGate = Completer<bool>();
      final container = _makeContainer(setup);
      portalRuntime.status.value = const PortalRuntimeStatus(
        generation: 1,
        phase: 'Stopping',
      );
      addTearDown(() => portalRuntime.status.value = const PortalRuntimeStatus.unknown());
      await _pumpSwitch(tester, container);

      await tester.tap(find.text('Portal\nnetwork'));
      await tester.pump();
      expect(setup.setRunningCalls, [false]);
      expect(container.read(patchClashConfigProvider).mode, Mode.global);
      expect(find.byType(CommonCircleLoading), findsOneWidget);
      final selector = find.byType(SegmentedControl<bool>);
      expect(tester.widget<SegmentedControl<bool>>(selector).value, false);
      expect(
        tester.getCenter(find.byType(CommonCircleLoading)).dx,
        greaterThan(tester.getCenter(selector).dx),
      );

      setup.stopGate!.complete(true);
      await tester.pumpAndSettle();
      expect(container.read(patchClashConfigProvider).mode, Mode.rule);
      expect(find.byType(CommonCircleLoading), findsNothing);
    },
  );

  testWidgets('a busy Network -> Simple switch keeps Network visible until off', (
    tester,
  ) async {
    final setup = _DelayedApplySetupAction()..stopGate = Completer<bool>();
    final container = _makeContainer(setup);
    container.read(patchClashConfigProvider.notifier).update(
      (state) => state.copyWith(mode: Mode.rule),
    );
    await _pumpSwitch(tester, container);

    await tester.tap(find.text('Simple\nmode'));
    await tester.pump();
    expect(container.read(patchClashConfigProvider).mode, Mode.rule);
    final selector = find.byType(SegmentedControl<bool>);
    expect(tester.widget<SegmentedControl<bool>>(selector).value, true);
    expect(find.byType(CommonCircleLoading), findsOneWidget);
    expect(
      tester.getCenter(find.byType(CommonCircleLoading)).dx,
      lessThan(tester.getCenter(selector).dx),
    );
    setup.stopGate!.complete(true);
    await tester.pumpAndSettle();
    expect(container.read(patchClashConfigProvider).mode, Mode.global);
    expect(setup.setRunningCalls, [false, true]);
    expect(find.byType(CommonCircleLoading), findsNothing);
  });

  testWidgets('a refused stop clears the target spinner and retains the old mode', (
    tester,
  ) async {
    final setup = _DelayedApplySetupAction()..stopGate = Completer<bool>();
    final container = _makeContainer(setup);
    await _pumpSwitch(tester, container);
    await tester.tap(find.text('Portal\nnetwork'));
    await tester.pump();
    expect(find.byType(CommonCircleLoading), findsOneWidget);
    setup.stopGate!.complete(false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(container.read(patchClashConfigProvider).mode, Mode.global);
    expect(portalModeSwitchTarget.value, isNull);
    expect(find.byType(CommonCircleLoading), findsNothing);
  });

  testWidgets(
    'desktop Simple -> Network switch does not cancel a Start issued while applyProfile is in flight',
    (tester) async {
      final setup = _DelayedApplySetupAction()..applyGate = Completer<bool>();
      final container = _makeContainer(setup);
      await _pumpSwitch(tester, container);

      final networkLabel = find.text('Portal\nnetwork');
      expect(networkLabel, findsOneWidget);
      await tester.tap(networkLabel);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1301));
      await setup.applyEntered.future.timeout(const Duration(seconds: 5));

      expect(setup.setRunningCalls, [false]);
      expect(container.read(patchClashConfigProvider).mode, Mode.rule);
      expect(container.read(runTimeProvider), isNull);

      // User immediately clicks Start while applyProfile is still running.
      await setup.setRunning(true);
      expect(container.read(runTimeProvider), isNotNull);

      // Finish applyProfile; the completed switch must NOT cancel the new Start.
      setup.applyGate!.complete(true);
      await tester.pumpAndSettle();

      expect(
        setup.setRunningCalls,
        [false, true],
        reason:
            'desktop already stopped the pre-switch run before applyProfile; a trailing setRunning(false) cancels a new Start',
      );
      expect(container.read(runTimeProvider), isNotNull);
    },
    skip: !(Platform.isWindows || Platform.isLinux || Platform.isMacOS),
  );

  testWidgets(
    'desktop Simple -> Network powers off before mode change and powers on again',
    (tester) async {
      final setup = _DelayedApplySetupAction();
      final container = _makeContainer(setup);
      await _pumpSwitch(tester, container);

      final networkLabel = find.text('Portal\nnetwork');
      expect(networkLabel, findsOneWidget);
      await tester.tap(networkLabel);
      await tester.pump();
      expect(setup.setRunningCalls, [false]);
      expect(container.read(patchClashConfigProvider).mode, Mode.global);
      expect(container.read(runTimeProvider), isNull);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(container.read(patchClashConfigProvider).mode, Mode.global);
      await tester.pumpAndSettle();

      expect(setup.setRunningCalls, [false, true]);
      expect(container.read(patchClashConfigProvider).mode, Mode.rule);
      expect(container.read(runTimeProvider), isNotNull);
    },
    skip: !(Platform.isWindows || Platform.isLinux || Platform.isMacOS),
  );
}
