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

/// The DIRECT aggregate row (knee rate readout) plus [normals] portal cards.
List<PortalFilterFlow> flowsWith(int normals) => [
  row('DIRECT', target: PortalFilterTarget.direct),
  for (var i = 1; i <= normals; i++) row('Filter$i'),
];

void main() {
  test('the DIRECT aggregate feeds the knee readout and never becomes a card', () {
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
    // The aggregate itself stays out of the card set.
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

  test('portal tracks leave horizontally, use angular knees, and end under the disc', () {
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
        final track = layout.portalTrack(from);
        expect(track, hasLength(4), reason: 'width $width');
        // PCB style: the track leaves the card edge horizontally first.
        expect(track[1].dy, closeTo(from.dy, 0.001), reason: 'width $width');
        if (from.dx < portal.dx) {
          expect(track[1].dx, greaterThan(from.dx), reason: 'width $width');
        } else {
          expect(track[1].dx, lessThan(from.dx), reason: 'width $width');
        }
        final entry = track.last;
        expect(entry, layout.portalHit(from), reason: 'width $width');
        expect(
          (entry - portal).distance,
          lessThanOrEqualTo(hiddenRadius),
          reason: 'width $width: ${slot.flow.name}',
        );
        for (var i = 1; i < track.length; i++) {
          final delta = track[i] - track[i - 1];
          expect(
            delta.dx.abs() < 0.001 || delta.dy.abs() < 0.001 ||
                (delta.dx.abs() - delta.dy.abs()).abs() < 0.001,
            isTrue,
            reason: 'width $width: no curves or arbitrary-angle chords',
          );
        }
      }
    }
  });

  test('portal balls run only with the heavier direction', () {
    const track = <Offset>[Offset(0, 0), Offset(10, 0), Offset(10, 10)];
    PortalFilterFlow flowWith({required int up, required int down}) =>
        PortalFilterFlow(
          name: 'F',
          bytesPerSecond: up + down,
          uploadBytesPerSecond: up,
          downloadBytesPerSecond: down,
          active: true,
          reserved: false,
          target: PortalFilterTarget.portal,
          openConnections: 0,
        );
    // Download from the portal wins -> balls come from the disc into the card.
    expect(
      portalTrackPoints(track, flowWith(up: 100, down: 900)),
      track.reversed.toList(),
    );
    // Upload to the portal wins -> balls leave the card toward the disc.
    expect(portalTrackPoints(track, flowWith(up: 900, down: 100)), track);
    // A tie keeps the upload direction; never both directions at once.
    expect(portalTrackPoints(track, flowWith(up: 500, down: 500)), track);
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

  test('a named direct card keeps the upper-right slot away from the portal disc', () {
    for (final width in [320.0, 420.0, 1200.0]) {
      final layout = PortalCircuitLayout(
        width: width,
        flows: [
          row('DIRECT', target: PortalFilterTarget.direct),
          row('Social', bps: 1, active: true, target: PortalFilterTarget.direct),
        ],
      );
      final direct = layout.slots.single;
      expect(direct.direct, isTrue);
      // The direct card sits in the right column, never on the portal lane.
      expect(direct.rect.left, layout.rightColumnLeft, reason: 'width $width');
      expect(
        (direct.rect.center - layout.portalCenter).distance,
        greaterThan(PortalCircuitLayout.portalRadius),
        reason: 'width $width',
      );
    }
  });
}
