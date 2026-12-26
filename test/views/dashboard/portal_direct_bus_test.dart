import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/views/dashboard/portal_direct_bus.dart';
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';

PortalFilterFlow row(
  String name, {
  int bps = 0,
  bool active = false,
  bool reserved = false,
  PortalFilterTarget target = PortalFilterTarget.portal,
}) => PortalFilterFlow(
  name: name,
  bytesPerSecond: bps,
  uploadBytesPerSecond: bps,
  downloadBytesPerSecond: 0,
  active: active,
  reserved: reserved,
  target: target,
  openConnections: 0,
);

/// The hero body geometry mirrors production: a 16 px page margin, an 8 px
/// top inset, a 48 px header row and an 8 px gap above the circuit.
PortalDirectBusGeometry geometryAt(
  double bodyWidth, {
  double circuitLeft = 16,
  double circuitTop = 64,
  required List<PortalFilterFlow> flows,
  double? titleRight,
  double? circuitBottom,
}) {
  final width = bodyWidth - circuitLeft * 2;
  final hubLeft = bodyWidth - 16 - 48 - 48;
  return PortalDirectBusGeometry(
    width: width,
    circuitLeft: circuitLeft,
    circuitTop: circuitTop,
    circuitBottom: circuitBottom ?? circuitTop + PortalCircuitLayout.height,
    flows: flows,
    titleRight: titleRight,
    hubRect: Rect.fromLTWH(hubLeft, 8, 48, 48),
  );
}

List<PortalFilterFlow> directFlows({int directs = 2, int portals = 2}) => [
  row('DIRECT', bps: 6144, active: true, target: PortalFilterTarget.direct),
  for (var i = 1; i <= directs; i++)
    row('Direct$i', bps: 1024 * i, active: true, target: PortalFilterTarget.direct),
  for (var i = 1; i <= portals; i++) row('Portal$i', bps: 512, active: true),
];

/// Signed distance from [point] to the portal disc: negative inside.
double discDistance(PortalDirectBusGeometry geometry, Offset point) =>
    (point - geometry.portalCenter).distance - geometry.portalRadius;

void expectSegmentsClearOfPortal(
  PortalDirectBusGeometry geometry,
  Iterable<(Offset, Offset)> segments,
) {
  for (final (from, to) in segments) {
    // Endpoints plus a dense mid sampling along the segment.
    for (var t = 0.0; t <= 1.0; t += 0.01) {
      final point = Offset.lerp(from, to, t)!;
      expect(
        discDistance(geometry, point),
        greaterThanOrEqualTo(-0.5),
        reason: 'segment $from -> $to crosses the portal disc at $point',
      );
    }
  }
}

/// The largest direction change between consecutive polyline segments, in
/// degrees. A hard right-angle elbow turns 90 degrees; a softened corner
/// keeps every step well below that.
double maxTurn(List<Offset> polyline) {
  var largest = 0.0;
  for (var i = 1; i < polyline.length - 1; i++) {
    final a = polyline[i] - polyline[i - 1];
    final b = polyline[i + 1] - polyline[i];
    if (a.distance < 1e-6 || b.distance < 1e-6) continue;
    final cos =
        ((a.dx * b.dx + a.dy * b.dy) / (a.distance * b.distance)).clamp(-1.0, 1.0);
    final angle = math.acos(cos) * 180 / math.pi;
    if (angle > largest) largest = angle;
  }
  return largest;
}

/// Shortest distance from [point] to the polyline through [polyline].
double distanceToPolyline(List<Offset> polyline, Offset point) {
  var best = double.infinity;
  for (var i = 0; i < polyline.length - 1; i++) {
    final a = polyline[i];
    final b = polyline[i + 1];
    final ab = b - a;
    final lengthSquared = ab.dx * ab.dx + ab.dy * ab.dy;
    final t = lengthSquared < 1e-9
        ? 0.0
        : (((point.dx - a.dx) * ab.dx + (point.dy - a.dy) * ab.dy) /
                  lengthSquared)
              .clamp(0.0, 1.0);
    final closest = a + ab * t;
    final distance = (point - closest).distance;
    if (distance < best) best = distance;
  }
  return best;
}

void main() {
  test('the serial bus enters the hub button at the exact bottom-centre', () {
    for (final bodyWidth in [320.0, 420.0, 1200.0]) {
      final geometry = geometryAt(bodyWidth, flows: directFlows());
      final inlet = geometry.inletFrom;
      // Exact: the centre of the bottom edge, in overlay coordinates.
      expect(inlet.dx, closeTo(geometry.hubRect.center.dx, 0.001),
          reason: 'width $bodyWidth');
      expect(inlet.dy, closeTo(geometry.hubRect.bottom, 0.001),
          reason: 'width $bodyWidth');
      // The inlet runs straight down from the bottom edge, never sideways.
      expect(geometry.inletTo.dx, closeTo(geometry.hubRect.center.dx, 0.001),
          reason: 'width $bodyWidth');
      expect(geometry.inletTo.dy, greaterThan(geometry.hubRect.bottom),
          reason: 'width $bodyWidth');
    }
  });

  test('the outgoing channel exits the left side, elbows 90 degrees and ends at the interface top', () {
    for (final bodyWidth in [320.0, 420.0, 1200.0]) {
      final geometry = geometryAt(bodyWidth, flows: directFlows());
      // Exit: the hub's left side, at its vertical centre.
      expect(geometry.outletFrom.dx, closeTo(geometry.hubRect.left, 0.001),
          reason: 'width $bodyWidth');
      expect(geometry.outletFrom.dy, closeTo(geometry.hubRect.center.dy, 0.001),
          reason: 'width $bodyWidth');
      // Horizontal run to the elbow.
      expect(geometry.outletElbow.dy, closeTo(geometry.outletFrom.dy, 0.001),
          reason: 'width $bodyWidth');
      expect(geometry.outletElbow.dx, lessThan(geometry.outletFrom.dx),
          reason: 'width $bodyWidth: the channel travels LEFT');
      // One 90 degree elbow: the rise is strictly vertical...
      expect(geometry.outletTop.dx, closeTo(geometry.outletElbow.dx, 0.001),
          reason: 'width $bodyWidth');
      // ...and terminates exactly at the top edge of the visible interface.
      expect(geometry.outletTop.dy, 0, reason: 'width $bodyWidth');
      expect(geometry.outletElbow.dy, greaterThanOrEqualTo(0),
          reason: 'width $bodyWidth');
    }
  });

  test('the outlet run keeps the rise clear of the measured title text', () {
    final geometry = geometryAt(420, flows: directFlows());
    final hubLeft = geometry.hubRect.left;
    // Room to spare: the nominal run leaves the title untouched.
    final roomy = geometryAt(420, flows: directFlows(), titleRight: hubLeft - 60);
    expect(roomy.outletRun, 12);
    expect(roomy.outletTop.dx, greaterThan(hubLeft - 60));
    // Tight: the run shrinks so the rise lands just right of the title.
    final tight = geometryAt(420, flows: directFlows(), titleRight: hubLeft - 14);
    expect(tight.outletRun, closeTo(6, 0.001));
    expect(tight.outletTop.dx, closeTo(hubLeft - 14 + 8, 0.001));
    expect(tight.outletTop.dx, lessThan(hubLeft));
    // Degenerate: the title fills its band; the nominal run is kept.
    final full = geometryAt(420, flows: directFlows(), titleRight: hubLeft - 4);
    expect(full.outletRun, 12);
  });

  test('the bus rail stays clear of the portal disc at narrow and wide widths', () {
    for (final bodyWidth in [320.0, 420.0, 1200.0]) {
      final geometry = geometryAt(bodyWidth, flows: directFlows());
      // The rail hugs the right side, always right of the disc's right rim.
      expect(
        geometry.busX,
        greaterThan(geometry.portalCenter.dx + geometry.portalRadius),
        reason: 'width $bodyWidth',
      );
      // Branch level sits above the disc's top rim.
      expect(
        geometry.yBranch,
        lessThan(geometry.portalCenter.dy - geometry.portalRadius),
        reason: 'width $bodyWidth',
      );
      // Every direct-lane segment stays outside the portal picture.
      expectSegmentsClearOfPortal(geometry, [
        (geometry.inletFrom, geometry.inletTo),
        (geometry.branchFrom, geometry.branchTo),
        (geometry.busFrom, geometry.busTo),
        (geometry.outletFrom, geometry.outletElbow),
        (geometry.outletElbow, geometry.outletTop),
        ...geometry.stubs,
      ]);
    }
  });

  test('each named DIRECT card attaches at the centre of a long horizontal edge', () {
    for (final bodyWidth in [320.0, 420.0, 1200.0]) {
      final geometry = geometryAt(bodyWidth, flows: directFlows());
      final slots = geometry.directSlots;
      expect(slots, hasLength(2), reason: 'width $bodyWidth');
      final stubs = geometry.stubs;
      expect(stubs, hasLength(2), reason: 'width $bodyWidth');
      for (var i = 0; i < slots.length; i++) {
        final slot = slots[i];
        final (from, to) = stubs[i];
        // The centre of the long horizontal edge, never the short right
        // vertical edge's midpoint.
        expect(
          from.dx,
          closeTo(geometry.circuitLeft + slot.rect.center.dx, 0.001),
          reason: 'width $bodyWidth: link attaches at the horizontal edge centre',
        );
        expect(
          from.dx,
          isNot(closeTo(geometry.circuitLeft + slot.rect.right, 0.001)),
          reason: 'width $bodyWidth: link must not hit the short right edge',
        );
        final edgeCenterY = [
          geometry.circuitTop + slot.rect.top,
          geometry.circuitTop + slot.rect.bottom,
        ].any((y) => (from.dy - y).abs() < 0.001);
        expect(
          edgeCenterY,
          isTrue,
          reason: 'width $bodyWidth: link starts on the top or bottom edge',
        );
        expect(to.dx, closeTo(geometry.busX, 0.001), reason: 'width $bodyWidth');
      }
    }
  });

  test('the bus spans from the branch level down to the lowest direct card link', () {
    final geometry = geometryAt(420, flows: directFlows());
    expect(geometry.busFrom.dy, closeTo(geometry.yBranch, 0.001));
    expect(geometry.busFrom.dx, closeTo(geometry.busX, 0.001));
    final lowest = geometry.connectedSlots
        .map(geometry.stubJoin)
        .map((join) => join.dy)
        .reduce((a, b) => a > b ? a : b);
    expect(geometry.busTo.dy, closeTo(lowest, 0.001));
    expect(geometry.busTo.dx, closeTo(geometry.busX, 0.001));
    // The branch joins the rail at the same spot the bus starts.
    expect(geometry.branchTo, geometry.inletTo);
    expect(geometry.branchFrom, geometry.busFrom);
  });

  test('each card link is a soft curve from the horizontal edge centre to the rail', () {
    for (final bodyWidth in [320.0, 420.0, 1200.0]) {
      final geometry = geometryAt(bodyWidth, flows: directFlows());
      final slots = geometry.connectedSlots;
      expect(slots, hasLength(2), reason: 'width $bodyWidth');
      expect(geometry.stubPaths, hasLength(slots.length), reason: 'width $bodyWidth');
      for (var i = 0; i < slots.length; i++) {
        final slot = slots[i];
        final from = geometry.stubStart(slot);
        final path = geometry.stubPaths[i];
        expect(path.first, from, reason: 'width $bodyWidth');
        // Exact anchor: the centre of the long bottom edge.
        expect(
          from.dx,
          closeTo(geometry.circuitLeft + slot.rect.center.dx, 0.001),
          reason: 'width $bodyWidth',
        );
        expect(
          from.dy,
          closeTo(geometry.circuitTop + slot.rect.bottom, 0.001),
          reason: 'width $bodyWidth',
        );
        // It leaves the bottom edge straight down, perpendicular to it.
        final lead = path[1] - path.first;
        expect(lead.dx, closeTo(0, 0.001), reason: 'width $bodyWidth');
        expect(
          lead.dy,
          closeTo(PortalDirectBusGeometry.stubLead, 0.001),
          reason: 'width $bodyWidth',
        );
        // It arrives at the rail horizontally inside the gap under the card.
        expect(path.last, geometry.stubJoin(slot), reason: 'width $bodyWidth');
        expect(path.last.dx, closeTo(geometry.busX, 0.001), reason: 'width $bodyWidth');
        final arrival = path.last - path[path.length - 2];
        expect(arrival.dy.abs(), lessThan(0.05), reason: 'width $bodyWidth');
        expect(arrival.dx, greaterThan(0), reason: 'width $bodyWidth');
        // No hard 90-degree bend anywhere along the link.
        expect(
          maxTurn(path),
          lessThan(80),
          reason: 'width $bodyWidth: link bend must be soft',
        );
        expect(path.length, greaterThan(4), reason: 'width $bodyWidth: curved, not a chord');
      }
    }
  });

  test('the rail and outlet corners are rounded while the channel topology stays fixed', () {
    final geometry = geometryAt(420, flows: directFlows());
    // The chain still enters the hub's exact bottom-centre...
    expect(geometry.inletFrom.dy, closeTo(geometry.hubRect.bottom, 0.001));
    expect(geometry.inletFrom.dx, closeTo(geometry.hubRect.center.dx, 0.001));
    // ...and runs from the lowest card join up into the hub.
    expect(geometry.busPath.first, geometry.busTo);
    expect(geometry.busPath.last, geometry.inletFrom);
    // The outlet still leaves the left side and reaches the interface top.
    expect(geometry.outletPath.first, geometry.outletFrom);
    expect(geometry.outletPath.last, geometry.outletTop);
    expect(geometry.outletPath.last.dy, 0);
    // No hard 90-degree elbows remain on either cable.
    expect(maxTurn(geometry.busPath), lessThan(30));
    expect(maxTurn(geometry.outletPath), lessThan(30));
    // The old sharp elbow vertices are rounded away, not drawn through.
    expect(
      geometry.busPath.any((p) => (p - geometry.busFrom).distance < 0.1),
      isFalse,
    );
    expect(
      geometry.busPath.any((p) => (p - geometry.branchTo).distance < 0.1),
      isFalse,
    );
    expect(
      geometry.outletPath.any((p) => (p - geometry.outletElbow).distance < 0.1),
      isFalse,
    );
  });

  test('roundedPolyline keeps its end points and softens every interior corner', () {
    const points = [Offset(0, 100), Offset(0, 0), Offset(100, 0)];
    final rounded = roundedPolyline(points, radius: 20, steps: 12);
    expect(rounded.first, points.first);
    expect(rounded.last, points.last);
    expect(rounded.any((p) => (p - points[1]).distance < 0.1), isFalse);
    expect(maxTurn(rounded), lessThan(30));
    // The straight runs stay on their original lines.
    expect(rounded[1].dx, closeTo(0, 0.001));
    expect(rounded.last.dy, closeTo(0, 0.001));
  });

  test('packets follow the softened rail, outlet and card links', () {
    final geometry = geometryAt(420, flows: directFlows());
    for (final path in [
      geometry.busPath,
      geometry.outletPath,
      ...geometry.stubPaths,
    ]) {
      final early = pathPackets(phase: 0, bytesPerSecond: 4096, index: 0, points: path);
      final late = pathPackets(phase: 0.25, bytesPerSecond: 4096, index: 0, points: path);
      expect(early, hasLength(2));
      expect(late, hasLength(2));
      expect(early[0], isNot(late[0]));
      for (final packet in [...early, ...late]) {
        expect(
          distanceToPolyline(path, packet),
          lessThan(0.01),
          reason: 'packet $packet must stay on the drawn cable',
        );
      }
    }
  });

  test('cards scrolled above the branch level disconnect instead of crossing the header', () {
    // A deep scroll puts the circuit (and its cards) above the branch level.
    final geometry = geometryAt(420, flows: directFlows(), circuitTop: -30);
    expect(geometry.directSlots, hasLength(2));
    expect(geometry.stubs, isEmpty);
    expect(geometry.busTo.dy, closeTo(geometry.yBranch, 0.001));
    expectSegmentsClearOfPortal(geometry, [
      (geometry.inletFrom, geometry.inletTo),
      (geometry.branchFrom, geometry.branchTo),
      (geometry.busFrom, geometry.busTo),
    ]);
  });

  test('no direct cards means no bus for the painter', () {
    final geometry = geometryAt(420, flows: [
      row('DIRECT', reserved: true, target: PortalFilterTarget.direct),
      row('Portal1', bps: 512, active: true),
    ]);
    expect(geometry.directSlots, isEmpty);
    expect(geometry.hasDirectLane, isFalse);
    final live = geometryAt(420, flows: directFlows());
    expect(live.hasDirectLane, isTrue);
  });

  test('pathPackets only exists for positive rates and stays on the path', () {
    const points = [Offset(0, 0), Offset(50, 0), Offset(50, 50)];
    expect(
      pathPackets(phase: 0, bytesPerSecond: 0, index: 0, points: points),
      isEmpty,
    );
    final first = pathPackets(phase: 0, bytesPerSecond: 4096, index: 0, points: points);
    final later = pathPackets(phase: 0.25, bytesPerSecond: 4096, index: 0, points: points);
    expect(first, hasLength(2));
    expect(later, hasLength(2));
    for (final offset in [...first, ...later]) {
      // Every sample lies on the polyline: x is 0..50 with y 0 or 50 on the
      // vertical leg, or exactly on the corner.
      final onHorizontal = offset.dy == 0 && offset.dx >= 0 && offset.dx <= 50;
      final onVertical = offset.dx == 50 && offset.dy >= 0 && offset.dy <= 50;
      expect(onHorizontal || onVertical, isTrue);
    }
    expect(first[0], isNot(later[0]));
  });

  test('the cubic portal track flattens into points on the curve', () {
    const controls = [
      Offset(76, 233),
      Offset(92, 233),
      Offset(208.7, 92.8),
      Offset(218.3, 82.6),
    ];
    final polyline = cubicPolyline(controls);
    expect(polyline.first, controls.first);
    expect(polyline.last, controls.last);
    // Every flattened point lies within the curve's bounding hull.
    for (final point in polyline) {
      expect(point.dx, inInclusiveRange(76, 218.3));
      expect(point.dy, inInclusiveRange(82.6, 233));
    }
  });

  testWidgets('the bus follows a scrolled header without waiting for traffic', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final now = DateTime.now();
    final container = ProviderContainer(
      overrides: [portalFilterClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(container.dispose);
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      TrackerInfo(
        id: 'scroll-bus',
        start: now,
        metadata: const Metadata(),
        chains: const ['DIRECT', 'Panel Filter'],
        rule: 'MATCH',
        rulePayload: '',
      ),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'scroll-bus': (upload: 4096, download: 2048)}, now);
    final hubKey = GlobalKey();
    final circuitKey = GlobalKey();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: PortalVisualFocusScope(
            child: SizedBox(
              width: 420,
              height: 300,
              child: PortalDirectBusOverlay(
                hubKey: hubKey,
                circuitKey: circuitKey,
                subscriptionFilters: const ['Panel Filter'],
                clock: () => now,
                child: SingleChildScrollView(
                  controller: scroll,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(key: hubKey, width: 48, height: 48),
                      const SizedBox(height: 8),
                      SizedBox(key: circuitKey, width: 420, height: 254),
                      const SizedBox(height: 400),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    PortalDirectBusGeometry geometry() => (tester
        .widget<CustomPaint>(find.byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter is PortalDirectBusPainter,
        ))
        .painter! as PortalDirectBusPainter).geometry;
    expect(geometry().hasDirectLane, isTrue);
    final initialTop = geometry().circuitTop;
    scroll.jumpTo(24);
    await tester.pump();
    await tester.pump();
    expect(geometry().circuitTop, closeTo(initialTop - 24, 0.1));
    expect(geometry().circuitTop,
        closeTo(tester.getTopLeft(find.byKey(circuitKey)).dy, 0.1));
  });

  testWidgets('a hidden gate freezes the bus scene and ignores traffic until reopened', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    var now = DateTime.now();
    final container = ProviderContainer(
      overrides: [portalFilterClockProvider.overrideWithValue(() => now)],
    );
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      TrackerInfo(
        id: 'bus-energy',
        start: now,
        metadata: const Metadata(),
        chains: const ['DIRECT', 'Panel Filter'],
        rule: 'MATCH',
        rulePayload: '',
      ),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'bus-energy': (upload: 4096, download: 2048)}, now);
    final hubKey = GlobalKey();
    final circuitKey = GlobalKey();
    var periodicTimers = 0;
    PortalDirectBusPainter busPainter() => tester
        .widget<CustomPaint>(
          find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint &&
                widget.painter is PortalDirectBusPainter,
          ),
        )
        .painter! as PortalDirectBusPainter;
    int directRate(PortalDirectBusPainter painter) => painter.flows
        .firstWhere((flow) => flow.name == 'DIRECT')
        .bytesPerSecond;
    try {
      await runZoned(
        () async {
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: PortalVisualFocusScope(
                  child: PortalDirectBusOverlay(
                    hubKey: hubKey,
                    circuitKey: circuitKey,
                    subscriptionFilters: const ['Panel Filter'],
                    clock: () => now,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(key: hubKey, width: 48, height: 48),
                        const SizedBox(height: 8),
                        SizedBox(key: circuitKey, width: 420, height: 254),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          // Gate open: the direct lane is live and moving.
          expect(busPainter().geometry.hasDirectLane, isTrue);
          expect(directRate(busPainter()), 6144);
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          final livePhase = busPainter().phase.value;
          await tester.pump(const Duration(milliseconds: 100));
          expect(busPainter().phase.value, greaterThan(livePhase));

          // Window blur closes the gate. The scene freezes on its cache.
          container
              .read(portalWindowVisualProvider.notifier)
              .setFocused(false);
          await tester.pump();
          await tester.pump();
          expect(tester.binding.transientCallbackCount, 0);
          portalDirectBusProbe.reset();
          final blurredPainter = busPainter();
          final blurredGeometry = blurredPainter.geometry;
          final blurredFlows = blurredPainter.flows;
          final blurredPhase = blurredPainter.phase.value;

          // Traffic keeps arriving while hidden: the bus must not rebuild,
          // measure or paint, and the cached scene must not shift its
          // packets or counters.
          now = now.add(const Duration(seconds: 1));
          sink.onTraffic({
            'bus-energy': (upload: 4096 + 8192, download: 2048 + 4096),
          }, now);
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
          expect(portalDirectBusProbe.builds, 0,
              reason: 'hidden traffic must not rebuild the bus');
          expect(portalDirectBusProbe.measures, 0,
              reason: 'hidden traffic must not measure the bus');
          expect(portalDirectBusProbe.paints, 0,
              reason: 'hidden traffic must not repaint the bus');
          expect(tester.binding.transientCallbackCount, 0);
          final frozenBlur = busPainter();
          expect(frozenBlur.geometry, same(blurredGeometry));
          expect(frozenBlur.flows, same(blurredFlows));
          expect(directRate(frozenBlur), 6144,
              reason: 'the frozen scene keeps its last counters');
          expect(frozenBlur.phase.value, blurredPhase,
              reason: 'the frozen packet phase must not jump');

          // Reopen: the bus reads the latest flow at once and resumes motion.
          portalDirectBusProbe.reset();
          container
              .read(portalWindowVisualProvider.notifier)
              .setFocused(true);
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(portalDirectBusProbe.builds, greaterThan(0));
          expect(directRate(busPainter()), 12288,
              reason: 'reopening reads the latest DIRECT rate');
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          final resumedPhase = busPainter().phase.value;
          expect(resumedPhase, greaterThanOrEqualTo(blurredPhase),
              reason: 'reopening resumes from the banked packet phase');
          await tester.pump(const Duration(milliseconds: 100));
          expect(busPainter().phase.value, greaterThan(resumedPhase));

          // Window minimized (visible false) follows the same contract.
          container
              .read(portalWindowVisualProvider.notifier)
              .setVisible(false);
          await tester.pump();
          await tester.pump();
          expect(tester.binding.transientCallbackCount, 0);
          portalDirectBusProbe.reset();
          final hiddenPainter = busPainter();
          final hiddenGeometry = hiddenPainter.geometry;
          final hiddenFlows = hiddenPainter.flows;
          final hiddenPhase = hiddenPainter.phase.value;
          now = now.add(const Duration(seconds: 1));
          sink.onTraffic({
            'bus-energy': (
              upload: 4096 + 8192 + 16384,
              download: 2048 + 4096 + 8192,
            ),
          }, now);
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump();
          expect(portalDirectBusProbe.builds, 0,
              reason: 'minimized traffic must not rebuild the bus');
          expect(portalDirectBusProbe.measures, 0,
              reason: 'minimized traffic must not measure the bus');
          expect(portalDirectBusProbe.paints, 0,
              reason: 'minimized traffic must not repaint the bus');
          expect(tester.binding.transientCallbackCount, 0);
          final frozenHidden = busPainter();
          expect(frozenHidden.geometry, same(hiddenGeometry));
          expect(frozenHidden.flows, same(hiddenFlows));
          expect(directRate(frozenHidden), 12288);
          expect(frozenHidden.phase.value, hiddenPhase);

          portalDirectBusProbe.reset();
          container
              .read(portalWindowVisualProvider.notifier)
              .setVisible(true);
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(directRate(busPainter()), 24576,
              reason: 'showing the window reads the latest DIRECT rate');
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          final shownPhase = busPainter().phase.value;
          expect(shownPhase, greaterThanOrEqualTo(hiddenPhase),
              reason: 'showing the window resumes from the banked packet phase');
          await tester.pump(const Duration(milliseconds: 100));
          expect(busPainter().phase.value, greaterThan(shownPhase));
          expect(periodicTimers, 0,
              reason: 'the bus overlay never creates a periodic timer');
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (zone, parent, zoneSpecification, duration, callback) {
            periodicTimers++;
            return parent.createPeriodicTimer(
              zone,
              duration,
              (timer) {
                callback(timer);
              },
            );
          },
        ),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    }
  });
}
