import 'dart:async';

import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/ui/inherited.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef PollGuard = bool Function();

mixin ActivePollingMixin<T extends StatefulWidget>
    on State<T>, WidgetsBindingObserver {
  Timer? _pollTimer;
  bool _isForeground = false;
  bool _isPageActive = true;
  bool _isWindowVisible = true;
  bool _isPolling = false;
  int _pollGeneration = 0;
  ProviderSubscription<PortalWindowVisual>? _windowVisualSubscription;

  Duration get pollInterval;

  bool get pollOnStart => true;

  Future<void> poll(PollGuard isCurrent);

  bool get canPoll =>
      mounted &&
      _isForeground &&
      _isPageActive &&
      (!system.isDesktop || system.isAndroid || _isWindowVisible);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycleState = WidgetsBinding.instance.lifecycleState;
    _isForeground =
        isDesktopTargetPlatform ||
        (system.isAndroid
            ? lifecycleState == AppLifecycleState.resumed
            : lifecycleState == null ||
                  lifecycleState == AppLifecycleState.resumed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _syncPolling();
      }
    });
  }

  /// Desktop windows stay in the widget tree while minimized, and the
  /// lifecycle observer does not report that state on every platform. The
  /// native window manager publishes it into [portalWindowVisualProvider];
  /// subscribe here so minimizing stops the timer and invalidates an in-flight
  /// poll, and restoring resumes from scratch.
  bool _syncWindowVisibility() {
    if (!system.isDesktop || system.isAndroid) {
      return false;
    }
    final ProviderContainer container;
    try {
      container = ProviderScope.containerOf(context, listen: false);
    } on StateError {
      // Standalone widgets in tests may have no scope; they have no native
      // window to report either, so the default visible state stands.
      return false;
    }
    _windowVisualSubscription ??= container.listen(portalWindowVisualProvider, (
      _,
      next,
    ) {
      final visible = next.visible;
      if (_isWindowVisible == visible) {
        return;
      }
      _isWindowVisible = visible;
      _syncPolling();
    });
    final visible = container.read(portalWindowVisualProvider).visible;
    if (_isWindowVisible == visible) {
      return false;
    }
    _isWindowVisible = visible;
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The overlay turns tickers off on a page an opaque route covers once
    // that route has finished moving in.
    final isPageActive =
        PageActivityScope.isActiveOf(context) &&
        TickerMode.valuesOf(context).enabled;
    final windowChanged = _syncWindowVisibility();
    if (_isPageActive == isPageActive && !windowChanged) {
      return;
    }
    _isPageActive = isPageActive;
    _syncPolling();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    final isForeground =
        isDesktopTargetPlatform || state == AppLifecycleState.resumed;
    if (_isForeground == isForeground) {
      return;
    }
    _isForeground = isForeground;
    _syncPolling();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _windowVisualSubscription?.close();
    _windowVisualSubscription = null;
    _isForeground = false;
    _isWindowVisible = false;
    stopPolling();
    super.dispose();
  }

  void startPolling() {
    if (!canPoll || _isPolling) {
      return;
    }
    _isPolling = true;
    final generation = ++_pollGeneration;
    if (pollOnStart) {
      unawaited(_runPoll(generation));
      return;
    }
    _schedulePoll(generation);
  }

  void stopPolling() {
    _isPolling = false;
    _pollGeneration++;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void restartPolling() {
    stopPolling();
    _syncPolling();
  }

  void _syncPolling() {
    if (canPoll) {
      startPolling();
    } else {
      stopPolling();
    }
  }

  bool _isCurrentPoll(int generation) =>
      canPoll && _isPolling && generation == _pollGeneration;

  void _schedulePoll(int generation) {
    _pollTimer = Timer(pollInterval, () {
      _pollTimer = null;
      if (_isCurrentPoll(generation)) {
        unawaited(_runPoll(generation));
      }
    });
  }

  Future<void> _runPoll(int generation) async {
    try {
      await poll(() => _isCurrentPoll(generation));
    } catch (error) {
      commonPrint.log(
        '$runtimeType poll error: $error',
        logLevel: LogLevel.warning,
      );
    } finally {
      if (_isCurrentPoll(generation)) {
        _schedulePoll(generation);
      }
    }
  }
}

typedef TickWidgetBuilder = Widget Function(BuildContext context, int tick);

class TickBuilder extends StatefulWidget {
  final Duration duration;
  final TickWidgetBuilder builder;

  const TickBuilder({super.key, required this.duration, required this.builder})
    : assert(duration > Duration.zero);

  @override
  State<TickBuilder> createState() => _TickBuilderState();
}

class _TickBuilderState extends State<TickBuilder>
    with WidgetsBindingObserver, ActivePollingMixin<TickBuilder> {
  int _tick = 0;

  @override
  Duration get pollInterval => widget.duration;

  @override
  bool get pollOnStart => false;

  @override
  Future<void> poll(PollGuard isCurrent) async {
    setState(() {
      _tick++;
    });
  }

  // Resuming restarts the interval, so a desktop window that loses focus more
  // often than that would otherwise never tick.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final couldPoll = canPoll;
    super.didChangeAppLifecycleState(state);
    if (!couldPoll && canPoll) {
      setState(() {
        _tick++;
      });
    }
  }

  @override
  void didUpdateWidget(covariant TickBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      restartPolling();
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _tick);
  }
}
