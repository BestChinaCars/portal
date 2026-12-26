import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final space in [false, true]) {
    testWidgets(
      'at least half the stars, including front stars, leave the rim (space=$space)',
      (tester) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: PortalGatewayCore(
                isStart: true,
                suspended: false,
                runTime: 0,
                spaceHeight: space ? 186 : null,
              ),
            ),
          ),
        );
        final paint = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .firstWhere(
              (widget) =>
                  widget.painter.runtimeType.toString() == '_GatewayPainter',
            );
        final dynamic painter = paint.painter;
        final stars = painter.space.stars as List<dynamic>;
        final escaping = stars.where((star) => star.escapes == true).toList();
        expect(escaping.length * 2, stars.length);
        expect(escaping.any((star) => star.front == true), isTrue);
        expect(escaping.any((star) => star.front == false), isTrue);
        expect(
          stars.where((star) => star.escapes == false).length,
          stars.length - escaping.length,
        );
        expect(
          PortalSkyGeometry.starRadius(
            skyRadius: 83,
            depth: 0.99,
            escapes: false,
          ),
          lessThan(83),
          reason: 'the remaining stars keep their clipped inner trajectory',
        );

        // At depth 0.9 the head must already be past the 83-pixel sky radius,
        // not merely have an unclipped stroke that fades at the boundary.
        for (final star in escaping) {
          final distance = PortalSkyGeometry.starRadius(
            skyRadius: 83,
            depth: 0.9,
            escapes: star.escapes as bool,
          );
          expect(distance, greaterThan(83));
        }

        // Record the actual painter into a transparent canvas with room beyond
        // its 168-pixel layout box. Nothing else should paint outside the disc.
        final starPixels = (await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder)..translate(76, 76);
          painter.paint(canvas, Size(168, space ? 186 : 168));
          final image = await recorder.endRecording().toImage(320, 320);
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          var count = 0;
          for (var y = 16; y < 304; y++) {
            for (var x = 16; x < 304; x++) {
              final distance = math.sqrt(
                math.pow(x - 160, 2) + math.pow(y - 160, 2),
              );
              if (space) {
                if (const Rect.fromLTWH(
                  66,
                  66,
                  188,
                  206,
                ).contains(Offset(x.toDouble(), y.toDouble()))) {
                  continue;
                }
              } else if (distance < 94 || distance > 138) {
                continue;
              }
              final index = (y * 320 + x) * 4;
              if (bytes.getUint8(index + 3) > 20 &&
                  bytes.getUint8(index) > 180 &&
                  bytes.getUint8(index + 1) > 180 &&
                  bytes.getUint8(index + 2) > 180) {
                count++;
              }
            }
          }
          image.dispose();
          return count;
        }))!;
        expect(
          starPixels,
          greaterThan(0),
          reason: 'stars must paint beyond the rim',
        );
      },
    );
  }
}
