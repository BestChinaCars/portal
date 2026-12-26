import 'package:flutter/widgets.dart';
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

  test('each named DIRECT card plugs into the rail with a horizontal stub', () {
    for (final bodyWidth in [320.0, 420.0, 1200.0]) {
      final geometry = geometryAt(bodyWidth, flows: directFlows());
      final slots = geometry.directSlots;
      expect(slots, hasLength(2), reason: 'width $bodyWidth');
      expect(geometry.stubs, hasLength(2), reason: 'width $bodyWidth');
      for (var i = 0; i < slots.length; i++) {
        final slot = slots[i];
        final (from, to) = geometry.stubs[i];
        // From the card's right edge, straight into the rail.
        expect(from.dx, closeTo(geometry.circuitLeft + slot.rect.right, 0.001),
            reason: 'width $bodyWidth');
        expect(from.dy, closeTo(geometry.circuitTop + slot.rect.center.dy, 0.001),
            reason: 'width $bodyWidth');
        expect(to.dx, closeTo(geometry.busX, 0.001), reason: 'width $bodyWidth');
        expect(to.dy, closeTo(from.dy, 0.001), reason: 'width $bodyWidth');
      }
    }
  });

  test('the bus spans from the branch level down to the lowest direct card', () {
    final geometry = geometryAt(420, flows: directFlows());
    expect(geometry.busFrom.dy, closeTo(geometry.yBranch, 0.001));
    expect(geometry.busFrom.dx, closeTo(geometry.busX, 0.001));
    final lowest = geometry.directSlots
        .map((slot) => geometry.circuitTop + slot.rect.center.dy)
        .reduce((a, b) => a > b ? a : b);
    expect(geometry.busTo.dy, closeTo(lowest, 0.001));
    expect(geometry.busTo.dx, closeTo(geometry.busX, 0.001));
    // The branch joins the rail at the same spot the bus starts.
    expect(geometry.branchTo, geometry.inletTo);
    expect(geometry.branchFrom, geometry.busFrom);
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
}
