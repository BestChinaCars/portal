import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/ui/inherited.dart' show PageActivityScope;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How the dashboard's visuals may be painted right now.
///
/// The shared gate has three closed shapes besides stopping every ticker:
///
///  * [active] — every decorative clock runs at full speed.
///  * [dimmed] — a visible foreground dashboard whose local motion gate is
///    closed (covered route, overlay, inactive page or reduced motion).
///  * [held] — the app is inactive on Android, hidden/paused on any platform,
///    or has not reported a foreground lifecycle yet. The last painted frame
///    is held untouched: no repaint, blur swap or ticker.
///  * [hidden] — the native window is hidden/minimized: the whole dashboard
///    subtree keeps its state and layout but paints nothing at all, and no
///    hidden blur layer is created.
enum PortalVisualState { active, dimmed, held, hidden }

/// Keeps UI-only event listeners and timers inside the shared visual gate.
///
/// Riverpod pauses `ref.watch` subscriptions under `TickerMode(false)`, but
/// `ref.listen` and `ref.listenManual` callbacks keep firing. A widget that
/// listens for visual updates (status holds, throttled counts, tutorial
/// checks) mixes this in, skips work while [portalGateOpen] is false, and
/// rehydrates from the latest provider value in [onPortalVisualResumed].
/// The gate here is the data-eligibility gate ([PortalVisualFocusScope.dataListenableOf]):
/// a visible reduced-motion screen still receives data updates; only hiding,
/// backgrounding, a covered route or an overlay pauses them.
mixin PortalVisualGateAware<T extends StatefulWidget> on State<T> {
  ValueListenable<bool>? _portalGate;
  bool _portalGateOpen = true;

  bool get portalGateOpen => _portalGateOpen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final gate = PortalVisualFocusScope.dataListenableOf(context);
    if (!identical(gate, _portalGate)) {
      _portalGate?.removeListener(_onPortalGateChanged);
      _portalGate = gate;
      _portalGate?.addListener(_onPortalGateChanged);
    }
    _portalGateOpen = gate?.value ?? true;
  }

  void _onPortalGateChanged() {
    final open = _portalGate?.value ?? true;
    if (open == _portalGateOpen) return;
    _portalGateOpen = open;
    if (!mounted) return;
    if (open) {
      // Deferred: the gate can open from a build-phase dependency change, and
      // rehydration may both setState and rehydrate provider caches.
      scheduleMicrotask(() {
        if (mounted && _portalGateOpen) onPortalVisualResumed();
      });
    } else {
      onPortalVisualPaused();
    }
  }

  /// Cancel UI-only timers here; never call setState while hidden.
  void onPortalVisualPaused() {}

  /// Read the latest provider state and repaint once here.
  void onPortalVisualResumed() {}

  @override
  void dispose() {
    _portalGate?.removeListener(_onPortalGateChanged);
    _portalGate = null;
    super.dispose();
  }
}

/// A reference-counted lease for a covering overlay (tour, simple intro,
/// exclusion editor) that hides the dashboard while it is on screen.
///
/// Acquire one token before inserting the overlay and release it on every
/// dismissal and disposal path. Releasing the same token more than once is
/// harmless, so a close callback and a widget dispose may both release it.
class PortalOverlayPauseToken {
  PortalOverlayPauseToken._(this._owner);

  final PortalOverlayPause _owner;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _owner._release(this);
  }
}

/// The shared pause state for covering overlays.
///
/// Overlays do not share a global boolean: each one holds its own token in a
/// set, so two overlapping covers need two releases and a double release can
/// never clear another overlay's lease. The scope listens to [listenable] and
/// closes its gate while any token remains.
class PortalOverlayPause {
  PortalOverlayPause._();

  static final PortalOverlayPause instance = PortalOverlayPause._();

  final Set<PortalOverlayPauseToken> _tokens = <PortalOverlayPauseToken>{};
  // Process-scoped with [instance]: overlays across routes and rebuilds share
  // this notifier until process exit, so no widget owns or disposes it.
  final ValueNotifier<bool> _paused = ValueNotifier<bool>(false);

  ValueListenable<bool> get listenable => _paused;
  bool get isPaused => _tokens.isNotEmpty;

  /// Test/diagnostic view of the currently held leases.
  int get activeCount => _tokens.length;

  PortalOverlayPauseToken acquire() {
    final token = PortalOverlayPauseToken._(this);
    _tokens.add(token);
    if (_tokens.length == 1) _paused.value = true;
    return token;
  }

  void _release(PortalOverlayPauseToken token) {
    if (!_tokens.remove(token)) return;
    if (_tokens.isNotEmpty) return;
    // An overlay can be removed while Flutter is finalizing the tree (for
    // example, when a narrow pinned control moves into the wide layout).
    // Notifying the visual scope here would rebuild it while the tree is
    // locked. Keep the lease count current, but publish the open gate after
    // that frame; a new lease acquired meanwhile must keep it closed.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (_tokens.isEmpty) _paused.value = false;
      });
    } else {
      _paused.value = false;
    }
  }
}

/// Releases [token] when the overlay subtree is disposed. This is the
/// fallback for an overlay that is torn down by its Overlay without running
/// its own close callback (app teardown, route replacement, widget tests).
class PortalOverlayPauseBoundary extends StatefulWidget {
  const PortalOverlayPauseBoundary({
    super.key,
    required this.token,
    required this.child,
  });

  final PortalOverlayPauseToken token;
  final Widget child;

  @override
  State<PortalOverlayPauseBoundary> createState() =>
      _PortalOverlayPauseBoundaryState();
}

class _PortalOverlayPauseBoundaryState
    extends State<PortalOverlayPauseBoundary> {
  @override
  void didUpdateWidget(PortalOverlayPauseBoundary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.token, oldWidget.token)) {
      oldWidget.token.release();
    }
  }

  @override
  void dispose() {
    widget.token.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The one shared answer to "may the dashboard animate right now" and,
/// separately, "may the dashboard receive visual data right now".
///
/// The **animation** gate ([isActiveOf] / [activeListenableOf]) is open only
/// when ALL of the following hold:
///
///  * the app is foreground: Android (including TV) requires `resumed`;
///    macOS/Windows/Linux also allow `inactive` while the window is visible
///    (desktop blur alone must not stop motion);
///  * the native window is visible: [WindowManager] publishes hide/show and
///    minimize/restore events into [portalWindowVisualProvider], which starts
///    visible until the native window first reports and drops a stale initial
///    read behind any newer window event;
///  * the dashboard is the active page ([PageActivityScope]) and no covering
///    route (dialog, sheet) hides it on any enclosing navigator, and no
///    covering root overlay (tour, simple intro, exclusion editor) holds a
///    [PortalOverlayPause] token;
///  * the ambient [TickerMode] is enabled and the reduced-motion preference
///    is off.
///
/// The **data** gate ([dataVisibleOf] / [dataListenableOf]) is the same
/// lifecycle/window/page/route/overlay condition WITHOUT the ambient
/// TickerMode and reduced-motion requirements: a visible reduced-motion
/// screen keeps receiving live hub/connect/flow data while its animation
/// clocks stay stopped. The subtree [TickerMode] follows physical visibility
/// and page eligibility but deliberately ignores foreground overlay pauses:
/// those dim the decorative/data gates while their exposed controls still
/// need provider notifications and ballistic scrolling. Hidden, covered and
/// suspended pages still mute [TickerMode] and Riverpod subscriptions.
///
/// Android and TV mount no window manager to publish into the provider, so
/// it stays active there: lifecycle plus dashboard visibility gate them,
/// nothing else. Views never touch the desktop window plugin directly.
///
/// A connected portal that is visible stays alive at zero traffic: traffic
/// intensity is a painting concern, never an eligibility one.
///
/// Integration: the page shell (`lib/pages/home.dart`) mounts ONE scope per
/// dashboard page, above `DashboardView`/`HeroDashboard` and every
/// provider-watching parent, under the page's
/// `PageActivityScope`/`TickerMode` wrappers and its `MaterialPage`. No
/// dashboard branch mounts its own scope. A widget mounted without any scope
/// is treated as ineligible: a gate that defaults open is not a gate.
class PortalVisualFocusScope extends ConsumerStatefulWidget {
  const PortalVisualFocusScope({super.key, required this.child});

  final Widget child;

  /// Whether the caller's subtree may animate, registering a dependency on
  /// the enclosing scope and on every dashboard-local condition, so the
  /// widget rebuilds whenever any part of the answer changes.
  ///
  /// The value is read live from the scope's notifier, not from a build-time
  /// snapshot: a hidden app stops producing frames, and a stale snapshot
  /// would keep the gate open behind the frozen picture.
  ///
  /// Returns false when no [PortalVisualFocusScope] encloses the context.
  static bool isActiveOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_PortalFocusScope>();
    if (scope == null) {
      // No scope above: nobody approved this subtree for animation.
      return false;
    }
    // The scope's own value already covers app/window state and — when the
    // scope is mounted inside the dashboard content, as it must be — the
    // page/route/ticker conditions at its position. Re-checking them here
    // keeps the answer correct even for a scope mounted higher up.
    return scope.listenable.value && _locallyActive(context);
  }

  /// The scope's combined gate as a [ValueListenable] for non-building
  /// consumers (the filter circuit's timer). Establishes no build dependency
  /// by design; null when no scope encloses the context.
  static ValueListenable<bool>? activeListenableOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<_PortalFocusScope>()
        ?.listenable;
  }

  /// How the visuals should be painted right now (active, static dimmed,
  /// held or hidden). Registers a dependency on the scope, so a widget that
  /// paints differently per state rebuilds when the state changes. Without
  /// a scope the dashboard is ineligible for animation (static dimmed).
  static PortalVisualState visualStateOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<_PortalFocusScope>()
            ?.visualState ??
        PortalVisualState.dimmed;
  }

  /// The paint state as a [ValueListenable] for painters that must stop
  /// without registering an inherited dependency (the gateway). Null when no
  /// scope encloses the context.
  static ValueListenable<PortalVisualState>? visualStateListenableOf(
    BuildContext context,
  ) {
    return context
        .getInheritedWidgetOfExactType<_PortalFocusScope>()
        ?.visualListenable;
  }

  /// Visual **data** eligibility for dashboard lanes (hub rate, connect/flow
  /// state, server rows). This deliberately excludes animation-disabling
  /// conditions: a visible dashboard with reduced motion still receives data
  /// updates while its animation clocks stay stopped. It requires the app
  /// foreground, the native window visible (focus is not required on
  /// desktop), the dashboard page active, no covering route or overlay pause.
  ///
  /// Registers an inherited dependency on the scope and on the page/route
  /// conditions, so a builder using it rebuilds when data eligibility flips;
  /// it does **not** depend on `TickerMode` or reduced motion, so neither can
  /// freeze data. Returns false when no [PortalVisualFocusScope] encloses
  /// the context.
  static bool dataVisibleOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_PortalFocusScope>();
    if (scope == null) return false;
    return scope.dataListenable.value && _locallyDataVisible(context);
  }

  /// The same data-eligibility gate as a [ValueListenable] for lane timers
  /// and non-building consumers. Establishes no build dependency; null when
  /// no scope encloses the context.
  static ValueListenable<bool>? dataListenableOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<_PortalFocusScope>()
        ?.dataListenable;
  }

  static bool _locallyDataVisible(BuildContext context) =>
      PageActivityScope.isActiveOf(context) &&
      !_coveredByRoute(context) &&
      !PortalOverlayPause.instance.isPaused;

  static bool _locallyActive(BuildContext context) =>
      _localConditionsOf(context) &&
      !_coveredByRoute(context) &&
      !PortalOverlayPause.instance.isPaused;

  static bool _localConditionsOf(BuildContext context) =>
      PageActivityScope.isActiveOf(context) &&
      TickerMode.valuesOf(context).enabled &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  /// A dialog, sheet or tour may leave [TickerMode] untouched while still
  /// hiding the dashboard, so every enclosing navigator route must itself be
  /// current — the topmost on its own navigator.
  static bool _coveredByRoute(BuildContext context) {
    ModalRoute<dynamic>? route = ModalRoute.of(context);
    while (route != null) {
      if (!route.isCurrent) return true;
      final navigator = route.navigator;
      if (navigator == null) return false;
      // The route enclosing the navigator this route lives on; null above
      // the root navigator ends the walk.
      route = ModalRoute.of(navigator.context);
    }
    return false;
  }

  @override
  ConsumerState<PortalVisualFocusScope> createState() =>
      _PortalVisualFocusScopeState();
}

class _PortalFocusScope extends InheritedWidget {
  const _PortalFocusScope({
    required this.active,
    required this.dataActive,
    required this.visualState,
    required this.listenable,
    required this.dataListenable,
    required this.visualListenable,
    required super.child,
  });

  /// Snapshot of the gate at this build; mutating [listenable] does not
  /// change it, which is what makes [updateShouldNotify] meaningful.
  final bool active;
  final bool dataActive;
  final PortalVisualState visualState;
  final ValueListenable<bool> listenable;
  final ValueListenable<bool> dataListenable;
  final ValueListenable<PortalVisualState> visualListenable;

  @override
  bool updateShouldNotify(_PortalFocusScope oldWidget) =>
      active != oldWidget.active ||
      dataActive != oldWidget.dataActive ||
      visualState != oldWidget.visualState;
}

class _PortalVisualFocusScopeState extends ConsumerState<PortalVisualFocusScope>
    with WidgetsBindingObserver {
  final ValueNotifier<bool> _active = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _dataActive = ValueNotifier<bool>(false);
  final ValueNotifier<PortalVisualState> _visualState =
      ValueNotifier<PortalVisualState>(PortalVisualState.held);

  AppLifecycleState? _lifecycleState;
  bool _appForeground = false;

  // Desktop Flutter can report `inactive` when another visible window gains
  // focus. Only a hidden/paused/detached lifecycle or native window hide /
  // minimize makes that desktop dashboard ineligible. Android (including TV)
  // still requires `resumed`, so screen-off/background behavior is unchanged.
  bool _foregroundFor(AppLifecycleState? state) =>
      state == AppLifecycleState.resumed ||
      (state == AppLifecycleState.inactive &&
          switch (defaultTargetPlatform) {
            TargetPlatform.macOS ||
            TargetPlatform.windows ||
            TargetPlatform.linux => true,
            _ => false,
          });

  /// Dashboard-local conditions at the scope's own position, re-read with
  /// dependency registration on every [didChangeDependencies].
  bool _localConditions = false;
  bool _localDataConditions = false;
  bool _routeCovered = false;
  bool _ambientTickerEnabled = true;
  ValueListenable<TickerModeData>? _tickerModeValues;
  PortalWindowVisual _visual = (visible: true, focused: true);

  @override
  void initState() {
    super.initState();
    _lifecycleState = WidgetsBinding.instance.lifecycleState;
    _appForeground = _foregroundFor(_lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    PortalOverlayPause.instance.listenable.addListener(_onOverlayPauseChanged);
    _reconcile();
  }

  void _onOverlayPauseChanged() => _reconcile();

  /// The private `_ModalScopeStatus` element of [route]. Subscribing to every
  /// enclosing route's status is what notifies this scope when a root route
  /// covers a nested Navigator: the inner route stays current, so its
  /// inherited status never changes, while the outer route's status does.
  InheritedElement? _statusElementOf(ModalRoute<dynamic> route) {
    final subtree = route.subtreeContext;
    if (subtree == null) return null;
    InheritedElement? found;
    subtree.visitAncestorElements((element) {
      if (element is InheritedElement && element.widget is InheritedModel) {
        try {
          if (identical((element.widget as dynamic).route, route)) {
            found = element;
            return false;
          }
        } catch (_) {
          // Another InheritedModel on the path; keep walking.
        }
      }
      return true;
    });
    return found;
  }

  void _syncRouteSubscriptions(BuildContext context) {
    final routes = <ModalRoute<dynamic>>[];
    ModalRoute<dynamic>? route = ModalRoute.of(context);
    while (route != null) {
      routes.add(route);
      final navigator = route.navigator;
      if (navigator == null) break;
      route = ModalRoute.of(navigator.context);
    }
    for (final route in routes) {
      final status = _statusElementOf(route);
      if (status != null) context.dependOnInheritedElement(status);
    }
    _routeCovered = routes.any((route) => !route.isCurrent);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    _appForeground = _foregroundFor(state);
    _reconcile();
  }

  /// A minimized/hidden window paints nothing; a backgrounded app or
  /// Android inactive/screen-off holds its last frame. Desktop blur alone
  /// does not change the paint state while the window remains visible.
  PortalVisualState _wantedVisualState(bool gateOpen) {
    if (!_visual.visible) return PortalVisualState.hidden;
    if (gateOpen) return PortalVisualState.active;
    // No lifecycle report, or Android inactive/screen-off: hold the last frame.
    // This also covers hidden/paused/detached on every platform.
    if (!_appForeground) return PortalVisualState.held;
    // Foreground and visible, yet the local gate closed (covered route or
    // overlay, inactive page, reduced motion): static blur.
    return PortalVisualState.dimmed;
  }

  void _reconcile() {
    // A sibling overlay can release its pause lease during unmount, after
    // this scope's element is deactivated. Use the cached window snapshot
    // instead of an ancestor lookup so that notification stays safe.
    final base =
        _appForeground &&
        _visual.visible &&
        !_routeCovered &&
        !PortalOverlayPause.instance.isPaused;
    final wanted = base && _localConditions;
    final wantedData = base && _localDataConditions;
    final wantedState = _wantedVisualState(wanted);
    final visualChanged = _visualState.value != wantedState;
    final activeChanged = _active.value != wanted;
    final dataChanged = _dataActive.value != wantedData;
    if (!visualChanged && !activeChanged && !dataChanged) return;
    // Publish eligibility before the animation flag so listeners reacting to
    // either gate already see the new paint state.
    if (dataChanged) _dataActive.value = wantedData;
    if (visualChanged) _visualState.value = wantedState;
    // Make the subtree TickerMode effective BEFORE the animation notifier
    // fires: otherwise a circuit/bus ticker started by that listener is still
    // muted, schedules its first tick one frame late, and restarts its phase
    // at zero on the first resumed frame. Outside the build phase we can
    // update TickerMode's public notifiers synchronously; inside a build we
    // defer to a microtask.
    _syncTickerMode();
    if (activeChanged) _active.value = wanted;
    if (!mounted) return;
    setState(() {});
  }

  void _syncTickerMode() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      scheduleMicrotask(() {
        if (mounted) _applyTickerModeNow();
      });
      return;
    }
    _applyTickerModeNow();
  }

  // A foreground overlay pauses decorative/dashboard work through the visual
  // and data gates, but its uncovered controls still need Riverpod rebuilds and
  // Flutter's ballistic scroll tickers. TickerMode(false) also freezes both.
  bool get _interactionTickerEnabled =>
      _appForeground &&
      _visual.visible &&
      !_routeCovered &&
      _localDataConditions &&
      _ambientTickerEnabled;

  void _applyTickerModeNow() {
    final enabled = _interactionTickerEnabled;
    final valuesNotifier = _tickerModeValues;
    final next = TickerModeData(enabled: enabled, forceFrames: false);
    if (valuesNotifier is ValueNotifier<TickerModeData> &&
        valuesNotifier.value != next) {
      valuesNotifier.value = next;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visual = ref.read(portalWindowVisualProvider);
    _ambientTickerEnabled = TickerMode.valuesOf(context).enabled;
    _localConditions = PortalVisualFocusScope._localConditionsOf(context);
    _localDataConditions = PageActivityScope.isActiveOf(context);
    _syncRouteSubscriptions(context);
    _reconcile();
  }

  @override
  Widget build(BuildContext context) {
    // A WindowManager publish arrives outside the build phase, so the
    // listener below runs `_reconcile` then too: the notifier flips and its
    // own listeners (gateway, circuit) may call setState without ever
    // mutating anything while this scope is building.
    ref.listen(portalWindowVisualProvider, (_, next) {
      _visual = next;
      _reconcile();
    });
    final active = _active.value;
    final dataActive = _dataActive.value;
    final visualState = _visualState.value;
    return _PortalFocusScope(
      active: active,
      dataActive: dataActive,
      visualState: visualState,
      listenable: _active,
      dataListenable: _dataActive,
      visualListenable: _visualState,
      child: Visibility(
        // Hidden/minimized window: keep state and layout, paint nothing.
        // Visible states are a no-op fast path (no opacity layer).
        visible: visualState != PortalVisualState.hidden,
        maintainState: true,
        maintainSize: true,
        maintainAnimation: true,
        maintainSemantics: false,
        maintainInteractivity: false,
        child: TickerMode(
          // A covering overlay closes the dashboard's decorative and data
          // gates, not its interaction clock: the tutorial strip must coast
          // after a fling and both it and the exclusion editor must rebuild
          // when a finger changes a provider. Hidden/covered/background pages
          // still mute tickers and Riverpod subscriptions.
          enabled: _interactionTickerEnabled,
          child: Builder(
            builder: (context) {
              _tickerModeValues = TickerMode.getValuesNotifier(context);
              return widget.child;
            },
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    PortalOverlayPause.instance.listenable.removeListener(
      _onOverlayPauseChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    _tickerModeValues = null;
    _active.dispose();
    _dataActive.dispose();
    _visualState.dispose();
    super.dispose();
  }
}
