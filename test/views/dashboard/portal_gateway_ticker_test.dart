import 'dart:async';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/ui/inherited.dart' show PageActivityScope;
import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:fl_clash/views/dashboard/portal_stage.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart' as m show Icon, Icons;
import 'package:flutter/material.dart'
    show MaterialPageRoute, MediaQuery, MediaQueryData, TickerMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import '../../helpers/glyph_finders.dart';

/// The gateway runs its endless clock only while the shared visual gate is
/// open: foreground/resumed app, a window visual provider reporting a
/// visible AND focused native window, the dashboard active and uncovered,
/// tickers enabled, reduced motion off. An idle dark portal never ticks.
/// `transientCallbackCount` is the probe: a widget may paint nothing while
/// still registering frame callbacks, so a stopped picture must drop them
/// to zero.
class _SeededVisualNotifier extends PortalWindowVisualNotifier {
  _SeededVisualNotifier(this.initial);

  final PortalWindowVisual initial;

  @override
  PortalWindowVisual build() => initial;
}

ProviderContainer _newContainer({PortalWindowVisual? initial}) {
  final container = ProviderContainer(
    overrides: [
      if (initial != null)
        portalWindowVisualProvider.overrideWith(
          () => _SeededVisualNotifier(initial),
        ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

PortalWindowVisualNotifier _visualOf(ProviderContainer container) =>
    container.read(portalWindowVisualProvider.notifier);

void _blur(ProviderContainer container) => _visualOf(container).setFocused(false);
void _focus(ProviderContainer container) => _visualOf(container).setFocused(true);
void _hide(ProviderContainer container) => _visualOf(container).setVisible(false);
void _show(ProviderContainer container) => _visualOf(container).setVisible(true);

Widget _hosted(
  ProviderContainer container, {
  bool start = true,
  bool pageActive = true,
  bool tickerEnabled = true,
  bool disableAnimations = false,
  int? closedAtMs,
  int? openedAtMs,
}) {
  final Widget portal = PortalGatewayCore(
    isStart: start,
    suspended: false,
    runTime: start ? 0 : null,
    closedAtMs: closedAtMs,
    openedAtMs: openedAtMs,
  );
  Widget child = PortalVisualFocusScope(child: portal);
  if (!pageActive) child = PageActivityScope(isActive: false, child: child);
  if (!tickerEnabled) child = TickerMode(enabled: false, child: child);
  if (disableAnimations) {
    child = MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: child,
    );
  }
  return UncontrolledProviderScope(
    container: container,
    child: Directionality(textDirection: TextDirection.ltr, child: child),
  );
}

Future<void> _mount(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  await tester.pump(const Duration(milliseconds: 16));
}

/// The gate painter's `turn` is the endless clock in seconds: reading it
/// proves the sky's phase directly instead of guessing from pixels.
double _gatewayTurn(WidgetTester tester) {
  final paints = tester.widgetList<CustomPaint>(
    find.descendant(
      of: find.byType(PortalGatewayCore),
      matching: find.byType(CustomPaint),
    ),
  );
  for (final paint in paints) {
    final painter = paint.painter;
    if (painter is PortalStagePainter) return painter.time;
    if (painter != null &&
        painter.runtimeType.toString() == '_GatewayPainter') {
      return (painter as dynamic).turn as double;
    }
  }
  fail('gateway painter not found');
}

void main() {
  testWidgets('off gateway shows a red power glyph, not a lit center', (
    tester,
  ) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: PortalGatewayCore(isStart: false, suspended: false, runTime: null),
    ));
    final glyph = find.byIcon(m.Icons.power_settings_new);
    expect(glyph, findsOneWidget);
    expect(tester.widget<m.Icon>(glyph).color, const Color(0xFFFF687A));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a lit portal with a closed gate holds no active ticker', (
    tester,
  ) async {
    // The binding starts each test without a lifecycle report; that is not
    // `resumed`, so a lit portal must stay still.
    expect(tester.binding.lifecycleState, isNull);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('connected portal animates while the gate is open', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // The old permissive `inactive` must stop the clock now.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('window blur stops gateway frames until focus returns', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // A visible but unfocused window must not animate.
      _blur(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      _focus(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('hidden or minimized window stops frames until restored', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _hide(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      _show(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _hide(container); // minimize
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      _show(container); // restore
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a gateway mounted into a hidden window has no frame clock', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer(
      initial: (visible: false, focused: true),
    );
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a covered dashboard page keeps the portal silent', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container, pageActive: false));
      expect(tester.binding.transientCallbackCount, 0);

      await _mount(tester, _hosted(container, pageActive: true));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a covering route keeps the portal silent until it pops', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final navigatorKey = GlobalKey<NavigatorState>();
    try {
      await _mount(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Navigator(
              key: navigatorKey,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => _hosted(container),
              ),
            ),
          ),
        ),
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);

      navigatorKey.currentState!.pop();
      // The covering route's exit animation runs while the gateway stays
      // still; only once the dashboard is uncovered may it restart — and
      // then it animates forever by design, so bounded pumps, not settle.
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('TickerMode off keeps the portal silent', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container, tickerEnabled: false));
      expect(tester.binding.transientCallbackCount, 0);

      await _mount(tester, _hosted(container, tickerEnabled: true));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('reduced motion keeps the portal still', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container, disableAnimations: true));
      expect(tester.binding.transientCallbackCount, 0);

      await _mount(tester, _hosted(container, disableAnimations: false));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a connected portal keeps animating at zero traffic', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: PortalVisualFocusScope(
            child: PortalGatewayCore(
              isStart: true,
              suspended: false,
              runTime: 0,
              connections: 0,
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 16));
      // A visible connected portal stays alive while its wire is quiet.
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('an interrupted close returns the final frame', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    // The iris runs on an injected wall clock: the close starts at `closedAt`
    // and the test advances `now` by hand, independent of pumped frames.
    var now = 1000000;
    // Peak channel along the ring band: the closing iris draws a bright
    // contracting ring there, the final off state a dark hole. The capture,
    // its pixel read and the computation all stay inside one runAsync so the
    // engine's futures complete on the real event loop.
    Future<int> ringBandMax() async {
      final center = tester.getCenter(find.byType(PortalGatewayCore));
      final element = tester.element(find.byType(PortalGatewayCore));
      return (await tester.runAsync(() async {
        final image = await captureImage(element);
        // The capture may be scaled (device pixel ratio); normalize by the
        // 800 px logical view width.
        final s = image.width / 800;
        final cx = (center.dx * s).round();
        final cy = (center.dy * s).round();
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var peak = 0;
        for (var x = cx + (62 * s).round(); x <= cx + (71 * s).round(); x++) {
          final offset = (cy * image.width + x) * 4;
          for (var channel = 0; channel < 3; channel++) {
            final value = bytes.getUint8(offset + channel);
            if (value > peak) peak = value;
          }
        }
        image.dispose();
        return peak;
      }))!;
    }

    try {
      final closedAt = now;
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: PortalVisualFocusScope(
            child: PortalGatewayCore(
              isStart: false,
              suspended: false,
              runTime: null,
              closedAtMs: closedAt,
              nowMs: () => now,
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 16));

      // Mid-collapse: the gate is open, the clock runs, the iris is visible.
      now += 200;
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // The window loses focus mid-iris: everything stops on that frame.
      _blur(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      // The collapse ends on the wall clock while the gate stays closed, and
      // the gate reopens after it ended: the final frame must be the plain
      // off state, not the stale iris ring frozen mid-transition.
      now += 5000;
      _focus(container);
      await tester.pump();
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(await ringBandMax(), lessThan(40),
          reason: 'A reopened gate must land on the finished close frame.');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('endless phase never rewinds across focus and visibility pauses', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    // Keep one stable widget structure so toggling page activity updates the
    // same PortalGatewayCore state instead of recreating it.
    Widget hosted({bool pageActive = true}) => UncontrolledProviderScope(
      container: container,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: PageActivityScope(
          isActive: pageActive,
          child: const PortalVisualFocusScope(
            child: PortalGatewayCore(
              isStart: true,
              suspended: false,
              runTime: 0,
            ),
          ),
        ),
      ),
    );
    try {
      await _mount(tester, hosted());
      await tester.pump(const Duration(milliseconds: 1000));
      var phase = _gatewayTurn(tester);
      expect(phase, greaterThan(0.5));

      // Close the gate, prove the sky froze on its last phase (no rewind, no
      // advance while hidden), then reopen it: it must resume forward from
      // that phase instead of teleporting back to the beginning.
      Future<void> pauseAndResume(
        Future<void> Function() pause,
        Future<void> Function() resume, {
        bool paintedWhilePaused = true,
      }) async {
        await pause();
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
        if (paintedWhilePaused) {
          expect(
            _gatewayTurn(tester),
            phase,
            reason: 'Closing the gate must not rewind the sky phase.',
          );
          await tester.pump(const Duration(seconds: 3));
          expect(
            _gatewayTurn(tester),
            phase,
            reason: 'Time spent hidden must not advance the sky.',
          );
        } else {
          // Minimized: no visual is painted at all while hidden.
          expect(
            find.descendant(
              of: find.byType(PortalGatewayCore),
              matching: find.byType(CustomPaint),
            ),
            findsNothing,
          );
          await tester.pump(const Duration(seconds: 3));
          expect(
            find.descendant(
              of: find.byType(PortalGatewayCore),
              matching: find.byType(CustomPaint),
            ),
            findsNothing,
          );
        }
        expect(tester.binding.transientCallbackCount, 0);

        await resume();
        await tester.pump();
        expect(tester.binding.transientCallbackCount, greaterThan(0));
        final resumed = _gatewayTurn(tester);
        expect(
          resumed,
          greaterThanOrEqualTo(phase),
          reason: 'Reopening the gate must not rewind the sky phase.',
        );
        await tester.pump(const Duration(milliseconds: 500));
        final advanced = _gatewayTurn(tester);
        expect(
          advanced,
          greaterThan(resumed),
          reason: 'The reopened portal must keep moving forward.',
        );
        phase = advanced;
      }

      await pauseAndResume(
        () async => _blur(container),
        () async => _focus(container),
      );
      await pauseAndResume(
        () async => _hide(container),
        () async => _show(container),
        paintedWhilePaused: false,
      );
      await pauseAndResume(
        () async => tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.paused),
        () async => tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      await pauseAndResume(
        () => _mount(tester, hosted(pageActive: false)),
        () => _mount(tester, hosted(pageActive: true)),
      );
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('disposal releases every clock', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('losing focus blurs the lit portal instead of freezing it sharply', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      expect(find.byType(ImageFiltered), findsNothing);

      // Window blur: the gate closes, the clock stops, and the portal turns
      // into one static out-of-focus picture instead of a frozen frame.
      _blur(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(find.byType(ImageFiltered), findsOneWidget);

      // The blur is one static layer: time spent unfocused must neither
      // drop it nor wake any clock.
      await tester.pump(const Duration(seconds: 5));
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);

      // Refocus: unblur and resume the endless clock.
      _focus(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      expect(find.byType(ImageFiltered), findsNothing);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a minimized window paints nothing and never shows a hidden blur', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      final before = _gatewayTurn(tester);
      expect(find.byType(ImageFiltered), findsNothing);

      _hide(container); // minimize
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(find.byType(ImageFiltered), findsNothing,
          reason: 'A hidden/minimized window must not render a hidden blur.');
      expect(
        find.descendant(
          of: find.byType(PortalGatewayCore),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
        reason: 'A minimized portal paints no visuals at all.',
      );
      await tester.pump(const Duration(seconds: 5));
      expect(find.byType(ImageFiltered), findsNothing);
      expect(
        find.descendant(
          of: find.byType(PortalGatewayCore),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
      expect(tester.binding.transientCallbackCount, 0);

      _show(container); // restore
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      expect(find.byType(ImageFiltered), findsNothing);
      expect(
        find.descendant(
          of: find.byType(PortalGatewayCore),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      expect(_gatewayTurn(tester), greaterThanOrEqualTo(before));
      await tester.pump(const Duration(milliseconds: 500));
      expect(_gatewayTurn(tester), greaterThan(before));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a hidden app holds without blur and resumes on return', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(find.byType(ImageFiltered), findsNothing);
      final before = _gatewayTurn(tester);

      // App hidden/paused on Android: freeze the working screen. No blur is
      // swapped in, because that would rebuild a visual layer while inactive.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      expect(_gatewayTurn(tester), before);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      expect(_gatewayTurn(tester), before);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 500));
      expect(_gatewayTurn(tester), greaterThan(before));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a minimized window restored while the app is still hidden paints the static disc', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _hide(container);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(PortalGatewayCore),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );

      // Window returns before the app resumes: hidden -> held must restore
      // the still disc instead of leaving the empty hidden box.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      _show(container);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(PortalGatewayCore),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a visible unfocused window keeps one static blurred layer', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      final before = _gatewayTurn(tester);

      _blur(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(_gatewayTurn(tester), before);

      // Unfocused time must neither drop the blur nor wake the clock.
      await tester.pump(const Duration(seconds: 5));
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
      expect(_gatewayTurn(tester), before);

      _focus(container);
      await tester.pump();
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 500));
      expect(_gatewayTurn(tester), greaterThan(before));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a covering overlay blurs the portal until its lease is released', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    PortalOverlayPauseToken? token;
    try {
      await _mount(tester, _hosted(container));
      expect(find.byType(ImageFiltered), findsNothing);

      // The tour, simple intro and exclusion editor each hold a pause lease:
      // while any lease lives, the portal is blurred and silent.
      token = PortalOverlayPause.instance.acquire();
      await tester.pump();
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);

      token.release();
      await tester.pump();
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      token?.release();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a covering route blurs the portal until it pops', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final navigatorKey = GlobalKey<NavigatorState>();
    try {
      await _mount(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Navigator(
              key: navigatorKey,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => _hosted(container),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ImageFiltered, skipOffstage: false), findsNothing);

      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      // The covered route is offstage behind the opaque route above it, so
      // the finder must not skip offstage widgets.
      expect(find.byType(ImageFiltered, skipOffstage: false), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);

      navigatorKey.currentState!.pop();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ImageFiltered, skipOffstage: false), findsNothing);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('the static off-state hole is never blurred', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _mount(tester, _hosted(container, start: false));
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);

      // Losing focus changes nothing: the idle hole is already a still
      // picture, so there is no frozen frame to soften.
      _blur(container);
      await tester.pump();
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('an unfocused portal creates and fires no periodic timers', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final created = <Duration>[];
    final fired = <String>[];
    try {
      await runZoned(
        () async {
          await _mount(tester, _hosted(container));
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          expect(created, isEmpty,
              reason: 'the gateway itself must own no periodic timer');

          _blur(container);
          await tester.pump();
          expect(tester.binding.transientCallbackCount, 0);
          await tester.pump(const Duration(seconds: 30));
          await tester.pump(const Duration(seconds: 30));
          expect(fired, isEmpty,
              reason: 'no periodic callback may wake a blurred portal');
          expect(created, isEmpty,
              reason: 'offscreen time must not spawn a periodic timer');
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (zone, parent, zoneSpecification, period, callback) {
            created.add(period);
            return parent.createPeriodicTimer(zone, period, (timer) {
              fired.add('periodic');
              callback(timer);
            });
          },
        ),
      );
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a suspended Space gateway blurs, stops ticking and resumes', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    Widget gateway(bool suspended) => UncontrolledProviderScope(
      container: container,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: PortalVisualFocusScope(
          child: Center(
            child: PortalGatewayCore(
              isStart: true,
              suspended: suspended,
              runTime: 0,
              size: 220,
              spaceHeight: 248,
              center: const Text('route'),
            ),
          ),
        ),
      ),
    );
    await _mount(tester, gateway(false));
    await _mount(tester, gateway(true));
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.wifiOff), findsOneWidget);
    expect(
      find.descendant(of: find.byType(ImageFiltered), matching: find.byGlyph(AppGlyphs.wifiOff)),
      findsNothing,
    );
    expect(find.text('route'), findsNothing);
    final paused = _gatewayTurn(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(_gatewayTurn(tester), paused);
    expect(tester.binding.transientCallbackCount, 0);
    await _mount(tester, gateway(false));
    await tester.pump(const Duration(milliseconds: 250));
    expect(_gatewayTurn(tester), greaterThan(paused));
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byGlyph(AppGlyphs.wifiOff), findsNothing);
    expect(find.text('route'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a suspended portal shows the Wi-Fi off glyph instead of the route mark',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = _newContainer();
      try {
        await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: PortalVisualFocusScope(
              child: PortalGatewayCore(
                isStart: true,
                suspended: true,
                runTime: 0,
                center: SizedBox.square(dimension: 24),
                connections: 0,
              ),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.byGlyph(AppGlyphs.wifiOff), findsOneWidget);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}
