import 'dart:async';

import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

mixin ProbeStartHold<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  // A start's own probes often fail; the route epoch it moves asks again.
  static const _duration = Duration(seconds: 5);

  Timer? _hold;
  ValueListenable<bool>? _gate;
  bool _gateOpen = true;

  ProbePhase shownPhase(ProbeEntry<Object?> entry) =>
      _hold != null && entry.phase == ProbePhase.failed
      ? ProbePhase.probing
      : entry.phase;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      routeTrackerProvider.select((state) => state.proxied),
      (_, proxied) {
        if (!_gateOpen) return;
        _rearm(proxied);
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final gate = PortalVisualFocusScope.activeListenableOf(context);
    if (!identical(gate, _gate)) {
      _gate?.removeListener(_onGateChanged);
      _gate = gate;
      _gate?.addListener(_onGateChanged);
    }
    _gateOpen = gate?.value ?? true;
  }

  void _onGateChanged() {
    final open = _gate?.value ?? true;
    if (open == _gateOpen) return;
    _gateOpen = open;
    if (!mounted) return;
    if (!open) {
      _hold?.cancel();
      _hold = null;
      return;
    }
    // Rehydrate the latest proxied state on return instead of replaying
    // hidden-time route events.
    _rearm(ref.read(routeTrackerProvider).proxied);
  }

  @override
  void dispose() {
    _gate?.removeListener(_onGateChanged);
    _hold?.cancel();
    super.dispose();
  }

  void _rearm(bool proxied) {
    if (!_gateOpen) return;
    _hold?.cancel();
    if (!mounted) return;
    setState(() {
      _hold = proxied
          ? Timer(_duration, () {
              if (mounted && _gateOpen) setState(() => _hold = null);
            })
          : null;
    });
  }
}
