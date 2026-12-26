import 'dart:math' as math;

import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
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

/// One individually routed trace from a visible card to its corner hub.
class PortalSideBusLane {
  const PortalSideBusLane({
    required this.slot,
    required this.hubRect,
    required this.railX,
    required this.cardCenter,
    required this.path,
  });
  final PortalCardSlot slot;
  final Rect hubRect;
  final double railX;
  final Offset cardCenter;

  /// Card edge -> side rail -> horizontal knee -> hub bottom edge.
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
  }) : flows = List.of(flows);

  static const edgeInset = 2.0;
  static const wirePitch = 3.0;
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

  PortalCircuitLayout get layout =>
      PortalCircuitLayout(width: width, flows: flows);
  List<PortalCardSlot> get visibleSlots => [
    for (final slot in layout.slots)
      if (circuitTop + slot.rect.bottom > 0 &&
          circuitTop + slot.rect.top < overlayHeight &&
          circuitTop + slot.rect.center.dy >
              (slot.direct ? subscriptionsRect.bottom : settingsRect.bottom) +
                  2)
        slot,
  ];

  List<PortalSideBusLane> _lanes(bool right) {
    final slots = [
      for (final slot in visibleSlots)
        if (slot.rect.center.dx > width / 2 == right) slot,
    ]..sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy));
    final hub = right ? subscriptionsRect : settingsRect;
    return [
      for (var i = 0; i < slots.length; i++)
        _lane(slots[i], hub, right, i, slots.length),
    ];
  }

  PortalSideBusLane _lane(
    PortalCardSlot slot,
    Rect hub,
    bool right,
    int index,
    int count,
  ) {
    final railX = right
        ? overlayWidth - edgeInset - wirePitch * (count - index - 1)
        : edgeInset + wirePitch * (count - index - 1);
    final card = Offset(
      circuitLeft + (right ? slot.rect.right : slot.rect.left),
      circuitTop + slot.rect.center.dy,
    );
    // Stagger the short knees beneath the buttons; all long vertical runs
    // remain distinct and stop precisely at their own card centre height.
    final kneeY = hub.bottom + 2 + index.toDouble();
    final fraction = (index + 1) / (count + 1);
    final entryX = right
        ? hub.right - 8 - (hub.width - 16) * fraction
        : hub.left + 8 + (hub.width - 16) * fraction;
    return PortalSideBusLane(
      slot: slot,
      hubRect: hub,
      railX: railX,
      cardCenter: card,
      path: [
        card,
        Offset(railX, card.dy),
        Offset(railX, kneeY),
        Offset(entryX, kneeY),
        Offset(entryX, hub.bottom),
      ],
    );
  }

  List<PortalSideBusLane> get leftLanes => _lanes(false);
  List<PortalSideBusLane> get rightLanes => _lanes(true);
  bool get hasCards => leftLanes.isNotEmpty || rightLanes.isNotEmpty;

  List<Offset> get settingsToApps => [
    settingsRect.centerRight,
    appsRect.centerLeft,
  ];
  List<Offset> get subscriptionsToConnections => [
    subscriptionsRect.centerLeft,
    connectionsRect.centerRight,
  ];
  List<Offset> get appsOutlet => [
    Offset(appsRect.center.dx, appsRect.top),
    Offset(appsRect.center.dx, 0),
  ];
  List<Offset> get connectionsOutlet {
    final x = connectionsRect.center.dx;
    final step = math.min(10.0, connectionsRect.top / 3);
    return [
      Offset(x, connectionsRect.top),
      Offset(x, connectionsRect.top - step),
      Offset(x - step, connectionsRect.top - 2 * step),
      Offset(x - step, 0),
    ];
  }
}

/// A canvas path through a polyline. All bends are angular, never rounded.
Path polylinePath(List<Offset> points) {
  final path = Path();
  if (points.isEmpty) return path;
  path.moveTo(points.first.dx, points.first.dy);
  for (var i = 1; i < points.length; i++) {
    path.lineTo(points[i].dx, points[i].dy);
  }
  return path;
}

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
      final moving = flows.any((flow) => flow.name != 'DIRECT' && flow.active);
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

/// Draws independent card traces and their two header chains. The parent
/// [IgnorePointer] keeps all existing card and button gestures intact.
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
          ? const Color(0xFF58616D)
          : laneColor(colorByIndex[flow.name] ?? 0);
      canvas.drawPath(
        polylinePath(lane.path),
        stroke(color, flow.active ? 0.85 : 0.48, 1.4),
      );
      if (!flow.reserved && flow.active) {
        for (final packet in pathPackets(
          phase: phase.value,
          bytesPerSecond: flow.bytesPerSecond,
          index: colorByIndex[flow.name] ?? 0,
          points: lane.path,
        )) {
          canvas.drawCircle(packet, 2, Paint()..color = color);
        }
      }
    }
    final ink = stroke(laneColor(0), 0.65, 1.5);
    if (geometry.leftLanes.isNotEmpty) {
      canvas.drawPath(polylinePath(geometry.settingsToApps), ink);
      canvas.drawPath(polylinePath(geometry.appsOutlet), ink);
    }
    if (geometry.rightLanes.isNotEmpty) {
      canvas.drawPath(polylinePath(geometry.subscriptionsToConnections), ink);
      canvas.drawPath(polylinePath(geometry.connectionsOutlet), ink);
    }
  }

  @override
  bool shouldRepaint(PortalDirectBusPainter old) =>
      old.geometry != geometry || old.flows != flows;
}
