import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The selected Corner Rows layout: DIRECT has its own upper-left slot, while
/// all other names and speeds are derived from the core's connection events.
///
/// Corner Rows consumes the same [PortalVisualFocusScope] as the gateway:
/// foreground/resumed app, focused visible desktop window, active uncovered
/// dashboard, tickers enabled and reduced motion off. The scope's listenable
/// drives [\_syncMotion] — the one seam that starts/stops the 1s expiry timer
/// and the packet ticker — so both consumers pause and resume on exactly the
/// same condition. The ledger (`PortalFlowNotifier`) keeps recording events
/// while hidden; only drawing, expiry refresh and packet motion stop.
class PortalFilterCircuit extends ConsumerStatefulWidget {
  const PortalFilterCircuit({
    super.key,
    required this.subscriptionFilters,
    required this.child,
    this.clock = DateTime.now,
  });

  final List<String> subscriptionFilters;
  final Widget child;

  /// Test seam: the wall clock the rows age against.
  final DateTime Function() clock;

  @override
  ConsumerState<PortalFilterCircuit> createState() => _PortalFilterCircuitState();
}

/// The two sample points a live lane draws at [phase] seconds, moving from
/// [from] toward [to]. Empty when the rate is not positive: packets never
/// move on a stale track.
List<Offset> packetOffsets({
  required double phase,
  required int bytesPerSecond,
  required int index,
  required Offset from,
  required Offset to,
}) {
  if (bytesPerSecond <= 0) return const [];
  final distance = (to - from).distance;
  if (distance < 1) return const [];
  return [
    for (var packet = 0; packet < 2; packet++)
      Offset.lerp(
        from,
        to,
        (phase * (0.6 + bytesPerSecond.clamp(0, 65536) / 65536) +
                packet * 0.5 +
                index * 0.13) %
            1,
      )!,
  ];
}

class _PortalFilterCircuitState extends ConsumerState<PortalFilterCircuit>
    with SingleTickerProviderStateMixin {
  final _phase = ValueNotifier<double>(0);
  Ticker? _ticker;
  Timer? _refresh;
  bool _packetsActive = false;
  ValueListenable<bool>? _focusListenable;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      _phase.value = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The scope's notifier is the one gate: a hidden app produces no frames,
    // so the timer and ticker follow it synchronously instead of waiting for
    // a rebuild. `isActiveOf` registers the inherited dependency that keeps
    // this widget in step with route/ticker/page changes.
    PortalVisualFocusScope.isActiveOf(context);
    final listenable = PortalVisualFocusScope.activeListenableOf(context);
    if (!identical(listenable, _focusListenable)) {
      _focusListenable?.removeListener(_syncMotion);
      _focusListenable = listenable;
      _focusListenable?.addListener(_syncMotion);
    }
    _syncMotion(refreshNow: false);
  }

  /// The one seam keyed off the shared scope: timer lifecycle and ticker
  /// start/stop move together with the scope's gate.
  void _syncMotion({bool refreshNow = true}) {
    if (!mounted) return;
    final active = _focusListenable?.value ?? false;
    if (active && _refresh == null) {
      // The one-second view update expires old rows and clears stale speeds.
      // No timer runs while the scope gate is closed.
      _refresh = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!(_focusListenable?.value ?? false)) return;
        setState(() {});
      });
      // Reopen on the current clock at once: a row that expired while the
      // gate was closed must leave on the first frame, not one timer tick
      // later.
      if (refreshNow) setState(() {});
      // A focused dashboard is also the moment to re-baseline connections the
      // core announced while the event feed was inactive; seeding never
      // invents movement and the notifier throttles the snapshot itself.
      unawaited(ref.read(portalFlowProvider.notifier).syncBaselines());
    } else if (!active) {
      _refresh?.cancel();
      _refresh = null;
    }
    if (active && _packetsActive) {
      if (_ticker?.isActive == false) _ticker?.start();
    } else {
      _ticker?.stop();
    }
  }

  @override
  void dispose() {
    _focusListenable?.removeListener(_syncMotion);
    _refresh?.cancel();
    _ticker?.dispose();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(portalFlowProvider);
    final flows = ref.read(portalFlowProvider.notifier)
        .visible(widget.subscriptionFilters, widget.clock());
    final moving = flows.any((flow) => flow.active);
    if (moving != _packetsActive) {
      _packetsActive = moving;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncMotion();
      });
    }
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final cardWidth = ((width - 196) / 2).clamp(72.0, 146.0);
      const height = 208.0;
      final directAndLeft = flows.take(4).toList();
      final right = flows.skip(4).take(4).toList();
      Widget card(PortalFilterFlow flow, int index, bool left) {
        final color = _laneColor(index);
        final rate = flow.reserved
            ? '—'
            : '${(flow.bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
        return Positioned(
          left: left ? 4 : null,
          right: left ? null : 4,
          top: 5.0 + (index % 4) * 47.0,
          width: cardWidth,
          child: Tooltip(
            message: flow.name,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF101722),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: flow.reserved
                    ? const Color(0xFF58616D) : color.withValues(alpha: 0.65)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(flow.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: flow.reserved
                          ? const Color(0xFFADB4BD) : Colors.white,
                          fontWeight: FontWeight.w600, fontSize: 11)),
                  Text(rate, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: flow.active ? color
                          : const Color(0xFF88929F), fontSize: 10)),
                ],
              ),
            ),
          ),
        );
      }
      return SizedBox(
        height: height,
        width: width,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(child: CustomPaint(painter: _CircuitPainter(
            flows: flows, width: width, cardWidth: cardWidth, phase: _phase,
          ))),
          for (final (index, flow) in directAndLeft.indexed) card(flow, index, true),
          for (final (index, flow) in right.indexed) card(flow, index + 4, false),
          Align(alignment: Alignment.topCenter, child: widget.child),
        ]),
      );
    });
  }
}

Color _laneColor(int index) => const [
  Color(0xFF00F5A0), Color(0xFFFF687A), Color(0xFFFFAA58),
  Color(0xFFFFD166), Color(0xFF47E4E2), Color(0xFF9CD96D),
  Color(0xFFFF8973), Color(0xFF55D6B0),
][index % 8];

class _CircuitPainter extends CustomPainter {
  _CircuitPainter({
    required this.flows,
    required this.width,
    required this.cardWidth,
    required this.phase,
  }) : super(repaint: phase);

  final List<PortalFilterFlow> flows;
  final double width;
  final double cardWidth;
  final ValueNotifier<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = width / 2;
    const cy = 84.0;
    for (final (index, flow) in flows.indexed) {
      if (flow.reserved) continue;
      final left = index < 4;
      final lane = index % 4;
      final y = 24.0 + lane * 47;
      final sign = left ? -1.0 : 1.0;
      final edge = left ? 4.0 + cardWidth : width - cardWidth - 4.0;
      final dx = (y - cy).clamp(-76.0, 76.0);
      final hit = cx + sign * math.sqrt(84 * 84 - dx * dx);
      final path = Path()
        ..moveTo(edge, y)
        ..lineTo(cx + sign * (84 + 12), y)
        ..lineTo(hit, y);
      final color = _laneColor(index);
      canvas.drawPath(path, Paint()
        ..color = color.withValues(alpha: flow.active ? 0.75 : 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = index == 0 ? 3.2 : 1.8);
      if (!flow.active) continue;
      for (final p in packetOffsets(
        phase: phase.value,
        bytesPerSecond: flow.bytesPerSecond,
        index: index,
        from: Offset(edge, y),
        to: Offset(hit, y),
      )) {
        canvas.drawCircle(p, index == 0 ? 3.2 : 2.4,
            Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_CircuitPainter old) =>
      old.width != width || old.cardWidth != cardWidth || old.flows != flows;
}
