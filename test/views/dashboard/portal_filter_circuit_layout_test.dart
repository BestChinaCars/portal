import 'package:flutter_test/flutter_test.dart';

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

/// The DIRECT aggregate row (hub display) plus [normals] portal cards.
List<PortalFilterFlow> flowsWith(int normals) => [
  row('DIRECT', target: PortalFilterTarget.direct),
  for (var i = 1; i <= normals; i++) row('Filter$i'),
];

void main() {
  test('the DIRECT aggregate row feeds the hub and never becomes a card', () {
    final layout = PortalCircuitLayout(
      width: 420,
      flows: [
        row('DIRECT', bps: 2048, active: true, target: PortalFilterTarget.direct),
        row('Social', bps: 1024, active: true, target: PortalFilterTarget.direct),
        row('Work', bps: 512, active: true),
      ],
    );
    final slots = layout.slots;
    expect(slots.map((slot) => slot.flow.name), ['Social', 'Work']);
    expect(slots.first.direct, isTrue);
    expect(slots.last.direct, isFalse);
    // The hub row itself stays out of the card set.
    expect(slots.where((slot) => slot.flow.name == 'DIRECT'), isEmpty);
  });

  test('a named DIRECT card takes the upper-right slot and normals fill left then lower-right', () {
    final layout = PortalCircuitLayout(
      width: 420,
      flows: [
        row('DIRECT', target: PortalFilterTarget.direct),
        row('Social', bps: 1, active: true, target: PortalFilterTarget.direct),
        for (var i = 1; i <= 9; i++) row('Filter$i'),
      ],
    );
    final slots = layout.slots;
    // Ten named cards: the direct card plus nine portal rows.
    expect(slots, hasLength(10));
    // The named direct card is the upper-right slot, on the first row.
    expect(slots.first.direct, isTrue);
    expect(slots.first.flow.name, 'Social');
    expect(slots.first.rect.top, PortalCircuitLayout.rowTop);
    expect(
      slots.first.rect.right,
      closeTo(420 - PortalCircuitLayout.cardGap, 0.001),
    );
    // Normals 1..6 fill the left column from the top.
    for (var i = 0; i < 6; i++) {
      final slot = slots[i + 1];
      expect(slot.direct, isFalse);
      expect(slot.flow.name, 'Filter${i + 1}');
      expect(slot.rect.left, PortalCircuitLayout.cardGap);
      expect(
        slot.rect.top,
        PortalCircuitLayout.rowTop + i * PortalCircuitLayout.rowPitch,
      );
    }
    // Normals 7..9 occupy the lower-right below the direct cluster.
    for (var i = 6; i < 9; i++) {
      final slot = slots[i + 1];
      expect(slot.direct, isFalse);
      expect(slot.flow.name, 'Filter${i + 1}');
      expect(slot.rect.left, layout.rightColumnLeft);
      // Right column rows start under the direct row.
      expect(
        slot.rect.top,
        PortalCircuitLayout.rowTop + (i - 5) * PortalCircuitLayout.rowPitch,
      );
    }
  });

  test('one name split across direct and portal keeps two distinct cards', () {
    final layout = PortalCircuitLayout(
      width: 420,
      flows: [
        row('DIRECT', target: PortalFilterTarget.direct),
        row('Social', bps: 2048, active: true),
        row('Social', bps: 1024, active: true, target: PortalFilterTarget.direct),
      ],
    );
    final slots = layout.slots;
    expect(slots, hasLength(2));
    expect(slots.map((slot) => slot.flow.name), ['Social', 'Social']);
    expect(slots.map((slot) => slot.direct), [true, false]);
    expect(slots.first.rect.left, layout.rightColumnLeft);
    expect(slots.last.rect.left, layout.leftColumnLeft);
  });

  test('ten subscription cards all receive distinct on-screen slots', () {
    for (final width in [320.0, 420.0, 1200.0]) {
      final layout = PortalCircuitLayout(width: width, flows: flowsWith(10));
      final slots = layout.slots;
      expect(slots, hasLength(10), reason: 'width $width');
      for (final slot in slots) {
        expect(slot.rect.left, greaterThanOrEqualTo(0), reason: 'width $width');
        expect(slot.rect.top, greaterThanOrEqualTo(0), reason: 'width $width');
        expect(
          slot.rect.right,
          lessThanOrEqualTo(width),
          reason: 'width $width',
        );
        expect(
          slot.rect.bottom,
          lessThanOrEqualTo(PortalCircuitLayout.height),
          reason: 'width $width',
        );
      }
      for (var a = 0; a < slots.length; a++) {
        for (var b = a + 1; b < slots.length; b++) {
          expect(
            slots[a].rect.overlaps(slots[b].rect),
            isFalse,
            reason: 'width $width: ${slots[a].flow.name} vs ${slots[b].flow.name}',
          );
        }
      }
    }
  });

  test('hub sits next to the upper-right of the portal and never covers a card', () {
    for (final width in [320.0, 420.0, 1200.0]) {
      final layout = PortalCircuitLayout(width: width, flows: flowsWith(10));
      final hub = layout.hubRect;
      final portal = layout.portalCenter;
      // Upper-right: above the portal's centre line and to its right.
      expect(hub.center.dy, lessThan(portal.dy), reason: 'width $width');
      expect(hub.center.dx, greaterThan(portal.dx), reason: 'width $width');
      // Fully on-screen.
      expect(hub.left, greaterThanOrEqualTo(0), reason: 'width $width');
      expect(hub.top, greaterThanOrEqualTo(0), reason: 'width $width');
      expect(hub.right, lessThanOrEqualTo(width), reason: 'width $width');
      expect(
        hub.bottom,
        lessThanOrEqualTo(PortalCircuitLayout.height),
        reason: 'width $width',
      );
      // The switch never covers a filter card.
      for (final slot in layout.slots) {
        expect(hub.overlaps(slot.rect), isFalse,
            reason: 'width $width: hub vs ${slot.flow.name}');
      }
    }
    // With room on a wide circuit the switch leaves the portal disc.
    final wide = PortalCircuitLayout(width: 1200, flows: flowsWith(10));
    expect(
      wide.hubRect.left,
      greaterThan(wide.portalCenter.dx + PortalCircuitLayout.portalRadius),
    );
    // On a narrow circuit it hugs the disc's upper-right rim instead.
    final narrow = PortalCircuitLayout(width: 320, flows: flowsWith(10));
    expect(
      narrow.hubRect.right,
      lessThanOrEqualTo(narrow.rightColumnLeft - PortalCircuitLayout.hubGap),
    );
  });

  test('normal track endpoints stay hidden at the minimum pulse scale', () {
    for (final width in [320.0, 420.0, 1200.0]) {
      final layout = PortalCircuitLayout(width: width, flows: flowsWith(10));
      final portal = layout.portalCenter;
      const hiddenRadius =
          PortalCircuitLayout.minPulse * PortalCircuitLayout.portalRadius;
      for (final slot in layout.slots.where((slot) => !slot.direct)) {
        final from = Offset(
          slot.rect.center.dx < portal.dx
              ? slot.rect.right
              : slot.rect.left,
          slot.rect.center.dy,
        );
        final hit = layout.portalHit(from);
        expect(
          (hit - portal).distance,
          lessThanOrEqualTo(hiddenRadius),
          reason: 'width $width: ${slot.flow.name}',
        );
      }
    }
  });

  test('direct track endpoint is the hub, never the portal', () {
    for (final width in [320.0, 420.0, 1200.0]) {
      final layout = PortalCircuitLayout(
        width: width,
        flows: [
          row('DIRECT', target: PortalFilterTarget.direct),
          row('Social', bps: 1, active: true, target: PortalFilterTarget.direct),
        ],
      );
      final direct = layout.slots.single;
      final hit = layout.hubHit();
      final hub = layout.hubRect;
      // The direct lane plugs into the switch's right side.
      expect(hit.dx, closeTo(hub.right, 0.001), reason: 'width $width');
      expect(hit.dy, closeTo(hub.center.dy, 0.001), reason: 'width $width');
      // Not into the portal: the hub never doubles as the portal's target.
      expect(
        (hit - layout.portalCenter).distance,
        greaterThan(PortalCircuitLayout.portalRadius),
        reason: 'width $width',
      );
      expect(direct.direct, isTrue);
    }
  });

  test('hub outgoing cable exits above the widget bounds', () {
    final layout = PortalCircuitLayout(width: 420, flows: flowsWith(10));
    expect(layout.hubCableFrom.dy, PortalCircuitLayout.hubTop);
    expect(layout.hubCableTo.dy, lessThan(0));
    expect(layout.hubCableTo.dy, -PortalCircuitLayout.cableExit);
    expect(layout.hubCableTo.dx, closeTo(layout.hubRect.center.dx, 0.001));
  });
}
