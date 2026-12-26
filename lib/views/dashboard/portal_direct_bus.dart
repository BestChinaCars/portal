import 'dart:math' as math;

import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/ui/portal_palette.dart';
import 'package:fl_clash/views/dashboard/portal_stage.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Test-only counters for the energy contract: a hidden or minimized window
/// must not keep building, measuring or painting the bus on traffic. The
/// increments live inside asserts, so release builds compile them out.
@visibleForTesting
class PortalDirectBusProbe {
  int builds = 0;
  int measures = 0;
  int paints = 0;

  void reset() {
    builds = 0;
    measures = 0;
    paints = 0;
  }
}

/// The process-wide [PortalDirectBusProbe] the widget test reads.
@visibleForTesting
final portalDirectBusProbe = PortalDirectBusProbe();

/// One card-to-screen-edge trace. Wires are visual only.
class PortalSideBusLane {
  const PortalSideBusLane({
    required this.slot,
    required this.hubRect,
    required this.railX,
    required this.cardCenter,
    required this.path,
  });
  final PortalCardSlot slot;
  // Retained as measured anchors for consumers; neither button is a wire target.
  final Rect hubRect;
  final double railX;
  final Offset cardCenter;

  /// Ordinary: card side to screen edge. DIRECT: bottom, down, then right.
  final List<Offset> path;
}

/// Geometry in the full hero viewport, measured from the real render boxes.
/// Each card gets an independent trace; no common spine is drawn.
class PortalDirectBusGeometry {
  PortalDirectBusGeometry({
    required this.overlayWidth,
    required this.overlayHeight,
    required this.width,
    required this.circuitLeft,
    required this.circuitTop,
    required this.circuitBottom,
    required this.settingsRect,
    required this.appsRect,
    required this.connectionsRect,
    required this.subscriptionsRect,
    required List<PortalFilterFlow> flows,
    this.space = false,
  }) : flows = List.of(flows);

  final double overlayWidth;
  final double overlayHeight;
  final double width;
  final double circuitLeft;
  final double circuitTop;
  final double circuitBottom;
  final Rect settingsRect;
  final Rect appsRect;
  final Rect connectionsRect;
  final Rect subscriptionsRect;
  final List<PortalFilterFlow> flows;

  final bool space;
  PortalCircuitLayout get layout =>
      PortalCircuitLayout(width: width, flows: flows, space: space);
  List<PortalCardSlot> get visibleSlots => [
    for (final slot in layout.slots)
      if (circuitTop + slot.rect.bottom > 0 &&
          circuitTop + slot.rect.top < overlayHeight)
        slot,
  ];

  List<PortalSideBusLane> _lanes(bool right) => [
    for (final slot in visibleSlots)
      if ((slot.rect.center.dx > width / 2) == right) _lane(slot, right),
  ];

  PortalSideBusLane _lane(PortalCardSlot slot, bool right) {
    final card = slot.direct
        ? Offset(
            circuitLeft + slot.rect.center.dx,
            circuitTop + slot.rect.bottom,
          )
        : Offset(
            circuitLeft + (right ? slot.rect.right : slot.rect.left),
            circuitTop + slot.rect.center.dy,
          );
    final edge = right ? overlayWidth : 0.0;
    final path = slot.direct
        ? [card, Offset(card.dx, card.dy + 8), Offset(edge, card.dy + 8)]
        : [card, Offset(edge, card.dy)];
    return PortalSideBusLane(
      slot: slot,
      hubRect: right ? subscriptionsRect : settingsRect,
      railX: edge,
      cardCenter: card,
      path: path,
    );
  }

  List<PortalSideBusLane> get leftLanes => _lanes(false);
  List<PortalSideBusLane> get rightLanes => _lanes(true);
  bool get hasCards => leftLanes.isNotEmpty || rightLanes.isNotEmpty;

  List<Offset> get settingsToApps => const [];
  List<Offset> get subscriptionsToConnections => const [];
}

/// A canvas path through a polyline with small fillets at the bends.
Path polylinePath(List<Offset> points, {double cornerRadius = 4}) {
  // Rounded design: every bend is a small fillet instead of a hard angle.
  final path = Path();
  if (points.isEmpty) return path;
  path.moveTo(points.first.dx, points.first.dy);
  for (var i = 1; i < points.length - 1; i++) {
    final prev = points[i - 1];
    final corner = points[i];
    final next = points[i + 1];
    final inVec = corner - prev;
    final outVec = next - corner;
    final inLen = inVec.distance;
    final outLen = outVec.distance;
    if (inLen == 0 || outLen == 0) {
      path.lineTo(corner.dx, corner.dy);
      continue;
    }
    final r = math.min(cornerRadius, math.min(inLen, outLen) / 2);
    final enter = corner - inVec / inLen * r;
    final exit = corner + outVec / outLen * r;
    path.lineTo(enter.dx, enter.dy);
    path.quadraticBezierTo(corner.dx, corner.dy, exit.dx, exit.dy);
  }
  path.lineTo(points.last.dx, points.last.dy);
  return path;
}

/// Card-first paths carry downloads to the wall; uploads reverse to Portal.
List<Offset> busTrackPoints(List<Offset> path, PortalFilterFlow flow) =>
    flow.downloadBytesPerSecond > flow.uploadBytesPerSecond
    ? path
    : path.reversed.toList();

List<Offset> busPackets({
  required double phase,
  required int bytesPerSecond,
  required int index,
  required PortalSideBusLane lane,
}) => pathPackets(
  phase: phase,
  bytesPerSecond: bytesPerSecond,
  index: index,
  points: busTrackPoints(lane.path, lane.slot.flow),
);

/// Noninteractive overlay for both side buses. It shares the dashboard's
/// visual focus gate and never adds its own periodic timer.
class PortalDirectBusOverlay extends ConsumerStatefulWidget {
  const PortalDirectBusOverlay({
    super.key,
    required this.child,
    required this.settingsKey,
    required this.appsKey,
    required this.connectionsKey,
    required this.subscriptionsKey,
    required this.circuitKey,
    required this.subscriptionFilters,
    this.onBlankTap,
    this.onBlankTapUp,
    this.clock = DateTime.now,
  });

  final Widget child;

  final GlobalKey settingsKey;
  final GlobalKey appsKey;
  final GlobalKey connectionsKey;
  final GlobalKey subscriptionsKey;

  /// The circuit whose visible cards plug into the two side buses.
  final GlobalKey circuitKey;

  /// Clears the strip's visual filter focus when the owner taps anywhere
  /// blank on the page; sits below every control, so interactive widgets
  /// always win the gesture.
  final VoidCallback? onBlankTap;

  /// Like [onBlankTap], but receives the tap's global position so the page
  /// can tell a corner-card tap apart from blank space (the cards have no
  /// tap handler of their own; their taps must not clear the visual focus).
  final void Function(TapUpDetails details)? onBlankTapUp;

  /// The same filter names the circuit receives.
  final List<String> subscriptionFilters;

  /// Test seam: the wall clock the rows age against.
  final DateTime Function() clock;

  @override
  ConsumerState<PortalDirectBusOverlay> createState() =>
      _PortalDirectBusOverlayState();
}

class _PortalDirectBusOverlayState extends ConsumerState<PortalDirectBusOverlay>
    with SingleTickerProviderStateMixin {
  final _phase = ValueNotifier<double>(0);
  // [Ticker.stop] forgets its elapsed time: the next start begins again at
  // zero. Fold each finished run's final reading into [_frozenPhase] so a
  // paused gate resumes from the phase it stopped on, and keep the current
  // run's raw elapsed in [_runPhase] so time spent stopped never reaches
  // the packet phase.
  double _frozenPhase = 0;
  double _runPhase = 0;
  Ticker? _ticker;
  bool _packetsActive = false;
  bool _gateOpen = false;
  ValueListenable<bool>? _focusListenable;
  _DirectBusFrame? _frame;
  PortalDirectBusGeometry? _geometry;

  /// The last active flows snapshot and its geometry. While the gate is
  /// closed the painter keeps drawing exactly this cached scene, with the
  /// packet phase frozen, and traffic events are not observed at all.
  List<PortalFilterFlow>? _sceneFlows;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      final runPhase = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
      _runPhase = runPhase;
      _phase.value = _frozenPhase + runPhase;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The same shared gate as the gateway and the circuit: the scope's
    // listenable starts/stops the packet ticker, so the overlay never runs
    // while the dashboard is hidden, blurred or covered.
    PortalVisualFocusScope.isActiveOf(context);
    final listenable = PortalVisualFocusScope.activeListenableOf(context);
    if (!identical(listenable, _focusListenable)) {
      _focusListenable?.removeListener(_onGateChanged);
      _focusListenable = listenable;
      _focusListenable?.addListener(_onGateChanged);
    }
    _onGateChanged();
  }

  bool get _isGateOpen => _gateOpen && (_focusListenable?.value ?? false);

  /// Scope gate transitions: closing stops the ticker at once; opening
  /// defers the start past the rebuild that reads the latest flows, so an
  /// idle or slowed flow cannot briefly revive stale packets.
  void _onGateChanged() {
    final open = _focusListenable?.value ?? false;
    if (!open) {
      _gateOpen = false;
      _stopTicker();
      return;
    }
    if (_gateOpen) return;
    _gateOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncTicker();
    });
  }

  void _syncTicker() {
    if (!mounted) return;
    final active = _isGateOpen && _packetsActive;
    if (active) {
      if (_ticker?.isActive == false) _ticker?.start();
    } else {
      _stopTicker();
    }
  }

  /// Stops the packet clock while banking the phase it reached, so the next
  /// start continues from there instead of resetting the packets to zero.
  void _stopTicker() {
    final ticker = _ticker;
    if (ticker == null) return;
    ticker.stop();
    _frozenPhase += _runPhase;
    _runPhase = 0;
  }

  @override
  void dispose() {
    _focusListenable?.removeListener(_onGateChanged);
    _ticker?.dispose();
    _phase.dispose();
    super.dispose();
  }

  void _scheduleMeasure(List<PortalFilterFlow> flows, bool space) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The screen may have become hidden between the build and this
      // callback: a hidden window must not measure or rebuild.
      if (!mounted ||
          !(PortalVisualFocusScope.dataListenableOf(context)?.value ?? false)) {
        return;
      }
      final next = _measure(flows);
      if (next == _frame && (_geometry?.space ?? space) == space) return;
      setState(() {
        _frame = next;
        _geometry = next == null
            ? null
            : PortalDirectBusGeometry(
                width: next.width,
                space: space,
                overlayWidth: next.overlayWidth,
                overlayHeight: next.overlayHeight,
                settingsRect: next.settingsRect,
                appsRect: next.appsRect,
                connectionsRect: next.connectionsRect,
                subscriptionsRect: next.subscriptionsRect,
                circuitLeft: next.circuitLeft,
                circuitTop: next.circuitTop,
                circuitBottom: next.circuitBottom,
                flows: next.flows,
              );
      });
    });
  }

  _DirectBusFrame? _measure(List<PortalFilterFlow> flows) {
    assert(() {
      portalDirectBusProbe.measures++;
      return true;
    }());
    final overlayBox = context.findRenderObject() as RenderBox?;
    final settingsBox =
        widget.settingsKey.currentContext?.findRenderObject() as RenderBox?;
    final appsBox =
        widget.appsKey.currentContext?.findRenderObject() as RenderBox?;
    final connectionsBox =
        widget.connectionsKey.currentContext?.findRenderObject() as RenderBox?;
    final subscriptionsBox =
        widget.subscriptionsKey.currentContext?.findRenderObject()
            as RenderBox?;
    final circuitBox =
        widget.circuitKey.currentContext?.findRenderObject() as RenderBox?;
    final buttons = [settingsBox, appsBox, connectionsBox, subscriptionsBox];
    if (overlayBox == null ||
        circuitBox == null ||
        !overlayBox.attached ||
        !circuitBox.attached ||
        buttons.any((box) => box == null || !box.attached)) {
      return null;
    }
    Offset local(RenderBox box, Offset point) =>
        overlayBox.globalToLocal(box.localToGlobal(point));
    Rect rect(RenderBox box) => local(box, Offset.zero) & box.size;
    final circuitTopLeft = local(circuitBox, Offset.zero);
    return _DirectBusFrame(
      overlayWidth: overlayBox.size.width,
      overlayHeight: overlayBox.size.height,
      width: circuitBox.size.width,
      settingsRect: rect(settingsBox!),
      appsRect: rect(appsBox!),
      connectionsRect: rect(connectionsBox!),
      subscriptionsRect: rect(subscriptionsBox!),
      circuitLeft: circuitTopLeft.dx,
      circuitTop: circuitTopLeft.dy,
      circuitBottom: circuitTopLeft.dy + circuitBox.size.height,
      flows: flows,
    );
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      portalDirectBusProbe.builds++;
      return true;
    }());
    // Keep the animation-eligibility dependency registered; data visibility
    // below is separate so reduced motion still follows fresh rates and
    // geometry while the packet ticker stays stopped.
    PortalVisualFocusScope.isActiveOf(context);
    // Re-measure when the visible viewport itself changes size.
    MediaQuery.sizeOf(context);
    final dataVisible = PortalVisualFocusScope.dataVisibleOf(context);
    final space = PortalSpaceScope.of(context);
    final List<PortalFilterFlow> flows;
    if (dataVisible) {
      ref.watch(portalFlowProvider);
      // The circuit's one-second gate-driven refresh: the overlay follows it,
      // so stale DIRECT rates expire here on the same cadence and the packet
      // ticker stops when the flow goes idle — without a timer of its own.
      ref.watch(portalRowsRefreshProvider);
      flows = ref
          .read(portalFlowProvider.notifier)
          .visible(widget.subscriptionFilters, widget.clock());
      _sceneFlows = flows;
      final moving = flows.any((flow) => flow.active);
      if (moving != _packetsActive) {
        _packetsActive = moving;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncTicker();
        });
      }
      _scheduleMeasure(flows, space);
    } else {
      // Hidden, blurred, covered or minimized: do not watch traffic, do not
      // measure or rebuild; paint the cached last visible scene statically.
      flows = _sceneFlows ?? const <PortalFilterFlow>[];
    }
    final geometry = _geometry;
    // Blank taps clear the visual focus: the translucent detector wraps the
    // content, so every interactive widget deeper in the tree (buttons,
    // chips, cards, the strip's own gestures) wins the gesture arena first;
    // only taps nothing else claims reach it.
    final hasBlankTap =
        widget.onBlankTap != null || widget.onBlankTapUp != null;
    final child = !hasBlankTap
        ? widget.child
        : GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onBlankTapUp == null ? widget.onBlankTap : null,
            onTapUp: widget.onBlankTapUp,
            child: widget.child,
          );
    return Stack(
      children: [
        NotificationListener<ScrollUpdateNotification>(
          onNotification: (_) {
            // In the narrow dashboard the anchors scroll beneath this fixed
            // overlay without rebuilding it. Re-measure after that frame.
            _scheduleMeasure(_sceneFlows ?? const <PortalFilterFlow>[], space);
            return false;
          },
          child: child,
        ),
        if (geometry != null && geometry.hasCards)
          Positioned.fill(
            child: RepaintBoundary(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: PortalDirectBusPainter(
                    geometry: geometry,
                    flows: flows,
                    phase: _phase,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The measured frame behind one [PortalDirectBusGeometry]; value-equal so
/// a rebuilt identical layout does not repaint the overlay state.
class _DirectBusFrame {
  const _DirectBusFrame({
    required this.overlayWidth,
    required this.overlayHeight,
    required this.width,
    required this.settingsRect,
    required this.appsRect,
    required this.connectionsRect,
    required this.subscriptionsRect,
    required this.circuitLeft,
    required this.circuitTop,
    required this.circuitBottom,
    required this.flows,
  });
  final double overlayWidth;
  final double overlayHeight;
  final double width;
  final Rect settingsRect;
  final Rect appsRect;
  final Rect connectionsRect;
  final Rect subscriptionsRect;
  final double circuitLeft;
  final double circuitTop;
  final double circuitBottom;
  final List<PortalFilterFlow> flows;

  @override
  bool operator ==(Object other) =>
      other is _DirectBusFrame &&
      other.overlayWidth == overlayWidth &&
      other.overlayHeight == overlayHeight &&
      other.width == width &&
      other.settingsRect == settingsRect &&
      other.appsRect == appsRect &&
      other.connectionsRect == connectionsRect &&
      other.subscriptionsRect == subscriptionsRect &&
      other.circuitLeft == circuitLeft &&
      other.circuitTop == circuitTop &&
      other.circuitBottom == circuitBottom &&
      _sameFlows(other.flows, flows);

  static bool _sameFlows(List<PortalFilterFlow> a, List<PortalFilterFlow> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.name != y.name ||
          x.bytesPerSecond != y.bytesPerSecond ||
          x.uploadBytesPerSecond != y.uploadBytesPerSecond ||
          x.downloadBytesPerSecond != y.downloadBytesPerSecond ||
          x.active != y.active ||
          x.reserved != y.reserved ||
          x.target != y.target ||
          x.countryCode != y.countryCode) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    overlayWidth,
    overlayHeight,
    width,
    settingsRect,
    appsRect,
    connectionsRect,
    subscriptionsRect,
    circuitLeft,
    circuitTop,
    circuitBottom,
    flows.length,
  );
}

/// Draws independent card-to-screen-edge traces. The parent [IgnorePointer]
/// keeps all existing card and button gestures intact.
class PortalDirectBusPainter extends CustomPainter {
  PortalDirectBusPainter({
    required this.geometry,
    required this.flows,
    required this.phase,
  }) : super(repaint: phase);
  final PortalDirectBusGeometry geometry;
  final List<PortalFilterFlow> flows;
  final ValueListenable<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    assert(() {
      portalDirectBusProbe.paints++;
      return true;
    }());
    final colorByIndex = {
      for (final (index, flow) in flows.indexed) flow.name: index,
    };
    Paint stroke(Color color, double alpha, double width) => Paint()
      ..color = color.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;
    for (final lane in [...geometry.leftLanes, ...geometry.rightLanes]) {
      final flow = lane.slot.flow;
      final color = flow.reserved
          ? (geometry.space ? PortalPalette.lavender : const Color(0xFF58616D))
          : laneColor(colorByIndex[flow.name] ?? 0, space: geometry.space);
      canvas.drawPath(
        polylinePath(lane.path),
        stroke(color, flow.active ? 0.85 : 0.48, geometry.space ? 2 : 1.4),
      );
      if (!flow.reserved && flow.active) {
        for (final packet in busPackets(
          phase: phase.value,
          bytesPerSecond: flow.bytesPerSecond,
          index: colorByIndex[flow.name] ?? 0,
          lane: lane,
        )) {
          if (geometry.space) {
            paintPortalPacket(canvas, packet, color);
          } else {
            canvas.drawCircle(packet, 2, Paint()..color = color);
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(PortalDirectBusPainter old) =>
      old.geometry != geometry || old.flows != flows;
}
