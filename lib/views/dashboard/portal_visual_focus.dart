import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/ui/inherited.dart' show PageActivityScope;
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
    if (_tokens.isEmpty) _paused.value = false;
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

/// The one shared answer to "may the dashboard animate right now".
///
/// Both motion consumers — the cosmic porthole and the filter circuit — read
/// the same condition, so one picture can never run while the other stops.
/// The gate is open only when ALL of the following hold:
///
///  * the app is foreground: `AppLifecycleState.resumed`, strictly — the old
///    permissive `inactive` no longer counts;
///  * the native window is visible and focused: [WindowManager] publishes
///    focus/blur and visibility events into [portalWindowVisualProvider],
///    which starts active until the native window first reports and drops a
///    stale initial read behind any newer window event;
///  * the dashboard is the active page ([PageActivityScope]) and no covering
///    route (dialog, sheet) hides it on any enclosing navigator, and no
///    covering root overlay (tour, simple intro, exclusion editor) holds a
///    [PortalOverlayPause] token;
///  * [TickerMode] is enabled and the reduced-motion preference is off.
///
/// Android and TV mount no window manager to publish into the provider, so
/// it stays active there: lifecycle plus dashboard visibility gate them,
/// nothing else. Views never touch the desktop window plugin directly.
///
/// A connected portal that is visible stays alive at zero traffic: traffic
/// intensity is a painting concern, never an eligibility one.
///
/// Integration: mount ONE scope inside the dashboard page content — under the
/// page's `PageActivityScope`/`TickerMode` wrappers and its `MaterialPage` —
/// so the [activeListenableOf] value reflects dashboard-local state too. The
/// filter circuit subscribes to [activeListenableOf] to pause/restart its
/// expiry timer on every transition, and each of its callbacks should still
/// re-check [isActiveOf] as a fail-safe. A widget mounted without any scope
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
    final scope = context.dependOnInheritedWidgetOfExactType<_PortalFocusScope>();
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
    required this.listenable,
    required super.child,
  });

  /// Snapshot of the gate at this build; mutating [listenable] does not
  /// change it, which is what makes [updateShouldNotify] meaningful.
  final bool active;
  final ValueListenable<bool> listenable;

  @override
  bool updateShouldNotify(_PortalFocusScope oldWidget) =>
      active != oldWidget.active;
}

class _PortalVisualFocusScopeState extends ConsumerState<PortalVisualFocusScope>
    with WidgetsBindingObserver {
  final ValueNotifier<bool> _active = ValueNotifier<bool>(false);

  bool _appResumed = false;

  /// Dashboard-local conditions at the scope's own position, re-read with
  /// dependency registration on every [didChangeDependencies].
  bool _localConditions = false;
  bool _routeCovered = false;
  PortalWindowVisual _visual = (visible: true, focused: true);

  @override
  void initState() {
    super.initState();
    _appResumed =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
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
    _appResumed = state == AppLifecycleState.resumed;
    _reconcile();
  }

  void _reconcile() {
    // A sibling overlay can release its pause lease during unmount, after
    // this scope's element is deactivated. Use the cached window snapshot
    // instead of an ancestor lookup so that notification stays safe.
    final wanted = _appResumed &&
        _visual.visible &&
        _visual.focused &&
        _localConditions &&
        !_routeCovered &&
        !PortalOverlayPause.instance.isPaused;
    if (_active.value == wanted) return;
    _active.value = wanted;
    if (!mounted) return;
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visual = ref.read(portalWindowVisualProvider);
    _localConditions = PortalVisualFocusScope._localConditionsOf(context);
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
    return _PortalFocusScope(
      active: _active.value,
      listenable: _active,
      child: widget.child,
    );
  }

  @override
  void dispose() {
    PortalOverlayPause.instance.listenable.removeListener(_onOverlayPauseChanged);
    WidgetsBinding.instance.removeObserver(this);
    _active.dispose();
    super.dispose();
  }
}
