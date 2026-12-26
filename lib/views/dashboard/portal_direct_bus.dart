import 'dart:math' as math;

import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'portal_filter_circuit.dart' show pathPackets, cubicPolyline;

/// Which long horizontal edge of a direct card its link leaves from.
enum PortalCardEdge { top, bottom }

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

/// Immutable geometry for the DIRECT serial bus and the hub's outgoing
/// channel, in the overlay's own coordinate space (the whole visible hero
/// body: y == 0 is the top edge of the interface).
///
/// The layout the owner chose: the named DIRECT cards plug into one common
/// rail that runs down their right side; each card's link leaves the exact
/// centre of its long bottom horizontal edge (never the short right edge),
/// bends softly and joins the rail. The rail's single branch enters the
/// header hub button at the exact centre of its bottom edge; a separate
/// outgoing channel leaves the button's left side, runs left, turns through
/// a softened corner and rises straight up until it exits the top edge of
/// the visible interface. Every elbow is a rounded fillet so the bus reads
/// like the curved PCB traces of the circuit. Nothing here ever touches the
/// portal disc.
class PortalDirectBusGeometry {
  PortalDirectBusGeometry({
    required this.width,
    required this.hubRect,
    required this.circuitLeft,
    required this.circuitTop,
    required List<PortalFilterFlow> flows,
    this.titleRight,
    this.circuitBottom,
  }) : flows = List.of(flows);

  /// The nominal horizontal run of the outgoing channel.
  static const outletNominalRun = 12.0;

  /// Minimum gap kept between the outgoing rise and the measured title text.
  static const outletTitleClearance = 8.0;

  /// How far below the hub's bottom edge the branch level sits.
  static const branchDrop = 4.0;

  /// Gap between the circuit's right edge and the bus rail.
  static const busClearance = 2.0;

  /// The long horizontal edge every direct card's link attaches to. Public so
  /// the circuit's exit LEDs sit beside the exact same anchor.
  static const directCardLinkEdge = PortalCardEdge.bottom;

  /// Radius of the softened fillet at every bus and outlet corner. Each
  /// corner clamps it to half of its adjacent straight runs, so the short
  /// 4 px inlet stays exact at both end points.
  static const cornerRadius = 10.0;

  /// How far a card link leaves its bottom edge straight down (perpendicular
  /// to the edge) before the soft bend toward the rail starts.
  static const stubLead = 1.5;

  /// Total drop from the card's bottom edge to the rail join: half of the
  /// 6 px gap between stacked rows (rowPitch 42 - cardHeight 36).
  static const stubDrop = 3.0;

  /// Flattening steps for one softened corner or one card-link bend.
  static const curveSteps = 12;

  /// The circuit's width (the cards' local x space).
  final double width;

  /// The hub button's rect, overlay coordinates.
  final Rect hubRect;

  /// The circuit widget's top-left, overlay coordinates.
  final double circuitLeft;
  final double circuitTop;

  /// The same flows the circuit receives.
  final List<PortalFilterFlow> flows;

  /// Measured right edge of the header title's text, overlay coordinates.
  /// Null when the title cannot be measured.
  final double? titleRight;

  /// Lowest allowed bus y (the circuit's bottom edge), overlay coordinates.
  final double? circuitBottom;

  PortalCircuitLayout get layout =>
      PortalCircuitLayout(width: width, flows: flows);

  List<PortalCardSlot> get directSlots =>
      [for (final slot in layout.slots) if (slot.direct) slot];

  /// True when at least one named DIRECT card is on screen: the painter has
  /// a lane to draw.
  bool get hasDirectLane => directSlots.isNotEmpty;

  /// The rail's x, overlay coordinates: right of the direct column.
  double get busX => circuitLeft + width - busClearance;

  /// The branch level: just under the hub, above the circuit and the disc.
  double get yBranch => hubRect.bottom + branchDrop;

  /// Inlet: the hub's exact bottom-centre, down to the branch level.
  Offset get inletFrom => Offset(hubRect.center.dx, hubRect.bottom);
  Offset get inletTo => Offset(hubRect.center.dx, yBranch);

  /// Branch: the rail's single tap into the hub, horizontal.
  Offset get branchFrom => Offset(busX, yBranch);
  Offset get branchTo => inletTo;

  /// The rail: from the branch level down to the lowest direct card link.
  Offset get busFrom => branchFrom;
  Offset get busTo => Offset(busX, busBottomY);

  double get busBottomY {
    var bottom = yBranch;
    for (final slot in connectedSlots) {
      final y = railJoinY(slot);
      if (y > bottom) bottom = y;
    }
    final floor = circuitBottom ?? double.infinity;
    return math.min(bottom, floor);
  }

  /// Cards scrolled above the branch level disconnect instead of crossing
  /// the header.
  bool connects(PortalCardSlot slot) =>
      circuitTop + slot.rect.center.dy >= yBranch;

  /// The direct slots whose links still run into the rail.
  List<PortalCardSlot> get connectedSlots => [
    for (final slot in directSlots)
      if (connects(slot)) slot,
  ];

  /// Where this card's link meets the rail: half-way into the gap under its
  /// bottom edge, clamped to the circuit's bottom floor.
  double railJoinY(PortalCardSlot slot) {
    final floor = circuitBottom ?? double.infinity;
    return math.min(circuitTop + slot.rect.bottom + stubDrop, floor);
  }

  /// The exact link anchor on the card: the centre of the long horizontal
  /// edge ([directCardLinkEdge]). For the bottom edge that is
  /// `(circuitLeft + rect.center.dx, circuitTop + rect.bottom)`.
  Offset stubStart(PortalCardSlot slot) => Offset(
    circuitLeft + slot.rect.center.dx,
    circuitTop +
        (directCardLinkEdge == PortalCardEdge.bottom
            ? slot.rect.bottom
            : slot.rect.top),
  );

  /// The rail point this card's link joins.
  Offset stubJoin(PortalCardSlot slot) => Offset(busX, railJoinY(slot));

  /// One card link as a flattened polyline: a short straight lead leaving
  /// the long horizontal edge perpendicular to it, then a soft bend arriving
  /// horizontally at the rail. No 90-degree vertex exists on the path.
  List<Offset> stubPath(PortalCardSlot slot) {
    final from = stubStart(slot);
    final to = stubJoin(slot);
    const down = directCardLinkEdge == PortalCardEdge.bottom ? 1.0 : -1.0;
    final drop = (to.dy - from.dy).abs();
    final lead = math.min(stubLead, drop);
    final leadEnd = from + Offset(0, down * lead);
    final bend = drop - lead;
    if (bend <= 0.05) return [from, to];
    final control1 = leadEnd + Offset(0, down * bend);
    final control2 = to - Offset(math.min(stubDrop, (to.dx - from.dx).abs()), 0);
    final curve = cubicPolyline(
      [leadEnd, control1, control2, to],
      steps: curveSteps,
    );
    return [from, ...curve];
  }

  /// Each connected card's link, paired with its own slot.
  List<(PortalCardSlot, List<Offset>)> get stubLanes => [
    for (final slot in connectedSlots) (slot, stubPath(slot)),
  ];

  /// Each connected card's link path, in slot order.
  List<List<Offset>> get stubPaths => [
    for (final slot in connectedSlots) stubPath(slot),
  ];

  /// Each connected card's link end points: the exact horizontal-edge
  /// centre on the card and the join on the rail.
  List<(Offset, Offset)> get stubs => [
    for (final slot in connectedSlots) (stubStart(slot), stubJoin(slot)),
  ];

  /// The rail chain: from the lowest card join up the rail, across the
  /// branch and into the hub's exact bottom-centre.
  List<Offset> get railChain => [busTo, busFrom, branchTo, inletFrom];

  /// The softened rail chain.
  List<Offset> get busPath => roundedPolyline(
    railChain,
    radius: cornerRadius,
  );

  /// The outgoing channel: left side of the hub, horizontal run, one softened
  /// corner, then straight up to the visible interface's top edge.
  List<Offset> get outletPath => roundedPolyline(
    [outletFrom, outletElbow, outletTop],
    radius: cornerRadius,
  );

  /// The outgoing channel: left side of the hub, horizontal run, one softened
  /// corner, then straight up to the visible interface's top edge.
  double get outletRun {
    final title = titleRight;
    if (title == null) return outletNominalRun;
    final clearance = hubRect.left - title - outletTitleClearance;
    if (clearance >= outletNominalRun) return outletNominalRun;
    if (clearance > 2) return clearance;
    // The title fills its band: no leftward run can clear the glyphs.
    return outletNominalRun;
  }

  Offset get outletFrom => Offset(hubRect.left, hubRect.center.dy);
  Offset get outletElbow => Offset(hubRect.left - outletRun, hubRect.center.dy);
  Offset get outletTop => Offset(hubRect.left - outletRun, 0);

  Offset get portalCenter => Offset(
    circuitLeft + width / 2,
    circuitTop + PortalCircuitLayout.portalCenterYDefault,
  );
  double get portalRadius => PortalCircuitLayout.portalRadius;
}

/// Softens every interior corner of [points] into a cubic fillet of up to
/// [radius], clamped to half of each adjacent straight run. Returns the
/// flattened polyline: the first and last points stay exact, straight runs
/// stay straight and no vertex turns by a sharp right angle.
List<Offset> roundedPolyline(
  List<Offset> points, {
  double radius = PortalDirectBusGeometry.cornerRadius,
  int steps = PortalDirectBusGeometry.curveSteps,
}) {
  if (points.length < 3 || radius <= 0) return List.of(points);
  final result = <Offset>[points.first];
  for (var i = 1; i < points.length - 1; i++) {
    final corner = points[i];
    final incoming = corner - points[i - 1];
    final outgoing = points[i + 1] - corner;
    final incomingLength = incoming.distance;
    final outgoingLength = outgoing.distance;
    if (incomingLength < 0.001 || outgoingLength < 0.001) {
      result.add(corner);
      continue;
    }
    final r = math.min(
      radius,
      math.min(incomingLength / 2, outgoingLength / 2),
    );
    if (r <= 0.001) {
      result.add(corner);
      continue;
    }
    final inDir = incoming / incomingLength;
    final outDir = outgoing / outgoingLength;
    final entry = corner - inDir * r;
    final exit = corner + outDir * r;
    final kappa = r * 0.5522847498307936;
    final c1 = entry + inDir * kappa;
    final c2 = exit - outDir * kappa;
    result.add(entry);
    for (var step = 1; step <= steps; step++) {
      result.add(_cubicAt(entry, c1, c2, exit, step / steps));
    }
  }
  result.add(points.last);
  return result;
}

Offset _cubicAt(Offset p0, Offset p1, Offset p2, Offset p3, double t) {
  final u = 1 - t;
  return Offset(
    u * u * u * p0.dx +
        3 * u * u * t * p1.dx +
        3 * u * t * t * p2.dx +
        t * t * t * p3.dx,
    u * u * u * p0.dy +
        3 * u * u * t * p1.dy +
        3 * u * t * t * p2.dy +
        t * t * t * p3.dy,
  );
}

/// A canvas path through a flattened polyline.
Path polylinePath(List<Offset> points) {
  final path = Path();
  if (points.isEmpty) return path;
  path.moveTo(points.first.dx, points.first.dy);
  for (var i = 1; i < points.length; i++) {
    path.lineTo(points[i].dx, points[i].dy);
  }
  return path;
}

/// A header-level painter for the DIRECT serial bus and the hub's outgoing
/// channel, mounted over the whole visible hero body.
///
/// The Stack the overlay builds puts the painter above the page (so the bus
/// and cable are visible over the portal and the cards) inside an
/// [IgnorePointer], so nothing it draws can ever intercept a tap. The bus
/// enters the header hub button at the exact centre of its bottom edge; the
/// outgoing channel leaves the button's left side, rounds one softened
/// corner and exits through the top edge of the visible interface. Nothing
/// crosses the portal disc or the title.
///
/// Geometry is measured from the live render boxes of the hub, the circuit
/// and the title on every active build plus a post-frame pass, so it follows
/// resizes and scrolls. The packet ticker follows the same
/// [PortalVisualFocusScope] gate as the gateway and the circuit, and only
/// runs while a DIRECT card reports real movement. While the gate is closed
/// the overlay drops its traffic watches and measure pass: it keeps painting
/// the cached last active scene with a frozen packet phase, so a hidden or
/// minimized window does no work on traffic and never shifts its packets.
/// The overlay creates no periodic timer.
class PortalDirectBusOverlay extends ConsumerStatefulWidget {
  const PortalDirectBusOverlay({
    super.key,
    required this.child,
    required this.hubKey,
    required this.circuitKey,
    required this.subscriptionFilters,
    this.titleKey,
    this.onBlankTap,
    this.onBlankTapUp,
    this.clock = DateTime.now,
  });

  final Widget child;

  /// The header hub button whose bottom edge the bus enters.
  final GlobalKey hubKey;

  /// The circuit whose direct cards plug into the bus.
  final GlobalKey circuitKey;

  /// The header title, measured so the outgoing rise never crosses it.
  final GlobalKey? titleKey;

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

  void _scheduleMeasure(List<PortalFilterFlow> flows) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The screen may have become hidden between the build and this
      // callback: a hidden window must not measure or rebuild.
      if (!mounted ||
          !(PortalVisualFocusScope.dataListenableOf(context)?.value ?? false)) {
        return;
      }
      final next = _measure(flows);
      if (next == _frame) return;
      setState(() {
        _frame = next;
        _geometry = next == null
            ? null
            : PortalDirectBusGeometry(
                width: next.width,
                hubRect: next.hubRect,
                circuitLeft: next.circuitLeft,
                circuitTop: next.circuitTop,
                circuitBottom: next.circuitBottom,
                flows: next.flows,
                titleRight: next.titleRight,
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
    final hubBox = widget.hubKey.currentContext?.findRenderObject() as RenderBox?;
    final circuitBox =
        widget.circuitKey.currentContext?.findRenderObject() as RenderBox?;
    final titleBox =
        widget.titleKey?.currentContext?.findRenderObject() as RenderBox?;
    if (overlayBox == null ||
        hubBox == null ||
        circuitBox == null ||
        !hubBox.attached ||
        !circuitBox.attached) {
      return null;
    }
    Offset local(RenderBox box, Offset point) =>
        overlayBox.globalToLocal(box.localToGlobal(point));
    final hubTopLeft = local(hubBox, Offset.zero);
    final circuitTopLeft = local(circuitBox, Offset.zero);
    final titleRight = titleBox == null || !titleBox.attached
        ? null
        : local(titleBox, titleBox.size.bottomRight(Offset.zero)).dx;
    return _DirectBusFrame(
      width: circuitBox.size.width,
      hubRect: hubTopLeft & hubBox.size,
      circuitLeft: circuitTopLeft.dx,
      circuitTop: circuitTopLeft.dy,
      circuitBottom: circuitTopLeft.dy + circuitBox.size.height,
      titleRight: titleRight,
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
      final moving = flows.any((flow) => flow.isDirect && flow.active);
      if (moving != _packetsActive) {
        _packetsActive = moving;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncTicker();
        });
      }
      _scheduleMeasure(flows);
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
            _scheduleMeasure(_sceneFlows ?? const <PortalFilterFlow>[]);
            return false;
          },
          child: child,
        ),
        if (geometry != null && geometry.hasDirectLane)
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
    required this.width,
    required this.hubRect,
    required this.circuitLeft,
    required this.circuitTop,
    required this.circuitBottom,
    required this.titleRight,
    required this.flows,
  });

  final double width;
  final Rect hubRect;
  final double circuitLeft;
  final double circuitTop;
  final double circuitBottom;
  final double? titleRight;
  final List<PortalFilterFlow> flows;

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
  bool operator ==(Object other) =>
      other is _DirectBusFrame &&
      other.width == width &&
      other.hubRect == hubRect &&
      other.circuitLeft == circuitLeft &&
      other.circuitTop == circuitTop &&
      other.circuitBottom == circuitBottom &&
      other.titleRight == titleRight &&
      _sameFlows(other.flows, flows);

  @override
  int get hashCode => Object.hash(
    width,
    hubRect,
    circuitLeft,
    circuitTop,
    circuitBottom,
    titleRight,
    flows.length,
  );
}

/// Paints the DIRECT lane: card stubs into the rail, the rail up into the
/// hub's bottom-centre, and the outgoing channel that leaves the hub's left
/// side and exits through the interface top.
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
    if (!geometry.hasDirectLane) return;
    final colorByIndex = {
      for (final (index, flow) in flows.indexed) flow.name: index,
    };
    final directColor = laneColor(colorByIndex['DIRECT'] ?? 0);
    PortalFilterFlow? direct;
    for (final flow in flows) {
      if (flow.name == 'DIRECT' && flow.isDirect) {
        direct = flow;
        break;
      }
    }
    final reserved = direct == null || direct.reserved;
    final active = !reserved && direct.bytesPerSecond > 0;
    final railColor = reserved
        ? const Color(0xFF58616D)
        : directColor;

    Paint stroke(Color color, double alpha, double width) => Paint()
      ..color = color.withValues(alpha: alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Each card's link: its own lane colour, from the horizontal-edge
    // centre through the soft bend into the rail.
    for (final (slot, path) in geometry.stubLanes) {
      final flow = slot.flow;
      final color = laneColor(colorByIndex[flow.name] ?? 0);
      final stubColor = flow.reserved
          ? const Color(0xFF58616D)
          : color;
      canvas.drawPath(
        polylinePath(path),
        stroke(stubColor, flow.active ? 0.85 : 0.45, 3.2),
      );
      if (flow.reserved || !flow.active) continue;
      for (final p in pathPackets(
        phase: phase.value,
        bytesPerSecond: flow.bytesPerSecond,
        index: colorByIndex[flow.name] ?? 0,
        points: path,
      )) {
        canvas.drawCircle(p, 3.2, Paint()..color = color);
      }
    }

    // The rail chain: bottom-centre inlet, branch, then the rail down the
    // right side of the direct column, every elbow rounded. Packets travel
    // the whole chain from the lowest card up into the hub.
    canvas.drawPath(
      polylinePath(geometry.busPath),
      stroke(railColor, active ? 0.85 : 0.45, 2.6),
    );
    if (!reserved && direct.bytesPerSecond > 0) {
      for (final p in pathPackets(
        phase: phase.value,
        bytesPerSecond: direct.bytesPerSecond,
        index: colorByIndex['DIRECT'] ?? 0,
        points: geometry.busPath,
      )) {
        canvas.drawCircle(p, 3.0, Paint()..color = directColor);
      }
    }

    // The outgoing channel: out of the hub's left side, one softened corner,
    // straight up through the interface top.
    canvas.drawPath(
      polylinePath(geometry.outletPath),
      stroke(railColor, reserved ? 0.4 : 0.6, 2.2),
    );
  }

  @override
  bool shouldRepaint(PortalDirectBusPainter old) =>
      old.geometry != geometry || old.flows != flows;
}
