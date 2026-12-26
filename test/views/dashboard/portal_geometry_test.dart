import 'dart:math' as math;

import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:flutter_test/flutter_test.dart';

/// Seeded epoch-geometry contracts of the portal sky, exercised through the
/// same pure functions the gateway painter calls:
///
///  * a comet's whole path rotates into a fresh rim sector on every epoch,
///    so consecutive passes enter through different edges and one full cycle
///    visits every edge of the porthole;
///  * a planet's heading rotates the same way — consecutive flybys cross the
///    sky in clearly different directions — and a pair is nudged apart at
///    each flyby's start without adjusting the survivor mid-flight;
///  * a planet's colour and size advance deterministically per flyby so it
///    never repeats its own look on the next pass, and identity collisions
///    are resolved at each flyby's start without moving a survivor;
///  * nebulae sway slowly around their base spot with visible displacement.

void main() {
  group('comet entry edges', () {
    test('consecutive epochs never enter through the same sector', () {
      for (var seed = 0.0; seed < 40; seed += 1) {
        var previous = -1;
        final seen = <int>{};
        for (var epoch = 0; epoch < 8; epoch++) {
          final sector = PortalSkyGeometry.sectorOf(
            seed,
            epoch,
            PortalSkyGeometry.cometSectorCount,
            PortalSkyGeometry.cometSectorStride,
          );
          expect(
            sector,
            isNot(previous),
            reason: 'seed $seed epoch $epoch must not reuse sector $previous',
          );
          expect(
            sector,
            inInclusiveRange(0, PortalSkyGeometry.cometSectorCount - 1),
          );
          seen.add(sector);
          previous = sector;
        }
        expect(
          seen.length,
          PortalSkyGeometry.cometSectorCount,
          reason: 'eight epochs must visit all eight rim sectors',
        );
      }
    });

    test('a full cycle enters through every edge of the portal', () {
      // The comet path rotates as a whole — entry spot and travel direction
      // together — so the edge it enters from changes on every pass.
      const comet = (x: 0.72, y: 0.31, dx: 0.9, dy: 0.6);
      for (var seed = 0.0; seed < 25; seed += 1) {
        final quadrants = <int>{};
        int? previousQuadrant;
        for (var epoch = 0; epoch < 8; epoch++) {
          final path = PortalSkyGeometry.cometPath(
            seed: seed,
            epoch: epoch,
            x: comet.x,
            y: comet.y,
            dx: comet.dx,
            dy: comet.dy,
          );
          final angle = math.atan2(path.start.dy, path.start.dx);
          final quadrant =
              (((angle + 2 * math.pi) % (2 * math.pi)) ~/ (math.pi / 2))
                  .toInt();
          expect(
            quadrant,
            isNot(previousQuadrant),
            reason: 'seed $seed epoch $epoch must enter a fresh edge',
          );
          quadrants.add(quadrant);
          previousQuadrant = quadrant;
        }
        expect(
          quadrants.length,
          4,
          reason: 'eight epochs must enter through all four edges',
        );
      }
    });
  });

  group('planet directions', () {
    test('consecutive flybys change direction by at least a quarter turn', () {
      for (var seed = 0.0; seed < 40; seed += 1) {
        for (var epoch = 0; epoch < 24; epoch++) {
          final here = PortalSkyGeometry.planetHeadingRotation(seed, epoch);
          final next = PortalSkyGeometry.planetHeadingRotation(seed, epoch + 1);
          final delta = PortalSkyGeometry.angularDistance(here, next);
          expect(
            delta,
            greaterThanOrEqualTo(math.pi / 2),
            reason:
                'seed $seed epochs $epoch and ${epoch + 1} '
                'are only $delta apart',
          );
        }
      }
    });

    test('eight flybys spread across the whole circle', () {
      for (var seed = 0.0; seed < 25; seed += 1) {
        final sectors = {
          for (var epoch = 0; epoch < 8; epoch++)
            PortalSkyGeometry.sectorOf(
              seed,
              epoch,
              PortalSkyGeometry.planetSectorCount,
              PortalSkyGeometry.planetSectorStride,
            ),
        };
        expect(
          sectors.length,
          PortalSkyGeometry.planetSectorCount,
          reason: 'eight flybys must cover all eight directions',
        );
      }
    });

    test('two planets flying together are kept a quarter turn apart', () {
      // Whatever headings two simultaneously visible planets would take, the
      // second is nudged until the pair is clearly separated.
      final resolved = PortalSkyGeometry.resolvePlanetHeading(
        heading: 0.4,
        taken: [0.3],
      );
      expect(
        PortalSkyGeometry.angularDistance(resolved, 0.3),
        greaterThanOrEqualTo(math.pi / 2),
      );

      // A heading that is already far enough stays untouched.
      final kept = PortalSkyGeometry.resolvePlanetHeading(
        heading: 0.3 + math.pi,
        taken: [0.3],
      );
      expect(
        PortalSkyGeometry.angularDistance(kept, 0.3),
        greaterThanOrEqualTo(math.pi / 2),
      );
    });
  });

  group('planet colour and size', () {
    test('a planet never repeats its colour on the next flyby', () {
      for (var seed = 0.0; seed < 40; seed += 1) {
        for (var epoch = 0; epoch < 24; epoch++) {
          expect(
            PortalSkyGeometry.planetColorIndex(seed, epoch),
            isNot(PortalSkyGeometry.planetColorIndex(seed, epoch + 1)),
            reason: 'seed $seed epoch $epoch',
          );
        }
      }
    });

    test('a planet never repeats its size on the next flyby', () {
      for (var seed = 0.0; seed < 40; seed += 1) {
        for (var epoch = 0; epoch < 24; epoch++) {
          expect(
            PortalSkyGeometry.planetSizeIndex(seed, epoch),
            isNot(PortalSkyGeometry.planetSizeIndex(seed, epoch + 1)),
            reason: 'seed $seed epoch $epoch',
          );
        }
      }
    });

    test('every palette colour appears over five flybys', () {
      for (var seed = 0.0; seed < 25; seed += 1) {
        final colors = {
          for (
            var epoch = 0;
            epoch < PortalSkyGeometry.planetPaletteLength;
            epoch++
          )
            PortalSkyGeometry.planetColorIndex(seed, epoch),
        };
        expect(colors.length, PortalSkyGeometry.planetPaletteLength);
      }
    });

    test('identity resolution separates collisions at flyby start', () {
      // The half-cycle stagger means the second planet starts in an epoch
      // equal to or one ahead of the first; resolve both dimensions there.
      final seeds = <double>[3.1, 819.7, 5123.4, 90.2];
      for (var epoch = 0; epoch < 40; epoch++) {
        final taken = <({int color, int size})>[];
        for (var i = 0; i < seeds.length; i++) {
          final offset = i % 2;
          final identity = PortalSkyGeometry.resolvePlanetIdentity(
            color: PortalSkyGeometry.planetColorIndex(seeds[i], epoch + offset),
            size: PortalSkyGeometry.planetSizeIndex(seeds[i], epoch + offset),
            taken: taken,
          );
          for (final other in taken) {
            expect(
              identity.color,
              isNot(other.color),
              reason: 'epoch $epoch planet $i',
            );
            expect(
              identity.size,
              isNot(other.size),
              reason: 'epoch $epoch planet $i',
            );
          }
          taken.add(identity);
        }
      }
    });
  });

  group('flyby geometry', () {
    const near = (angle: 0.3, z: 0.12, speed: 0.8, seed: 1.0);
    const survivor = (angle: 0.3, z: 0.56, speed: 0.7, seed: 2.0);
    const skyR = 83.0;

    test('a departing planet keeps its size and travels clear of the rim', () {
      final planets = [near];
      // 0.135 is the painter's depth rate per second.
      final inside = PortalSkyGeometry.planetFlyby(
        planets: planets,
        index: 0,
        turn: (0.78 - near.z) / (0.135 * near.speed),
        skyRadius: skyR,
      );
      final crossing = PortalSkyGeometry.planetFlyby(
        planets: planets,
        index: 0,
        turn: (0.9 - near.z) / (0.135 * near.speed),
        skyRadius: skyR,
      );
      final end = PortalSkyGeometry.planetFlyby(
        planets: planets,
        index: 0,
        turn: (0.999 - near.z) / (0.135 * near.speed),
        skyRadius: skyR,
      );
      expect(inside.center.distance, lessThan(skyR));
      expect(inside.radius, greaterThan(8));
      expect(crossing.center.distance, greaterThan(skyR));
      expect(crossing.radius, greaterThanOrEqualTo(inside.radius));
      // Even the widest ring must be fully outside the porthole at rollover.
      expect(end.center.distance - end.radius * 1.7, greaterThan(skyR));
    });

    test('the survivor does not jump when its neighbour rolls over', () {
      final planets = [near, survivor];
      final exitTurn = (1 - near.z) / (0.135 * near.speed);
      final before = PortalSkyGeometry.planetFlyby(
        planets: planets,
        index: 1,
        turn: exitTurn - 1 / 60,
        skyRadius: skyR,
      );
      final after = PortalSkyGeometry.planetFlyby(
        planets: planets,
        index: 1,
        turn: exitTurn + 1 / 60,
        skyRadius: skyR,
      );
      expect(before.epoch, after.epoch);
      expect((after.center - before.center).distance, lessThan(2));
      expect((after.radius - before.radius).abs(), lessThan(1));
      expect(after.heading, before.heading);
      expect(after.size, before.size);
      expect(after.color, before.color);
    });

    test('the survivor is independent of the departing planet visibility', () {
      final planets = [near, survivor];
      final exitTurn = (1 - near.z) / (0.135 * near.speed);
      for (var frame = -5; frame <= 5; frame++) {
        final turn = exitTurn + frame / 60;
        final current = PortalSkyGeometry.planetFlyby(
          planets: planets,
          index: 1,
          turn: turn,
          skyRadius: skyR,
        );
        final next = PortalSkyGeometry.planetFlyby(
          planets: planets,
          index: 1,
          turn: turn + 1 / 60,
          skyRadius: skyR,
        );
        expect((next.center - current.center).distance, lessThan(2));
        expect((next.radius - current.radius).abs(), lessThan(1));
      }
    });
  });

  group('nebula drift', () {
    test('the slowest generated nebula moves visibly over eight seconds', () {
      const skyR = 83.0;
      for (var phase = 0.0; phase < math.pi * 2; phase += 0.2) {
        Offset at(double turn) =>
            PortalSkyGeometry.nebulaSpot(
              x: 0,
              y: 0,
              phase: phase,
              speed: PortalSkyGeometry.nebulaMinSpeed,
              amplitude: PortalSkyGeometry.nebulaMinAmplitude,
              turn: turn,
            ) *
            (skyR * 0.8);
        expect(
          (at(8) - at(0)).distance,
          greaterThan(4),
          reason: 'phase $phase should move by visible pixels',
        );
        expect(
          (at(1 / 60) - at(0)).distance,
          lessThan(0.1),
          reason: 'individual frames must stay calm',
        );
      }
    });
    test('nebulae sway gently and stay near their base spot', () {
      const spot = (x: 0.4, y: -0.25, phase: 1.2, speed: 0.06, amplitude: 0.07);
      Offset at(double turn) => PortalSkyGeometry.nebulaSpot(
        x: spot.x,
        y: spot.y,
        phase: spot.phase,
        speed: spot.speed,
        amplitude: spot.amplitude,
        turn: turn,
      );
      final origin = at(0);
      const base = Offset(0.4, -0.25);
      var moved = false;
      for (var turn = 0.0; turn <= 240; turn += 3) {
        final p = at(turn);
        expect(
          (p - base).distance,
          lessThanOrEqualTo(0.11),
          reason: 'a nebula must stay near its base spot',
        );
        expect(p.dx.abs(), lessThanOrEqualTo(0.9));
        expect(p.dy.abs(), lessThanOrEqualTo(0.9));
        if ((p - origin).distance > 0.001) moved = true;
      }
      expect(moved, isTrue, reason: 'the nebula must actually move');
      // Gentle: the drift over a few seconds is a small fraction of the rim.
      expect((at(4) - at(0)).distance, lessThan(0.02));
    });
  });

  group('ring preservation', () {
    test('ring-bearing flybys keep appearing across the epochs', () {
      var withRing = 0;
      const total = 160;
      for (var seed = 0.0; seed < 10; seed += 1) {
        for (var epoch = 0; epoch < 16; epoch++) {
          if (PortalSkyGeometry.planetHasRing(seed, epoch)) withRing++;
        }
      }
      expect(
        withRing,
        greaterThan(0),
        reason: 'the Saturn ring must never disappear from the sky',
      );
      expect(
        withRing,
        lessThan(total),
        reason: 'and it stays an occasional feature, not a uniform one',
      );
    });
  });
}
