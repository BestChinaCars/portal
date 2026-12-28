import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/inherited.dart' show PageActivityScope;
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/views/dashboard/widgets/auto_fastest_button.dart';
import 'package:flutter/foundation.dart' show ValueListenable, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart' show MaterialApp, MaterialPageRoute, Scaffold;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window/window.dart' show desktopWindow;

/// The shared visual gate: the dashboard may animate only while the app is
/// foreground (Android requires `resumed`; desktop allows visible `inactive`),
/// the native window is visible, the dashboard is active and uncovered,
/// tickers are enabled and reduced motion is off.
///
/// The scope consumes [portalWindowVisualProvider] — WindowManager owns the
/// native plugin — so these tests drive window state through the provider
/// notifier instead of the window method channel.
///
/// The test binding disables frames for `hidden`/`paused`/`detached`, so the
/// probe text cannot rebuild in those states: the notifier value — which the
/// scope updates synchronously — is asserted there instead.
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

class _Probe {
  _Probe(this.container);

  final ProviderContainer container;
  ValueListenable<bool>? listenable;
  ValueListenable<bool>? dataListenable;
  bool tickerEnabled = false;
  bool dataVisible = false;
  PortalVisualState visualState = PortalVisualState.held;

  Widget build({
    bool pageActive = true,
    bool tickerEnabled = true,
    bool disableAnimations = false,
    bool withScope = true,
  }) {
    final child = Builder(
      builder: (context) {
        listenable = PortalVisualFocusScope.activeListenableOf(context);
        dataListenable = PortalVisualFocusScope.dataListenableOf(context);
        this.tickerEnabled = TickerMode.valuesOf(context).enabled;
        dataVisible = PortalVisualFocusScope.dataVisibleOf(context);
        visualState = PortalVisualFocusScope.visualStateOf(context);
        return Text(
          PortalVisualFocusScope.isActiveOf(context) ? 'active' : 'inactive',
        );
      },
    );
    final scoped = withScope ? PortalVisualFocusScope(child: child) : child;
    Widget rooted = Directionality(textDirection: TextDirection.ltr, child: scoped);
    if (!pageActive) rooted = PageActivityScope(isActive: false, child: rooted);
    if (!tickerEnabled) rooted = TickerMode(enabled: false, child: rooted);
    if (disableAnimations) {
      rooted = MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: rooted,
      );
    }
    return UncontrolledProviderScope(container: container, child: rooted);
  }
}

class _PauseAtDispose extends StatefulWidget {
  const _PauseAtDispose(this.onDispose);

  final void Function(bool paused) onDispose;

  @override
  State<_PauseAtDispose> createState() => _PauseAtDisposeState();
}

class _PauseAtDisposeState extends State<_PauseAtDispose> {
  @override
  void dispose() {
    widget.onDispose(PortalOverlayPause.instance.listenable.value);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// A repeating animation, like the classic edit sway: it must follow the
/// scope's TickerMode without knowing anything about the gate.
class _Repeater extends StatefulWidget {
  const _Repeater();

  @override
  State<_Repeater> createState() => _RepeaterState();
}

class _RepeaterState extends State<_Repeater>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) => const SizedBox(width: 8, height: 8),
  );
}

/// A provider watcher like the bus/circuit traffic rows: under a closed gate
/// Riverpod pauses its subscription, so traffic updates neither rebuild nor
/// repaint it; reopening reads the latest value existing at that moment.
class _TrafficProbe extends ConsumerWidget {
  const _TrafficProbe();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final started = ref.watch(isStartProvider);
    return Text('traffic=${started ? 'on' : 'off'}');
  }
}

/// Mirrors the circuit/bus ticker ownership: a SingleTickerProviderStateMixin
/// ticker started/stopped from the scope's active listenable, phase=elapsed.
class _TickerPhaseProbe extends StatefulWidget {
  const _TickerPhaseProbe();

  @override
  State<_TickerPhaseProbe> createState() => _TickerPhaseProbeState();
}

class _TickerPhaseProbeState extends State<_TickerPhaseProbe>
    with SingleTickerProviderStateMixin {
  final phase = ValueNotifier<double>(0);
  Ticker? _ticker;
  ValueListenable<bool>? _gate;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      phase.value = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    PortalVisualFocusScope.isActiveOf(context);
    final gate = PortalVisualFocusScope.activeListenableOf(context);
    if (!identical(gate, _gate)) {
      _gate?.removeListener(_sync);
      _gate = gate;
      _gate?.addListener(_sync);
    }
    _sync();
  }

  void _sync() {
    final active = _gate?.value ?? false;
    if (active) {
      if (_ticker?.isActive == false) _ticker?.start();
    } else {
      _ticker?.stop();
    }
  }

  @override
  void dispose() {
    _gate?.removeListener(_sync);
    _ticker?.dispose();
    phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: phase,
    builder: (_, value, _) => Text('phase=${value.toStringAsFixed(2)}'),
  );
}

class _CountingPainter extends CustomPainter {
  _CountingPainter(this.count);

  final ValueNotifier<int> count;

  @override
  void paint(Canvas canvas, Size size) {
    count.value++;
  }

  @override
  bool shouldRepaint(_CountingPainter oldDelegate) => false;
}

/// Records every paint of a visible subtree: hiding the window must skip it
/// entirely, and going inactive must not repaint the held frame.
class _PaintProbe extends StatelessWidget {
  const _PaintProbe({required this.count});

  final ValueNotifier<int> count;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _CountingPainter(count),
    child: const SizedBox(width: 40, height: 40),
  );
}

String _status(WidgetTester tester) => tester
    .widget<Text>(find.byType(Text, skipOffstage: false))
    .data!;

Future<void> _pump(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  await tester.pump();
}

void main() {
  testWidgets('the gate stays closed without any lifecycle report', (
    tester,
  ) async {
    // The binding starts every test with a null lifecycle state; that is not
    // `resumed`, so nothing may animate.
    expect(tester.binding.lifecycleState, isNull);
    final container = _newContainer();
    try {
      await _pump(tester, _Probe(container).build());
      expect(_status(tester), 'inactive');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('Android inactive/hidden/paused are ineligible; only resumed is', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      final probe = _Probe(container);
      await _pump(tester, probe.build());
      expect(_status(tester), 'active');

      // The old behavior allowed `inactive`; the gate is strict now. Frames
      // stay enabled for `inactive`, so the rebuilt text is observable.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(_status(tester), 'inactive');
      expect(probe.listenable!.value, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_status(tester), 'active');
      expect(probe.listenable!.value, isTrue);

      // Frames are disabled below, so only the notifier can speak.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(probe.listenable!.value, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(probe.listenable!.value, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      expect(probe.listenable!.value, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final platform in const [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('$platform: window blur keeps a visible dashboard animating', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = _newContainer();
      final probe = _Probe(container);
      try {
        await _pump(tester, probe.build());
        expect(_status(tester), 'active');

        _blur(container);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(_status(tester), 'active');
        expect(probe.listenable!.value, isTrue);
        expect(probe.dataListenable!.value, isTrue);
        expect(probe.tickerEnabled, isTrue);
        expect(probe.visualState, PortalVisualState.active);

        _hide(container);
        expect(probe.listenable!.value, isFalse);
        expect(probe.dataListenable!.value, isFalse);
        _show(container);
        expect(probe.listenable!.value, isTrue);

        _focus(container);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(_status(tester), 'active');
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('desktop inactive with a visible blurred window keeps ticker callbacks', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: PortalVisualFocusScope(child: _Repeater()),
          ),
        ),
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      _blur(container);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      _hide(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      _show(container); // still inactive and unfocused, but visible again
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      // Desktop follows the window visibility snapshot: a lifecycle report
      // alone neither pauses nor resumes a visible window's visuals.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      _hide(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      _show(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('hidden or minimized window stops the gate until shown', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(tester, _Probe(container).build());
      expect(_status(tester), 'active');

      _hide(container);
      await tester.pump();
      expect(_status(tester), 'inactive');

      _show(container);
      await tester.pump();
      expect(_status(tester), 'active');

      _hide(container); // minimize
      await tester.pump();
      expect(_status(tester), 'inactive');

      _show(container); // restore
      await tester.pump();
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('an inactive dashboard page stays ineligible', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(tester, _Probe(container).build(pageActive: false));
      expect(_status(tester), 'inactive');

      await _pump(tester, _Probe(container).build(pageActive: true));
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('TickerMode off stays ineligible', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(tester, _Probe(container).build(tickerEnabled: false));
      expect(_status(tester), 'inactive');

      await _pump(tester, _Probe(container).build(tickerEnabled: true));
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('reduced motion stays ineligible', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(tester, _Probe(container).build(disableAnimations: true));
      expect(_status(tester), 'inactive');

      await _pump(tester, _Probe(container).build(disableAnimations: false));
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a covering route keeps the dashboard ineligible', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final navigatorKey = GlobalKey<NavigatorState>();
    try {
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Navigator(
              key: navigatorKey,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => _Probe(container).build(),
              ),
            ),
          ),
        ),
      );
      expect(_status(tester), 'active');

      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      expect(_status(tester), 'inactive');

      navigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a window already hidden at mount stays ineligible', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer(
      initial: (visible: false, focused: true),
    );
    try {
      await _pump(tester, _Probe(container).build());
      await tester.pump();
      expect(_status(tester), 'inactive');

      _show(container);
      await tester.pump();
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a window already blurred at mount stays active', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer(
      initial: (visible: true, focused: false),
    );
    try {
      await _pump(tester, _Probe(container).build());
      await tester.pump();
      expect(_status(tester), 'active');

      _focus(container);
      await tester.pump();
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('no scope means no animation approval', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(tester, _Probe(container).build(withScope: false));
      expect(_status(tester), 'inactive');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('the scope registers no native window listener', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final initialListeners = desktopWindow.listeners.length;
    try {
      await _pump(tester, _Probe(container).build());
      expect(_status(tester), 'active');
      // WindowManager owns the plugin; a view-level scope must not.
      expect(desktopWindow.listeners.length, initialListeners);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(desktopWindow.listeners.length, initialListeners);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('activeListenableOf lets a subscriber follow every transition', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final probe = _Probe(container);
    final notifications = <bool>[];
    try {
      await _pump(tester, probe.build());
      expect(probe.listenable, isNotNull);
      probe.listenable!.addListener(
        () => notifications.add(probe.listenable!.value),
      );
      expect(probe.listenable!.value, isTrue);

      _blur(container);
      await tester.pump();
      expect(probe.listenable!.value, isTrue);

      _focus(container);
      await tester.pump();
      expect(probe.listenable!.value, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(probe.listenable!.value, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(probe.listenable!.value, isTrue);

      expect(notifications, [false, true]);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('overlapping overlay leases keep the gate closed until the last release', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final probe = _Probe(container);
    PortalOverlayPauseToken? first;
    PortalOverlayPauseToken? second;
    try {
      await _pump(tester, probe.build());
      expect(probe.listenable!.value, isTrue);
      expect(_status(tester), 'active');

      first = PortalOverlayPause.instance.acquire();
      second = PortalOverlayPause.instance.acquire();
      await tester.pump();
      expect(probe.listenable!.value, isFalse);
      expect(_status(tester), 'inactive');

      first.release();
      await tester.pump();
      expect(probe.listenable!.value, isFalse);

      // Releasing the same token twice must not release the other lease.
      first.release();
      await tester.pump();
      expect(probe.listenable!.value, isFalse);

      second.release();
      await tester.pump();
      expect(probe.listenable!.value, isTrue);
      expect(_status(tester), 'active');
    } finally {
      first?.release();
      second?.release();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a visible overlay leaves interactive scrolling and watched state live', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final scroll = ScrollController();
    PortalOverlayPauseToken? token;
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: PortalVisualFocusScope(
              child: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => Column(
                    children: [
                      Text('value=${ref.watch(runTimeProvider)}'),
                      SizedBox(
                        height: 80,
                        child: ListView(
                          controller: scroll,
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (var i = 0; i < 30; i++)
                              SizedBox(width: 120, child: Text('tile $i')),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      token = PortalOverlayPause.instance.acquire();
      await tester.pump();
      container.read(runTimeProvider.notifier).value = 1;
      await tester.pump();
      expect(find.text('value=1'), findsOneWidget);

      await tester.fling(find.byType(ListView), const Offset(-120, 0), 1800);
      final atRelease = scroll.offset;
      await tester.pump(); // start the ballistic ticker on its first frame
      await tester.pump(const Duration(milliseconds: 100));
      expect(scroll.offset, greaterThan(atRelease), reason: 'fling must coast after release');
      token.release();
      scroll.jumpTo(500);
      await tester.pump();
      await tester.fling(find.byType(ListView), const Offset(120, 0), 1800);
      final ordinaryRelease = scroll.offset;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(scroll.offset, lessThan(ordinaryRelease),
          reason: 'the same strip physics also coasts without an overlay');
    } finally {
      token?.release();
      scroll.dispose();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('overlay pauses AUTO decoration without muting interactive controls', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    PortalOverlayPauseToken? token;
    try {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: PortalVisualFocusScope(
            child: Scaffold(
              body: AutoFastestButton(
                primaryLabel: 'Auto',
                secondaryLabel: 'Fastest',
                enabled: true,
                onTap: () {},
                onLongPress: () {},
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      token = PortalOverlayPause.instance.acquire();
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      token.release();
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      token?.release();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('disposing an overlay boundary releases its lease', (tester) async {
    final token = PortalOverlayPause.instance.acquire();
    try {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: PortalOverlayPauseBoundary(
            token: token,
            child: const SizedBox.shrink(),
          ),
        ),
      );
      expect(PortalOverlayPause.instance.isPaused, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(PortalOverlayPause.instance.isPaused, isFalse);
      expect(PortalOverlayPause.instance.activeCount, 0);
    } finally {
      token.release();
    }
  });

  testWidgets('overlay release during unmount notifies after the tree unlocks', (tester) async {
    final token = PortalOverlayPause.instance.acquire();
    bool? pausedDuringUnmount;
    try {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Row(children: [
          PortalOverlayPauseBoundary(token: token, child: const SizedBox.shrink()),
          _PauseAtDispose((paused) => pausedDuringUnmount = paused),
        ]),
      ));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(pausedDuringUnmount, isTrue);
      expect(PortalOverlayPause.instance.listenable.value, isFalse);
      expect(PortalOverlayPause.instance.activeCount, 0);
    } finally {
      token.release();
    }
  });

  testWidgets('replacement overlay lease stays closed through unmount', (tester) async {
    final old = PortalOverlayPause.instance.acquire();
    final notices = <bool>[];
    void record() => notices.add(PortalOverlayPause.instance.listenable.value);
    PortalOverlayPause.instance.listenable.addListener(record);
    PortalOverlayPauseToken? replacement;
    try {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Row(children: [
          PortalOverlayPauseBoundary(token: old, child: const SizedBox.shrink()),
          _PauseAtDispose((_) => replacement = PortalOverlayPause.instance.acquire()),
        ]),
      ));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(PortalOverlayPause.instance.activeCount, 1);
      expect(PortalOverlayPause.instance.listenable.value, isTrue);
      expect(notices, isNot(contains(false)));
    } finally {
      old.release();
      replacement?.release();
      PortalOverlayPause.instance.listenable.removeListener(record);
      await tester.pump();
    }
  });

  testWidgets('the scope turns TickerMode off whenever the gate closes', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      final probe = _Probe(container);
      await _pump(tester, probe.build());
      expect(_status(tester), 'active');
      expect(probe.tickerEnabled, isTrue);
      expect(probe.visualState, PortalVisualState.active);

      // Visible but unfocused: tickers and paint state remain active.
      _blur(container);
      await tester.pump();
      expect(_status(tester), 'active');
      expect(probe.tickerEnabled, isTrue);
      expect(probe.visualState, PortalVisualState.active);

      _focus(container);
      await tester.pump();
      expect(probe.tickerEnabled, isTrue);
      expect(probe.visualState, PortalVisualState.active);

      // Android inactive: held, never dimmed.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(probe.listenable!.value, isFalse);
      expect(probe.tickerEnabled, isFalse);
      expect(probe.visualState, PortalVisualState.held);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(probe.tickerEnabled, isTrue);
      expect(probe.visualState, PortalVisualState.active);

      // Minimized window: no paint state at all.
      _hide(container);
      await tester.pump();
      expect(probe.tickerEnabled, isFalse);
      expect(probe.visualState, PortalVisualState.hidden);

      _show(container);
      await tester.pump();
      expect(probe.tickerEnabled, isTrue);
      expect(probe.visualState, PortalVisualState.active);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a repeating decoration stops on every closed gate and resumes', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: PortalVisualFocusScope(child: _Repeater()),
          ),
        ),
      );
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _blur(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _focus(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _hide(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      _show(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('the AUTO shimmer stops on every closed gate and resumes', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: PortalVisualFocusScope(
              child: Scaffold(
                body: Center(
                  child: AutoFastestButton(
                    primaryLabel: 'Auto',
                    secondaryLabel: 'Fastest',
                    enabled: true,
                    onTap: () {},
                    onLongPress: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(AutoFastestButton.shimmerKey), findsOneWidget);
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _blur(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _focus(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      _hide(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);

      _show(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('an inactive app holds its last frame without repainting it', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final paints = ValueNotifier<int>(0);
    addTearDown(paints.dispose);
    try {
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: PortalVisualFocusScope(child: _PaintProbe(count: paints)),
          ),
        ),
      );
      expect(paints.value, greaterThan(0));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      final held = paints.value;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(paints.value, held,
          reason: 'Going inactive must not repaint the working screen.');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a hidden window paints nothing and restores the same picture', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    final paints = ValueNotifier<int>(0);
    addTearDown(paints.dispose);
    try {
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: PortalVisualFocusScope(child: _PaintProbe(count: paints)),
          ),
        ),
      );
      expect(paints.value, greaterThan(0));

      _hide(container); // minimize
      await tester.pump();
      final hidden = paints.value;
      await tester.pump(const Duration(seconds: 2));
      expect(paints.value, hidden,
          reason: 'A hidden/minimized window must not paint its visuals.');
      expect(tester.binding.transientCallbackCount, 0);

      _show(container); // restore
      await tester.pump();
      expect(paints.value, greaterThan(hidden));
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('data eligibility stays true under reduced motion/TickerMode while animation stops', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      // Reduced motion: motion gate closed, data gate open. A provider
      // watcher under the scope still rebuilds with live data, with no ticker.
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: PortalVisualFocusScope(child: _TrafficProbe()),
            ),
          ),
        ),
      );
      expect(find.text('traffic=off'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
      container.read(runTimeProvider.notifier).value = 1;
      await tester.pump();
      expect(
        find.text('traffic=on'),
        findsOneWidget,
        reason: 'Visible reduced motion must still receive data updates.',
      );
      expect(tester.binding.transientCallbackCount, 0);

      // A probe under the same reduced-motion scope sees both gates.
      final probe = _Probe(container);
      await _pump(tester, probe.build(disableAnimations: true));
      expect(_status(tester), 'inactive');
      expect(probe.visualState, PortalVisualState.dimmed);
      expect(probe.dataVisible, isTrue);
      expect(probe.dataListenable!.value, isTrue);

      // Outer TickerMode off (e.g. a legacy page wrapper) must not hide data.
      await _pump(tester, probe.build(tickerEnabled: false));
      expect(_status(tester), 'inactive');
      expect(probe.dataVisible, isTrue);
      expect(probe.dataListenable!.value, isTrue);

      // Blur remains live; hidden/backgrounded/covered screens close data.
      await _pump(tester, probe.build());
      expect(probe.dataVisible, isTrue);
      _blur(container);
      await tester.pump();
      expect(probe.dataVisible, isTrue);
      expect(probe.dataListenable!.value, isTrue);

      _focus(container);
      await tester.pump();
      expect(probe.dataVisible, isTrue);
      _hide(container);
      await tester.pump();
      expect(probe.dataVisible, isFalse);
      _show(container);
      await tester.pump();
      expect(probe.dataVisible, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(probe.dataVisible, isFalse);
      expect(probe.dataListenable!.value, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(probe.dataVisible, isTrue);

      final token = PortalOverlayPause.instance.acquire();
      await tester.pump();
      expect(probe.dataVisible, isFalse);
      token.release();
      await tester.pump();
      expect(probe.dataVisible, isTrue);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a circuit-like ticker resumes its phase on the first 500ms frame after reopen', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: PortalVisualFocusScope(child: _TickerPhaseProbe()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // Close the gate (desktop minimize), then reopen it.
      _hide(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
      _show(container);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // The first 500 ms after reopen must actually advance the phase:
      // the scope's TickerMode must be effective before the resumed ticker's
      // first frame, not one frame late.
      await tester.pump(const Duration(milliseconds: 500));
      final text = tester
          .widget<Text>(find.byType(Text, skipOffstage: false))
          .data!;
      final phase = double.parse(text.split('=').last);
      expect(phase, greaterThan(0.4), reason: text);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('traffic-like provider updates do not rebuild while the gate is closed and resume with the latest value', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(
        tester,
        UncontrolledProviderScope(
          container: container,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: PortalVisualFocusScope(child: _TrafficProbe()),
          ),
        ),
      );
      expect(find.text('traffic=off'), findsOneWidget);

      // Android inactive: a traffic/provider update must not rebuild or
      // repaint the working screen.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      container.read(runTimeProvider.notifier).value = 1;
      await tester.pump();
      expect(find.text('traffic=off'), findsOneWidget,
          reason: 'An inactive screen must not rebuild on provider updates.');
      expect(find.text('traffic=on'), findsNothing);

      // Resume: the latest value is rendered immediately.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('traffic=on'), findsOneWidget);

      // Minimized window: the same pause; restoring shows the latest value.
      _hide(container);
      await tester.pump();
      container.read(runTimeProvider.notifier).value = null;
      await tester.pump();
      expect(find.text('traffic=on', skipOffstage: false), findsOneWidget,
          reason: 'A minimized window must not rebuild on provider updates.');
      expect(find.text('traffic=off', skipOffstage: false), findsNothing);

      _show(container);
      await tester.pump();
      expect(find.text('traffic=off'), findsOneWidget);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
