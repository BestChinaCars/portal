import 'dart:math' as math;

import 'package:fl_clash/ui/portal_palette.dart';
import 'package:material_ui/material_ui.dart';

/// Only descendants of the Space hero use its dark palette. Dialogs and other
/// routes keep the app's selected brightness and ordinary controls.
class PortalSpaceScope extends InheritedWidget {
  const PortalSpaceScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PortalSpaceScope>() != null;

  @override
  bool updateShouldNotify(PortalSpaceScope oldWidget) => false;
}

/// The portal's three strokes and the space between them share one outline.
/// In the reference the stroke is about one fifth of the gateway width.
class PortalGlyph {
  PortalGlyph(this.bounds)
    : opening = Rect.fromLTRB(
        bounds.left + bounds.width * .195,
        bounds.top + bounds.width * .21,
        bounds.right - bounds.width * .195,
        bounds.bottom,
      );

  final Rect bounds;
  final Rect opening;

  Path get frame => Path()
    ..moveTo(bounds.left, bounds.bottom)
    ..lineTo(bounds.left, bounds.top)
    ..lineTo(bounds.right, bounds.top)
    ..lineTo(bounds.right, bounds.bottom)
    ..lineTo(opening.right, opening.bottom)
    ..lineTo(opening.right, opening.top)
    ..lineTo(opening.left, opening.top)
    ..lineTo(opening.left, opening.bottom)
    ..close();
}

/// The static halo and perspective rays sit behind the interactive circuit.
/// Kept in a separate repaint boundary so the sky clock never redraws them.
class PortalStagePainter extends CustomPainter {
  const PortalStagePainter({required this.gate, required this.lit});

  static const floorDepth = 540.0;
  final Rect gate;
  final bool lit;

  @override
  void paint(Canvas canvas, Size size) {
    final glyph = PortalGlyph(gate);
    final frame = glyph.frame;
    final w = gate.width;
    final cx = gate.center.dx;
    final y = gate.bottom;
    final paint = Paint();

    // Scatter small squares on a grid, denser and brighter at the jambs.
    // Always use the same seed across layouts, themes and traffic changes.
    final random = math.Random(322);
    final step = w / 32;
    final pixels = Paint()..isAntiAlias = false;
    for (var i = 0; i < 220; i++) {
      final side = random.nextBool() ? 1 : -1;
      final distance = math.pow(random.nextDouble(), 2) * 9;
      final top = random.nextDouble() < .32;
      final x = top
          ? cx + side * step * random.nextInt(23)
          : cx + side * step * (16 + distance.floor());
      final dy = top
          ? gate.top - step * (distance.floor() + .5)
          : y - step * random.nextInt((gate.height / step).ceil());
      if (dy < step || dy > y - step) continue;
      final edge = (1 - distance / 9).clamp(0.0, 1.0);
      final size = step * (.5 + random.nextDouble() * 1.1);
      final color = Color.lerp(
        const Color(0xff7700f5),
        const Color(0xffe15cff),
        edge * edge,
      )!;
      pixels.color = color.withValues(
        alpha: (lit ? .32 : .11) + edge * (lit ? .62 : .26),
      );
      canvas.drawRect(
        Rect.fromCenter(center: Offset(x, dy), width: size, height: size),
        pixels,
      );
    }
    for (final (sigma, color) in const [
      (26.0, Color(0xff7400ff)),
      (11.0, Color(0xffa500ff)),
      (4.0, Color(0xffee43ff)),
    ]) {
      paint
        ..color = color.withValues(alpha: lit ? .95 : .42)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);
      canvas.drawPath(frame, paint);
    }
    paint.maskFilter = null;

    // Project the jambs and the blue doorway onto the floor. All bands
    // share one vanishing point; the outer ones leave the viewport.
    final depth = math.min(floorDepth, size.height - y);
    if (depth <= 0) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    for (final (left, right, color) in const [
      (-.94, -.50, 0x502f008c),
      (-.50, -.36, 0x967031ff),
      (-.36, -.305, 0x756345ff),
      (-.305, -.16, 0x921438ff),
      (-.16, .16, 0x754a64ff),
      (.16, .305, 0x921438ff),
      (.305, .36, 0x756345ff),
      (.36, .50, 0x967031ff),
      (.50, .94, 0x502f008c),
    ]) {
      final far = w + depth * 3;
      final band = Path()
        ..moveTo(cx + w * left, y)
        ..lineTo(cx + w * right, y)
        ..lineTo(cx + far * right, y + depth)
        ..lineTo(cx + far * left, y + depth)
        ..close();
      final tint = Color(color);
      paint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          tint.withValues(alpha: tint.a * (lit ? .86 : .3)),
          tint.withValues(alpha: lit ? .12 : .04),
          tint.withValues(alpha: 0),
        ],
        stops: const [0, .28, 1],
      ).createShader(Rect.fromLTWH(0, y, size.width, depth));
      canvas.drawPath(band, paint);
    }

    // A few squares scatter across the first stretch of reflected light.
    for (var i = 0; i < 32; i++) {
      final unit = random.nextDouble() - .5;
      final distance = random.nextDouble() * 9;
      final x = cx + unit * (w + 4 * step * distance);
      final tint = unit.abs() < .28 ? PortalPalette.cyan : PortalPalette.violet;
      pixels.color = tint.withValues(
        alpha: (1 - distance / 12) * (lit ? .64 : .22),
      );
      canvas.drawRect(
        Rect.fromLTWH(x, y + step * distance.floor(), step, step),
        pixels,
      );
    }
    canvas.translate(cx, y);
    // Keep the bright part of the reflection above the elapsed time.
    canvas.scale(1, .17);
    final glow = Rect.fromCircle(center: Offset.zero, radius: w * .67);
    final light = lit ? PortalPalette.cyan : PortalPalette.violet;
    paint.shader = RadialGradient(
      colors: [
        light,
        light.withValues(alpha: .64),
        const Color(0x651F67FF),
        const Color(0x001F67FF),
      ],
      stops: const [0, .35, .62, 1],
    ).createShader(glow);
    canvas.drawRect(glow, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(PortalStagePainter oldDelegate) =>
      oldDelegate.gate != gate || oldDelegate.lit != lit;
}
