import 'dart:math' as math;

import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

export 'portal_filter_circuit.dart' show pathPackets, cubicPolyline;

/// Immutable geometry for the DIRECT serial bus and the hub's outgoing
/// channel, in the overlay's own coordinate space (the whole visible hero
/// body: y == 0 is the top edge of the interface).
///
/// The layout the owner chose: the named DIRECT cards plug into one common
/// rail that runs down their right side; the rail's single branch enters the
/// header hub button at the exact centre of its bottom edge; a separate
/// outgoing channel leaves the button's left side, runs left, elbows once
/// (90 degrees) and rises straight up until it exits the top edge of the
/// visible interface. Nothing here ever touches the portal disc.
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

  /// The rail: from the branch level down to the lowest direct card.
  Offset get busFrom => branchFrom;
  Offset get busTo => Offset(busX, busBottomY);

  double get busBottomY {
    var bottom = yBranch;
    for (final slot in directSlots) {
      final y = circuitTop + slot.rect.center.dy;
      if (y < yBranch) continue;
      if (y > bottom) bottom = y;
    }
    final floor = circuitBottom ?? double.infinity;
    return math.min(bottom, floor);
  }

  /// Each card's stub: from its right edge straight into the rail. Cards
  /// scrolled above the branch level disconnect instead of crossing the
  /// header.
  List<(Offset, Offset)> get stubs => [
    for (final slot in directSlots)
      if (circuitTop + slot.rect.center.dy >= yBranch)
        (
          Offset(
            circuitLeft + slot.rect.right,
            circuitTop + slot.rect.center.dy,
          ),
          Offset(busX, circuitTop + slot.rect.center.dy),
        ),
  ];

  /// The outgoing channel: left side of the hub, horizontal run, one elbow,
  /// then straight up to the visible interface's top edge.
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

/// A header-level painter for the DIRECT serial bus and the hub's outgoing
/// channel, mounted over the whole visible hero body.
///
/// The Stack the overlay builds puts the painter above the page (so the bus
/// and cable are visible over the portal and the cards) inside an
/// [IgnorePointer], so nothing it draws can ever intercept a tap. The bus
/// enters the header hub button at the exact centre of its bottom edge; the
/// outgoing channel leaves the button's left side, elbows once and exits
/// through the top edge of the visible interface. Nothing crosses the
/// portal disc or the title.
///
/// Geometry is measured from the live render boxes of the hub, the circuit
/// and the title on every build plus a post-frame pass, so it follows
/// resizes and scrolls. The packet ticker follows the same
/// [PortalVisualFocusScope] gate as the gateway and the circuit, and only
/// runs while a DIRECT card reports real movement. The overlay creates no
/// periodic timer.
class PortalDirectBusOverlay extends ConsumerStatefulWidget {
  const PortalDirectBusOverlay({
    super.key,
    required this.child,
    required this.hubKey,
    required this.circuitKey,
    required this.subscriptionFilters,
    this.titleKey,
    this.onBlankTap,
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
  Ticker? _ticker;
  bool _packetsActive = false;
  ValueListenable<bool>? _focusListenable;
  _DirectBusFrame? _frame;
  PortalDirectBusGeometry? _geometry;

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
    // The same shared gate as the gateway and the circuit: the scope's
    // listenable starts/stops the packet ticker, so the overlay never runs
    // while the dashboard is hidden, blurred or covered.
    PortalVisualFocusScope.isActiveOf(context);
    final listenable = PortalVisualFocusScope.activeListenableOf(context);
    if (!identical(listenable, _focusListenable)) {
      _focusListenable?.removeListener(_syncTicker);
      _focusListenable = listenable;
      _focusListenable?.addListener(_syncTicker);
    }
    _syncTicker();
  }

  void _syncTicker() {
    final active = _focusListenable?.value ?? false;
    if (active && _packetsActive) {
      if (_ticker?.isActive == false) _ticker?.start();
    } else {
      _ticker?.stop();
    }
  }

  @override
  void dispose() {
    _focusListenable?.removeListener(_syncTicker);
    _ticker?.dispose();
    _phase.dispose();
    super.dispose();
  }

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final next = _measure();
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

  _DirectBusFrame? _measure() {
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
    final flows = ref
        .read(portalFlowProvider.notifier)
        .visible(widget.subscriptionFilters, widget.clock());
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
    ref.watch(portalFlowProvider);
    // The circuit's one-second gate-driven refresh: the overlay follows it,
    // so stale DIRECT rates expire here on the same cadence and the packet
    // ticker stops when the flow goes idle — without a timer of its own.
    ref.watch(portalRowsRefreshProvider);
    final flows = ref
        .read(portalFlowProvider.notifier)
        .visible(widget.subscriptionFilters, widget.clock());
    final moving = flows.any((flow) => flow.isDirect && flow.active);
    if (moving != _packetsActive) {
      _packetsActive = moving;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncTicker();
      });
    }
    _scheduleMeasure();
    final geometry = _geometry;
    // Blank taps clear the visual focus: the translucent detector wraps the
    // content, so every interactive widget deeper in the tree (buttons,
    // chips, cards, the strip's own gestures) wins the gesture arena first;
    // only taps nothing else claims reach it.
    final child = widget.onBlankTap == null
        ? widget.child
        : GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onBlankTap,
            child: widget.child,
          );
    return Stack(
      children: [
        child,
        if (geometry != null && geometry.hasDirectLane)
          Positioned.fill(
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

    // Each card's stub: its own lane colour, straight into the rail.
    final stubs = geometry.stubs;
    final slots = geometry.directSlots;
    for (var i = 0; i < stubs.length && i < slots.length; i++) {
      final (from, to) = stubs[i];
      final flow = slots[i].flow;
      final color = laneColor(colorByIndex[flow.name] ?? 0);
      final stubColor = flow.reserved
          ? const Color(0xFF58616D)
          : color;
      canvas.drawLine(
        from,
        to,
        stroke(stubColor, flow.active ? 0.85 : 0.45, 3.2),
      );
      if (flow.reserved || !flow.active) continue;
      for (final p in pathPackets(
        phase: phase.value,
        bytesPerSecond: flow.bytesPerSecond,
        index: colorByIndex[flow.name] ?? 0,
        points: [from, to],
      )) {
        canvas.drawCircle(p, 3.2, Paint()..color = color);
      }
    }

    // The rail chain: bottom-centre inlet, branch, then the rail down the
    // right side of the direct column. Packets travel the whole chain from
    // the lowest card up into the hub.
    final chain = [
      geometry.inletFrom,
      geometry.inletTo,
      geometry.branchFrom,
      geometry.branchTo,
      geometry.busFrom,
      geometry.busTo,
    ];
    final chainPath = [
      geometry.busTo,
      geometry.busFrom,
      geometry.branchTo,
      geometry.inletFrom,
    ];
    for (var i = 0; i < chain.length - 1; i++) {
      canvas.drawLine(
        chain[i],
        chain[i + 1],
        stroke(railColor, active ? 0.85 : 0.45, 2.6),
      );
    }
    if (!reserved && direct.bytesPerSecond > 0) {
      for (final p in pathPackets(
        phase: phase.value,
        bytesPerSecond: direct.bytesPerSecond,
        index: colorByIndex['DIRECT'] ?? 0,
        points: chainPath,
      )) {
        canvas.drawCircle(p, 3.0, Paint()..color = directColor);
      }
    }

    // The outgoing channel: out of the hub's left side, one elbow, straight
    // up through the interface top.
    final outlet = [
      geometry.outletFrom,
      geometry.outletElbow,
      geometry.outletTop,
    ];
    for (var i = 0; i < outlet.length - 1; i++) {
      canvas.drawLine(
        outlet[i],
        outlet[i + 1],
        stroke(railColor, reserved ? 0.4 : 0.6, 2.2),
      );
    }
  }

  @override
  bool shouldRepaint(PortalDirectBusPainter old) =>
      old.geometry != geometry || old.flows != flows;
}
