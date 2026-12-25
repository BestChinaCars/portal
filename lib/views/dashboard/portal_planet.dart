import 'dart:math' as math;
import 'dart:ui';

/// Restrained low-detail planet in the existing porthole style. The opaque
/// disc masks the rear ring; only the lower front arc can cross the surface.
void drawPortalPlanet(
  Canvas canvas, {
  required Offset center,
  required double radius,
  required Color color,
  required bool ring,
  required double rotation,
  required int craters,
}) {
  if (radius <= 0) return;
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.rotate(rotation);
  final disc = Rect.fromCircle(center: Offset.zero, radius: radius);
  final oval = Rect.fromCenter(
    center: Offset.zero,
    width: radius * 3.4,
    height: radius * 1.1,
  );
  final ringPaint = Paint()
    ..color = color.withValues(alpha: 0.8)
    ..style = PaintingStyle.stroke
    ..strokeWidth = math.max(1.0, radius * 0.055);
  if (ring) {
    canvas.save();
    final outsideDisc = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Rect.fromLTWH(-radius * 2, -radius * 2, radius * 4, radius * 4))
      ..addOval(disc);
    canvas.clipPath(outsideDisc);
    canvas.drawOval(oval, ringPaint);
    canvas.restore();
  }
  canvas.drawCircle(Offset.zero, radius, Paint()..color = color);
  canvas.save();
  canvas.clipPath(Path()..addOval(disc));
  canvas.drawCircle(
    Offset(radius * 0.44, -radius * 0.10), radius * 0.83,
    Paint()..color = const Color(0xFF090B17).withValues(alpha: 0.37),
  );
  for (var index = 0; index < craters; index++) {
    final x = radius * (-0.48 + 0.42 * index);
    final y = radius * (index.isEven ? 0.20 : -0.29);
    final r = math.max(0.65, radius * (0.09 + 0.03 * (index % 2)));
    canvas.drawCircle(Offset(x, y), r,
        Paint()..color = const Color(0xFF141426).withValues(alpha: 0.44));
    canvas.drawArc(
      Rect.fromCircle(center: Offset(x, y), radius: r),
      0.2, math.pi * 0.6, false,
      Paint()
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.5, radius * 0.03),
    );
  }
  canvas.restore();
  if (ring) canvas.drawArc(oval, 0, math.pi, false, ringPaint);
  canvas.restore();
}
