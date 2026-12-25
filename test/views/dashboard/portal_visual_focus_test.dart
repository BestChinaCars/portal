import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/ui/inherited.dart' show PageActivityScope;
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' show MaterialPageRoute;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window/window.dart' show desktopWindow;

/// The shared visual gate: the dashboard may animate only while the app is
/// foreground/resumed, the window visual provider reports a visible AND
/// focused native window, the dashboard is the active page and no covering
/// route hides it, tickers are enabled and the reduced-motion preference is
/// off. `AppLifecycleState.inactive` is NOT eligible any more.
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

  Widget build({
    bool pageActive = true,
    bool tickerEnabled = true,
    bool disableAnimations = false,
    bool withScope = true,
  }) {
    Widget child = Builder(
      builder: (context) {
        listenable = PortalVisualFocusScope.activeListenableOf(context);
        return Text(
          PortalVisualFocusScope.isActiveOf(context) ? 'active' : 'inactive',
        );
      },
    );
    if (!pageActive) child = PageActivityScope(isActive: false, child: child);
    if (!tickerEnabled) child = TickerMode(enabled: false, child: child);
    if (disableAnimations) {
      child = MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: child,
      );
    }
    final rooted = Directionality(
      textDirection: TextDirection.ltr,
      child: withScope ? PortalVisualFocusScope(child: child) : child,
    );
    return UncontrolledProviderScope(container: container, child: rooted);
  }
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

  testWidgets('inactive is not eligible; only resumed is', (tester) async {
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
    }
  });

  testWidgets('desktop window blur stops the gate and focus restores it', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer();
    try {
      await _pump(tester, _Probe(container).build());
      expect(_status(tester), 'active');

      _blur(container);
      await tester.pump();
      expect(_status(tester), 'inactive');

      _focus(container);
      await tester.pump();
      expect(_status(tester), 'active');
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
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

  testWidgets('a window already blurred at mount stays ineligible until focus', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = _newContainer(
      initial: (visible: true, focused: false),
    );
    try {
      await _pump(tester, _Probe(container).build());
      await tester.pump();
      expect(_status(tester), 'inactive');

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
      expect(probe.listenable!.value, isFalse);

      _focus(container);
      await tester.pump();
      expect(probe.listenable!.value, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(probe.listenable!.value, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(probe.listenable!.value, isTrue);

      expect(notifications, [false, true, false, true]);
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
}
