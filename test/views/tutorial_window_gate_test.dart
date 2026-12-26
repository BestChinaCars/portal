// The tour and its Quick-Settings guide may animate only while the app is in
// the foreground AND the desktop window is visible and focused. A minimized,
// hidden or blurred desktop window must leave zero 16 ms follow callbacks and
// zero live tickers; restoring the window resumes both and keeps the tour
// usable. Android backgrounding (inactive/hidden) obeys the same rule through
// the lifecycle.
//
//   flutter test --no-pub test/views/tutorial_window_gate_test.dart

import 'dart:async';

import 'package:fl_clash/common/system.dart' show system;
import 'package:fl_clash/core/portal_feed.dart' show FeedStrikes;
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart'
    show portalAvailabilityProvider;
import 'package:fl_clash/views/tutorial/portal_tutorial.dart';
import 'package:fl_clash/views/tutorial/quick_settings_guide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

/// Counts created and fired 16 ms periodic timers in this zone: the tour's
/// follow clock. A hidden window must neither fire the clock nor spawn one.
class _FollowProbe {
  int created = 0;
  int fired = 0;

  Future<T> run<T>(Future<T> Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createPeriodicTimer: (self, parent, zone, duration, callback) {
        final isFollow = duration == const Duration(milliseconds: 16);
        if (isFollow) {
          created++;
        }
        return parent.createPeriodicTimer(zone, duration, (timer) {
          if (isFollow) {
            fired++;
          }
          callback(timer);
        });
      },
    ),
  );
}

ProviderContainer _container() {
  final container = ProviderContainer(
    overrides: [
      portalAvailabilityProvider.overrideWith(
        (ref) => (
          engine: (available: true, strikes: const FeedStrikes(), reason: ''),
          xray: (available: true, strikes: const FeedStrikes(), reason: ''),
        ),
      ),
    ],
  );
  globalState.container = container;
  // The real app keeps settings alive after the overlay is removed.
  container.listen(appSettingProvider, (_, _) {});
  return container;
}

PortalWindowVisualNotifier _visualOf(ProviderContainer container) =>
    container.read(portalWindowVisualProvider.notifier);

Future<void> _pumpAndroidFinalGuide(
  WidgetTester tester,
  ProviderContainer container, {
  required VoidCallback onDone,
}) async {
  system.setAndroidForTesting(true);
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1;
  final steps = tutorialStepsFor(isAndroid: true, engineAvailable: true);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: const Locale('en'),
        homeBuilder: (child) => MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 740),
            padding: EdgeInsets.only(top: 24, bottom: 24),
          ),
          child: child,
        ),
        child: Stack(
          children: [
            const Scaffold(body: SizedBox.expand()),
            PortalTutorial(fromStep: steps.length - 1, onDone: onDone),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _pumpTourStepZero(
  WidgetTester tester,
  ProviderContainer container, {
  required VoidCallback onDone,
}) async {
  system.setAndroidForTesting(false);
  tester.view.physicalSize = const Size(430, 900);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: const Locale('en'),
        child: Stack(
          children: [
            const Scaffold(body: SizedBox.expand()),
            PortalTutorial(fromStep: 0, onDone: onDone),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
}

QuickSettingsGuidePainter _guidePainter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(QuickSettingsGuide.illustrationKey),
  );
  return paint.painter! as QuickSettingsGuidePainter;
}

Future<void> _pumpStandaloneGuide(
  WidgetTester tester,
  ProviderContainer container,
) async {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: const Locale('en'),
        homeBuilder: (home) => MediaQuery(
          data: const MediaQueryData(size: Size(900, 1400)),
          child: Material(
            color: Colors.transparent,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: 320, child: home),
            ),
          ),
        ),
        child: const QuickSettingsGuide(),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'desktop minimize stops tour follow timer and guide ticker until restore',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final probe = _FollowProbe();
      final container = _container();
      var done = 0;
      try {
        await probe.run(() async {
          await _pumpAndroidFinalGuide(
            tester,
            container,
            onDone: () => done++,
          );
          await tester.pump(const Duration(milliseconds: 200));
          expect(find.byType(QuickSettingsGuide), findsOneWidget);
          expect(find.byKey(QuickSettingsGuide.animatedKey), findsOneWidget);
          expect(
            probe.fired,
            greaterThan(0),
            reason: 'the 16 ms follow timer runs while visible',
          );
          expect(
            tester.binding.transientCallbackCount,
            greaterThan(0),
            reason: 'the guide ticker runs while visible',
          );

          // WindowManager publishes minimized/hidden as visible=false.
          _visualOf(container).setVisible(false);
          await tester.pump();
          final stoppedTicks = probe.fired;
          final createdWhileHidden = probe.created;
          expect(
            tester.binding.transientCallbackCount,
            0,
            reason: 'guide animation ticker stops on minimize',
          );
          await tester.pump(const Duration(seconds: 1));
          expect(
            probe.fired,
            stoppedTicks,
            reason: 'zero 16 ms follow callbacks while minimized',
          );
          expect(
            probe.created,
            createdWhileHidden,
            reason: 'minimized tour spawns no new periodic follow timer',
          );
          expect(tester.binding.transientCallbackCount, 0);

          _visualOf(container).setVisible(true);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(
            probe.fired,
            greaterThan(stoppedTicks),
            reason: 'follow timer resumes on restore',
          );
          expect(
            tester.binding.transientCallbackCount,
            greaterThan(0),
            reason: 'guide ticker resumes on restore',
          );
          expect(find.byType(QuickSettingsGuide), findsOneWidget);
          final ok = find.widgetWithText(FilledButton, 'OK');
          expect(ok.hitTestable(), findsOneWidget);
          await tester.tap(ok);
          await tester.pump();
          expect(done, 1);
        });
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        system.setAndroidForTesting(null);
        tester.view.reset();
        container.dispose();
      }
    },
  );

  testWidgets(
    'desktop blur stops the tour follow timer; focus restores a usable tour',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final probe = _FollowProbe();
      final container = _container();
      var done = 0;
      try {
        await probe.run(() async {
          await _pumpTourStepZero(tester, container, onDone: () => done++);
          await tester.pump(const Duration(milliseconds: 200));
          expect(find.byKey(tutorialCardKey), findsOneWidget);
          expect(
            probe.fired,
            greaterThan(0),
            reason: 'the 16 ms follow timer runs while focused',
          );

          _visualOf(container).setFocused(false);
          await tester.pump();
          final stoppedTicks = probe.fired;
          final createdWhileBlurred = probe.created;
          expect(tester.binding.transientCallbackCount, 0);
          await tester.pump(const Duration(seconds: 1));
          expect(
            probe.fired,
            stoppedTicks,
            reason: 'zero 16 ms follow callbacks while blurred',
          );
          expect(
            probe.created,
            createdWhileBlurred,
            reason: 'blurred tour spawns no new periodic follow timer',
          );

          _visualOf(container).setFocused(true);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
          expect(
            probe.fired,
            greaterThan(stoppedTicks),
            reason: 'follow timer resumes on focus',
          );
          expect(find.byKey(tutorialCardKey), findsOneWidget);
          final close = find.byKey(tutorialCloseKey);
          expect(close.hitTestable(), findsOneWidget);
          await tester.tap(close);
          await tester.pump();
          expect(done, 1);
        });
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        system.setAndroidForTesting(null);
        tester.view.reset();
        container.dispose();
      }
    },
  );

  testWidgets(
    'Android inactive and hidden stop follow callbacks and guide ticker; resume restores',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final probe = _FollowProbe();
      final container = _container();
      var done = 0;
      try {
        await probe.run(() async {
          await _pumpAndroidFinalGuide(
            tester,
            container,
            onDone: () => done++,
          );
          await tester.pump(const Duration(milliseconds: 200));
          expect(probe.fired, greaterThan(0));
          expect(tester.binding.transientCallbackCount, greaterThan(0));

          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
            await tester.pump();
            final stoppedTicks = probe.fired;
            final createdWhileBackground = probe.created;
            expect(
              tester.binding.transientCallbackCount,
              0,
              reason: 'guide ticker stops on $state',
            );
            await tester.pump(const Duration(seconds: 1));
            expect(
              probe.fired,
              stoppedTicks,
              reason: 'zero 16 ms follow callbacks on $state',
            );
            expect(
              probe.created,
              createdWhileBackground,
              reason: 'no periodic follow timer is spawned on $state',
            );
            expect(tester.binding.transientCallbackCount, 0);

            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 200));
            expect(
              probe.fired,
              greaterThan(stoppedTicks),
              reason: 'follow timer resumes after $state',
            );
            expect(
              tester.binding.transientCallbackCount,
              greaterThan(0),
              reason: 'guide ticker resumes after $state',
            );
          }

          final ok = find.widgetWithText(FilledButton, 'OK');
          expect(ok.hitTestable(), findsOneWidget);
          await tester.tap(ok);
          await tester.pump();
          expect(done, 1);
        });
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        system.setAndroidForTesting(null);
        tester.view.reset();
        container.dispose();
      }
    },
  );

  testWidgets('QuickSettingsGuide stops on window blur and minimize, resumes on restore', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _container();
    try {
      await _pumpStandaloneGuide(tester, container);
      await tester.pump(const Duration(milliseconds: 300));
      final running = _guidePainter(tester).progress;
      expect(running, greaterThan(0));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      for (final (pause, resume, label) in [
        (
          () => _visualOf(container).setFocused(false),
          () => _visualOf(container).setFocused(true),
          'blur',
        ),
        (
          () => _visualOf(container).setVisible(false),
          () => _visualOf(container).setVisible(true),
          'minimize',
        ),
      ]) {
        pause();
        await tester.pump();
        final frozen = _guidePainter(tester).progress;
        expect(
          tester.binding.transientCallbackCount,
          0,
          reason: 'no live ticker on $label',
        );
        await tester.pump(const Duration(seconds: 1));
        expect(
          _guidePainter(tester).progress,
          frozen,
          reason: 'progress frozen on $label',
        );
        expect(tester.binding.transientCallbackCount, 0);

        resume();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(
          _guidePainter(tester).progress,
          greaterThan(frozen),
          reason: 'progress resumes after $label',
        );
        expect(tester.binding.transientCallbackCount, greaterThan(0));
      }
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.reset();
      container.dispose();
    }
  });
}
