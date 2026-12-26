import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';

PortalFilterFlow row(
  String name, {
  int bps = 0,
  int up = 0,
  int down = 0,
  bool active = false,
  bool reserved = false,
  PortalFilterTarget target = PortalFilterTarget.portal,
}) => PortalFilterFlow(
  name: name,
  bytesPerSecond: bps,
  uploadBytesPerSecond: up,
  downloadBytesPerSecond: down,
  active: active,
  reserved: reserved,
  target: target,
  openConnections: 0,
);

/// The DIRECT aggregate row plus [normals] portal cards.
List<PortalFilterFlow> flowsWith(int normals) => [
  row('DIRECT', target: PortalFilterTarget.direct),
  for (var i = 1; i <= normals; i++) row('Filter$i'),
];

void main() {
  test('the circuit is five rows tall instead of six', () {
    expect(PortalCircuitLayout.height, 212);
    expect(PortalCircuitLayout.leftRows, 5);
    // Five rows fit exactly: the last row's card ends inside the circuit.
    expect(
      PortalCircuitLayout.rowTop +
          (PortalCircuitLayout.leftRows - 1) * PortalCircuitLayout.rowPitch +
          PortalCircuitLayout.cardHeight,
      lessThanOrEqualTo(PortalCircuitLayout.height),
    );
    // A sixth row would not fit anymore.
    expect(
      PortalCircuitLayout.rowTop +
          PortalCircuitLayout.leftRows * PortalCircuitLayout.rowPitch +
          PortalCircuitLayout.cardHeight,
      greaterThan(PortalCircuitLayout.height),
    );
  });

  test(
    'the DIRECT aggregate is the single bottom-right card; named directs stay inside it',
    () {
      final layout = PortalCircuitLayout(
        width: 420,
        flows: [
          row(
            'DIRECT',
            bps: 2048,
            up: 2048,
            active: true,
            target: PortalFilterTarget.direct,
          ),
          row(
            'Social',
            bps: 1024,
            up: 1024,
            active: true,
            target: PortalFilterTarget.direct,
          ),
          row('Work', bps: 512, up: 512, active: true),
        ],
      );
      final slots = layout.slots;
      // The aggregate is a card now; the named direct row is a per-service
      // row inside it, so exactly two cards exist: Work and DIRECT.
      expect(slots, hasLength(2));
      expect(slots.map((slot) => slot.flow.name), ['Work', 'DIRECT']);
      final direct = slots.singleWhere((slot) => slot.direct);
      expect(direct.flow.name, 'DIRECT');
      expect(direct.flow.bytesPerSecond, 2048);
      // Bottom right: right column, last row, inside the 212-px circuit.
      expect(direct.rect.left, layout.rightColumnLeft);
      // A service line makes the card taller while its bottom stays anchored.
      expect(
        direct.rect.top,
        lessThan(
          PortalCircuitLayout.rowTop +
              (PortalCircuitLayout.leftRows - 1) * PortalCircuitLayout.rowPitch,
        ),
      );
      expect(direct.rect.bottom, lessThanOrEqualTo(PortalCircuitLayout.height));
      // No named direct card of its own: Social lives inside the aggregate.
      expect(slots.where((slot) => slot.flow.name == 'Social'), isEmpty);
    },
  );

  test(
    'five ordinary cards fill the left column and overflow stacks above the DIRECT card',
    () {
      final layout = PortalCircuitLayout(
        width: 420,
        flows: [
          row('DIRECT', target: PortalFilterTarget.direct),
          for (var i = 1; i <= 9; i++) row('Filter$i'),
        ],
      );
      final slots = layout.slots;
      // Nine ordinary cards plus the one DIRECT aggregate card.
      expect(slots, hasLength(10));
      // The left column holds at most five ordinary cards, top to bottom.
      for (var i = 0; i < 5; i++) {
        final slot = slots.singleWhere(
          (slot) => slot.flow.name == 'Filter${i + 1}',
        );
        expect(slot.direct, isFalse);
        expect(slot.rect.left, PortalCircuitLayout.cardGap);
        expect(
          slot.rect.top,
          PortalCircuitLayout.rowTop + i * PortalCircuitLayout.rowPitch,
        );
      }
      // Overflow ordinary cards occupy the right column above the DIRECT card.
      for (var i = 5; i < 9; i++) {
        final slot = slots.singleWhere(
          (slot) => slot.flow.name == 'Filter${i + 1}',
        );
        expect(slot.direct, isFalse);
        expect(slot.rect.left, layout.rightColumnLeft);
        expect(
          slot.rect.top,
          PortalCircuitLayout.rowTop + (i - 5) * PortalCircuitLayout.rowPitch,
        );
      }
      // The DIRECT aggregate takes the last right-column row, below the overflow.
      final direct = slots.singleWhere((slot) => slot.direct);
      expect(direct.flow.name, 'DIRECT');
      expect(direct.rect.left, layout.rightColumnLeft);
      expect(
        direct.rect.top,
        PortalCircuitLayout.rowTop +
            (PortalCircuitLayout.leftRows - 1) * PortalCircuitLayout.rowPitch,
      );
      for (final overflow in slots.where(
        (slot) => !slot.direct && slot.rect.left == layout.rightColumnLeft,
      )) {
        expect(overflow.rect.bottom, lessThanOrEqualTo(direct.rect.top));
      }
    },
  );

  test(
    'one name split across direct and portal keeps one card and a DIRECT service row',
    () {
      final layout = PortalCircuitLayout(
        width: 420,
        flows: [
          row('DIRECT', target: PortalFilterTarget.direct),
          row('Social', bps: 2048, up: 2048, active: true),
          row(
            'Social',
            bps: 1024,
            up: 1024,
            active: true,
            target: PortalFilterTarget.direct,
          ),
        ],
      );
      final slots = layout.slots;
      // The portal side keeps its own card; the DIRECT side is a row inside the
      // aggregate card instead of a second card.
      expect(slots, hasLength(2));
      expect(slots.where((slot) => slot.flow.name == 'Social'), hasLength(1));
      final portal = slots.singleWhere((slot) => slot.flow.name == 'Social');
      expect(portal.direct, isFalse);
      expect(portal.rect.left, layout.leftColumnLeft);
      final direct = slots.singleWhere((slot) => slot.direct);
      expect(direct.flow.name, 'DIRECT');
      expect(direct.rect.left, layout.rightColumnLeft);
    },
  );

  test('nine ordinary cards fit beside the anchored DIRECT card', () {
    for (final width in [320.0, 420.0, 1200.0]) {
      final layout = PortalCircuitLayout(width: width, flows: flowsWith(9));
      final slots = layout.slots;
      // Five on the left, four above DIRECT on the right.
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
            reason:
                'width $width: ${slots[a].flow.name} vs ${slots[b].flow.name}',
          );
        }
      }
      final direct = slots.singleWhere((slot) => slot.direct);
      expect(direct.flow.name, 'DIRECT', reason: 'width $width');
      expect(direct.rect.left, layout.rightColumnLeft, reason: 'width $width');
    }
  });

  test(
    'portal tracks leave horizontally, use angular knees, and end under the disc',
    () {
      for (final width in [320.0, 420.0, 1200.0]) {
        final layout = PortalCircuitLayout(width: width, flows: flowsWith(10));
        final portal = layout.portalCenter;
        const hiddenRadius =
            PortalCircuitLayout.minPulse * PortalCircuitLayout.portalRadius;
        for (final slot in layout.slots.where((slot) => !slot.direct)) {
          final from = Offset(
            slot.rect.center.dx < portal.dx ? slot.rect.right : slot.rect.left,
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
              delta.dx.abs() < 0.001 ||
                  delta.dy.abs() < 0.001 ||
                  (delta.dx.abs() - delta.dy.abs()).abs() < 0.001,
              isTrue,
              reason: 'width $width: no curves or arbitrary-angle chords',
            );
          }
        }
      }
    },
  );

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
          slot.rect.center.dx < portal.dx ? slot.rect.right : slot.rect.left,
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

  test(
    'the DIRECT aggregate card keeps the bottom-right corner away from the portal disc',
    () {
      for (final width in [320.0, 420.0, 1200.0]) {
        final layout = PortalCircuitLayout(
          width: width,
          flows: [
            row('DIRECT', target: PortalFilterTarget.direct),
            row(
              'Social',
              bps: 1,
              up: 1,
              active: true,
              target: PortalFilterTarget.direct,
            ),
          ],
        );
        final direct = layout.slots.single;
        expect(direct.direct, isTrue);
        expect(direct.flow.name, 'DIRECT', reason: 'width $width');
        // The aggregate card sits in the bottom-right corner, never on the
        // portal lane.
        expect(
          direct.rect.left,
          layout.rightColumnLeft,
          reason: 'width $width',
        );
        expect(
          direct.rect.bottom,
          PortalCircuitLayout.height - 3,
          reason: 'width $width',
        );
        expect(
          direct.rect.height,
          greaterThan(PortalCircuitLayout.cardHeight),
          reason: 'service row grows the card upward',
        );
        expect(
          (direct.rect.center - layout.portalCenter).distance,
          greaterThan(PortalCircuitLayout.portalRadius),
          reason: 'width $width',
        );
      }
    },
  );
}
