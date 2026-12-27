part of 'portal_stage.dart';

/// Normalized approach: 0 is deep background, 1 is beside the viewer.
/// Keep the far worlds legible, but softer and cooler than nearby ones.
({double opacity, double tint, double glow}) portalPlanetDepthHaze(double z) {
  final far = 1 - z.clamp(0.0, 1.0);
  return (opacity: 1 - .22 * far, tint: .23 * far, glow: .16 * far);
}

/// Fade the entire world, including its halo and rings, as its body exits.
/// Normalize by the smaller of its diameter and the viewport extent so a
/// close-up that fills the viewport stays fully opaque.
double portalPlanetBodyVisibility(Offset center, double radius, Rect viewport) {
  final left = math.max(center.dx - radius, viewport.left);
  final right = math.min(center.dx + radius, viewport.right);
  final top = math.max(center.dy - radius, viewport.top);
  final bottom = math.min(center.dy + radius, viewport.bottom);
  final visibleX = ((right - left) / math.min(2 * radius, viewport.width))
      .clamp(0.0, 1.0);
  final visibleY = ((bottom - top) / math.min(2 * radius, viewport.height))
      .clamp(0.0, 1.0);
  return visibleX * visibleY;
}

/// A foreshortened, inclined dust plane, in planet-local coordinates.
Rect portalSaturnRingPlane(double radius) => Rect.fromCenter(
  center: Offset.zero,
  width: 4.2 * radius,
  height: 1.7 * radius,
);

/// Deep-space layers follow the camera gently, less than the foreground.
Offset portalDeepSpaceParallax(Offset look, double depth) =>
    look * (4 + 12 * depth.clamp(0.0, 1.0));

Offset portalNebulaCenter(double phase, int layer, Offset look) =>
    Offset(
      100 + 105 * math.sin(phase + layer * .73),
      145 + 117 * math.cos(phase * .77 + layer * .83),
    ) +
    portalDeepSpaceParallax(look, (layer + 1) / 8);

/// Camera distance integrates speed, so a change of rate never teleports objects.
class PortalTravel {
  static final codes = portalAtlas.keys.toSet();
  Offset look = Offset.zero;
  double distance = 0, speed = .18;
  void advance(double dt, int bytesPerSecond) {
    final target =
        .18 +
        3.3 *
            (math.log(1 + math.max(0, bytesPerSecond) / 32768) / math.log(1025))
                .clamp(0.0, 1.0);
    final step = dt.clamp(0.0, .10);
    speed +=
        (target - speed) *
        (1 - math.exp(-step / (target > speed ? .46 : 1.28)));
    distance += speed * step;
  }

  static final _rng = math.Random(68473);
  static final _stars = List.generate(185, (i) {
    final a = _rng.nextDouble() * 2 * math.pi;
    return (
      dx: math.cos(a),
      dy: math.sin(a),
      phase: _rng.nextDouble(),
      depth: .045 + .78 * _rng.nextDouble(),
      drift: .125 + .105 * _rng.nextDouble(),
      big: _rng.nextDouble() < .14,
    );
  });
  static final _dust = List.generate(160, (i) {
    final f = _rng.nextDouble();
    final a = f * 5.2 + (i.isOdd ? math.pi : 0) + (_rng.nextDouble() - .5) * .8;
    return Offset(56 * f * math.cos(a), 56 * f * math.sin(a));
  });
  static const _worlds = [
    [Color(0xffffcc83), Color(0xff9f463a), Color(0xffffe2ac)],
    [Color(0xff61ffdd), Color(0xff105880), Color(0xff9bfff2)],
    [Color(0xffff9fd8), Color(0xff742894), Color(0xffffc4fe)],
    [Color(0xff92acff), Color(0xff3839b6), Color(0xffb6eaff)],
    [Color(0xfffc8b51), Color(0xff9f2849), Color(0xffffb684)],
    [Color(0xffbb95ff), Color(0xff6937a4), Color(0xffe6d5ff)],
  ];
  void paint(Canvas c, {double time = 0}) {
    final b = Paint()..strokeCap = StrokeCap.round;
    final apex = Offset(
      100 + look.dx * 22 + 11 * math.sin(distance * .41),
      146 + look.dy * 27 + 7 * math.sin(distance * .27),
    );
    const area = Rect.fromLTWH(0, 0, 200, 300);
    c.drawRect(
      area,
      b
        ..shader = ui.Gradient.radial(
          apex,
          166,
          const [
            Color(0xff2e3e96),
            Color(0xff171653),
            Color(0xff080e47),
            Color(0xff123e9d),
          ],
          [0, .32, .76, 1],
        ),
    );
    b.shader = null;
    // Background drifts independently of foreground velocity.
    final far = time * .042 + distance * .013;
    for (int j = 0; j < 7; j++) {
      final o = portalNebulaCenter(far, j, look);
      c.save();
      c.translate(o.dx, o.dy);
      c.rotate(-.64 + .3 * math.sin(far + j));
      c.scale(1, .52);
      c.drawCircle(
        Offset.zero,
        106,
        b
          ..shader = ui.Gradient.radial(Offset.zero, 106, [
            const [
              Color(0x99512ee6),
              Color(0x885a1c96),
              Color(0x77962db7),
              Color(0x77168edc),
            ][j % 4],
            const Color(0x00050842),
          ]),
      );
      c.restore();
    }
    for (int j = 0; j < 2; j++) {
      final shift = portalDeepSpaceParallax(look, .5 + .2 * j);
      c.save();
      c.translate(
        100 + 82 * math.cos(far + j * 3.1) + shift.dx,
        154 + 101 * math.sin(far * .87 + j * 3.3 - .9) + shift.dy,
      );
      c.rotate(-.61 + j * 1.25);
      c.scale(j == 0 ? 1.12 : .66, j == 0 ? .46 : .32);
      c.drawCircle(
        Offset.zero,
        60,
        b
          ..shader = ui.Gradient.radial(
            Offset.zero,
            60,
            const [Color(0xfff9efff), Color(0xa6c0aaff), Color(0x005346cb)],
            [0, .21, 1],
          ),
      );
      c.rotate(far * .52);
      b
        ..shader = null
        ..color = const Color(0x92e1d8ff)
        ..strokeWidth = 1.65;
      c.drawPoints(ui.PointMode.points, _dust, b);
      c.restore();
    }
    void stars(bool near) {
      for (final s in _stars) {
        if ((s.depth > .52) != near) continue;
        final phase = distance * s.drift + s.phase;
        final z = phase % 1;
        final radius = s.depth * 110 / (1.14 - z);
        final v = Offset(s.dx, s.dy);
        final head = apex + v * radius;
        if (!area.inflate(18).contains(head)) continue;
        final opacity =
            (z * 5).clamp(0.0, 1.0) * (1 - z).clamp(0.0, .08) * 12.5;
        final tail = apex + v * (s.depth * 110 / (1.14 - z + .015 * speed));
        final w = (s.big ? 1.55 : .64) + .86 * z;
        c.drawLine(
          tail,
          head,
          b
            ..strokeWidth = w
            ..color = Color.fromRGBO(116, 203, 255, opacity * .62),
        );
        c.drawCircle(
          head,
          w * .62,
          b..color = Color.fromRGBO(231, 251, 255, opacity),
        );
      }
    }

    stars(false);
    for (int j = 0; j < 2; j++) {
      final u = distance / 10 + (j == 0 ? .58 : .10);
      final z = u % 1;
      final angle = (j == 0 ? -.51 : 2.22) + u.floor() * 2.17;
      final scale = 1 / (1.09 - z);
      final tint = _worlds[(2 * u.floor() + j) % _worlds.length];
      final o = apex + Offset(math.cos(angle), math.sin(angle)) * 27 * scale;
      final r = (j == 0 ? 16 : 10) * scale;
      final visibility = portalPlanetBodyVisibility(o, r, area);
      if (visibility == 0) continue;
      final a = (z * 7).clamp(0.0, 1.0) * visibility;
      final haze = portalPlanetDepthHaze(z);
      final planetAlpha = a * haze.opacity;
      const mist = Color(0xff9bbce5);
      final light = Color.lerp(tint[0], mist, haze.tint)!;
      final shadow = Color.lerp(tint[1], mist, haze.tint)!;
      final rim = Color.lerp(tint[2], mist, haze.tint)!;
      c.save();
      c.translate(o.dx, o.dy);
      c.rotate(-.36);
      // A diffuse blue halo sits behind each world; the same painter and
      // visual clock own it, with no blur filter or offscreen layer.
      c.drawCircle(
        Offset.zero,
        r * 2.2,
        b
          ..style = PaintingStyle.fill
          ..color = const Color(0xffffffff)
          ..shader = ui.Gradient.radial(Offset.zero, r * 2.2, [
            mist.withValues(alpha: a * haze.glow),
            const Color(0x00050842),
          ]),
      );
      b.shader = null;
      final ring = j == 0 ? portalSaturnRingPlane(r) : null;
      final dustPlane = j == 0
          ? Rect.fromCenter(
              center: Offset.zero,
              width: 3.8 * r,
              height: 1.53 * r,
            )
          : null;
      b.style = PaintingStyle.stroke;
      if (ring != null && dustPlane != null) {
        b
          ..strokeWidth = .28 * r
          ..color = rim.withValues(alpha: .34 * planetAlpha);
        c.drawArc(dustPlane, math.pi, math.pi, false, b);
        b
          ..strokeWidth = 1.6
          ..color = rim.withValues(alpha: .9 * planetAlpha);
        c.drawArc(ring, math.pi, math.pi, false, b);
      }
      b.style = PaintingStyle.fill;
      c.drawCircle(
        Offset.zero,
        r,
        b
          ..shader = ui.Gradient.radial(
            Offset(-r * .38, -r * .54),
            r * 1.46,
            [
              light.withValues(alpha: planetAlpha),
              shadow.withValues(alpha: planetAlpha),
              Color.fromRGBO(10, 9, 65, planetAlpha),
            ],
            [0, .64, 1],
          ),
      );
      b
        ..shader = null
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..color = rim.withValues(alpha: planetAlpha);
      for (int k = 0; k < 32; k++) {
        c.drawArc(
          Rect.fromCircle(center: Offset.zero, radius: r),
          k * math.pi / 16,
          .129,
          false,
          b,
        );
      }
      if (ring != null && dustPlane != null) {
        b
          ..strokeWidth = .28 * r
          ..color = rim.withValues(alpha: .34 * planetAlpha);
        c.drawArc(dustPlane, 0, math.pi, false, b);
        b
          ..strokeWidth = 1.6
          ..color = rim.withValues(alpha: .9 * planetAlpha);
        c.drawArc(ring, 0, math.pi, false, b);
      }
      b.style = PaintingStyle.fill;
      c.restore();
    }
    stars(true);
    _veil(c, time, false, look);
  }
}

void _veil(Canvas c, double t, bool city, Offset look) {
  final b = Paint();
  b.blendMode = BlendMode.plus;
  for (int edge = 0; edge < 4; edge++) {
    c.save();
    if (edge.isOdd) {
      c.translate(200, 300);
      c.rotate(math.pi);
    }
    if (edge > 1) {
      c.translate(200, 0);
      c.rotate(math.pi / 2);
    }
    final length = edge > 1 ? 200.0 : 300.0;
    final width = 34 + 6 * math.sin(t * 1.9 + edge);
    c.drawRect(
      Rect.fromLTWH(0, 0, width, length),
      b
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(width, 0),
          const [Color(0xdd4efaff), Color(0x711292ff), Color(0x001152ff)],
          [0, .22, 1],
        ),
    );
    b.shader = null;
    for (int j = 0; j < 18; j++) {
      final phase =
          t * (.34 + .31 * ((j * .359 + edge * .2) % 1)) +
          j * .735 +
          edge * .42;
      final f = phase % 1;
      final y = (j * 71.37 + edge * 17 + phase.floor() * 35) % length;
      final o = Offset(3 + f * (12 + 26 * (j * .31 % 1)), y);
      final a = math.sin(math.pi * f);
      c.drawRect(
        Rect.fromCircle(center: o, radius: 2 + (j % 4) * .85),
        b..color = Color.fromRGBO(59, 196, 255, a * .78),
      );
    }
    c.restore();
  }
  for (int n = 0; n < 48; n++) {
    final phase = t * (.25 + .24 * (n * .371 % 1)) + n * .618;
    final age = phase % 1;
    final x = (n * 31.37 + phase.floor() * 73) % 200;
    final y = (n * 71.72 + phase.floor() * 39) % 300;
    final o = Offset(x + 7 * age, y - 22 * age) + look * 19;
    final a =
        math.pow(math.sin(age * math.pi), 6).toDouble() * (city ? .88 : .66);
    final r = 1.4 + (n % 4) * .47;
    c.drawRect(
      Rect.fromCircle(center: o, radius: r),
      b..color = Color.fromRGBO(139, 247, 255, a),
    );
    if (n % 4 == 0) {
      b
        ..strokeWidth = 1
        ..color = Color.fromRGBO(220, 255, 255, a);
      c.drawLine(o - Offset(7 * a, 0), o + Offset(7 * a, 0), b);
      c.drawLine(o - Offset(0, 10 * a), o + Offset(0, 10 * a), b);
    }
  }
  c.drawRect(
    const Rect.fromLTWH(0, 0, 200, 300),
    b
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..color = const Color(0x883edfff),
  );
}

void _city(Canvas c, double t, String country, Offset look) {
  final i = const {'US': 0, 'FR': 1, 'RU': 2}[country] ?? 3;
  // Stagger view changes. Scene motion keeps its absolute phase during blends.
  const ends = [33, 75, 111, 158, 197, 241, 277, 320, 359, 403];
  final local = t % 403;
  final shot = ends.indexWhere((v) => local < v);
  final x = ((local - ends[shot] + 3.6) / 3.6).clamp(0.0, 1.0);
  _view(c, t, i, shot, country, look);
  if (x > 0) {
    c.saveLayer(
      const Rect.fromLTWH(0, 0, 200, 300),
      Paint()..color = Color.fromRGBO(255, 255, 255, x * x * (3 - 2 * x)),
    );
    _view(c, t, i, (shot + 1) % ends.length, country, look);
    c.restore();
  }
  _veil(c, t, true, look);
}

void _view(Canvas c, double t, int i, int shot, String country, Offset look) {
  final alt = shot.isOdd;
  final pan =
      .66 * math.sin(t * .137 + shot * 1.73) + .34 * math.sin(t * .322 + shot);
  final dusk = .5 + .5 * math.sin(t * .062 + shot * .23);
  final zoom = 1 + .09 * (1 + math.sin(t * .098 + shot * 1.61));
  c.save();
  c.translate(100, 155);
  c.scale(zoom);
  c.translate(-100, -155);

  const bounds = Rect.fromLTWH(0, 0, 200, 300);
  c.drawRect(
    bounds,
    Paint()
      ..shader = ui.Gradient.radial(
        Offset(104 + pan * 3 + look.dx * 3, 181 + look.dy * 3),
        155,
        [
          Color.lerp(const Color(0xff9afaff), const Color(0xffffb9dc), dusk)!,
          Color.lerp(const Color(0xff398aee), const Color(0xff7442cf), dusk)!,
          const Color(0xff101761),
        ],
        [0, .64, 1],
      ),
  );
  final ink = Paint();
  c.drawCircle(
    Offset((alt ? 49 : 143) + pan * 5, 85 + 13 * math.cos(t * .063)),
    23,
    ink..color = const Color(0x779dfaff),
  );
  for (int n = 0; n < 6; n++) {
    final y = 47 + n * 21.0;
    final x = (t * (3 + n * .72) + n * 77) % 310 - 85;
    c.drawRSuperellipse(
      ui.RSuperellipse.fromRectAndRadius(
        Rect.fromLTWH(x, y, 48 + n * 6, 4),
        const Radius.circular(2),
      ),
      ink..color = const Color(0x3165eaff),
    );
  }
  void buildings(double shift, double base, Color tone, int seed) {
    for (int n = 0; n < 24; n++) {
      final x = n * 12.0 - 42 + shift;
      final y = base + (n * seed % 41);
      c.drawRect(Rect.fromLTWH(x, y, 13, 300 - y), ink..color = tone);
      for (int k = 0; k < 4; k++) {
        if ((n * 9 + k * 7) % 5 < 2) {
          c.drawRect(
            Rect.fromLTWH(x + 3, y + 5 + k * 8, 3, 3),
            ink
              ..color = Color.fromRGBO(
                127,
                221,
                255,
                .32 + .24 * math.sin(n + t + k),
              ),
          );
        }
      }
    }
  }

  buildings(
    pan * 4 + look.dx * 5,
    139 + look.dy * 4,
    const Color(0xff4376c5),
    23,
  );
  buildings(
    pan * 9 + look.dx * 9,
    162 + look.dy * 7,
    const Color(0xff2a459f),
    17,
  );
  c.save();
  c.translate(14 * pan + look.dx * 13, look.dy * 10);
  void rect(double x, double y, double w, double h) =>
      c.drawRect(Rect.fromLTWH(x, y, w, h), ink);
  void poly(List<double> v) {
    final p = Path()..moveTo(v[0], v[1]);
    for (int n = 2; n < v.length; n += 2) {
      p.lineTo(v[n], v[n + 1]);
    }
    c.drawPath(p..close(), ink);
  }

  ink.color = const Color(0xff131455);
  final recipe = portalAtlas[country]?[alt ? 1 : 0].$2;
  if (recipe != null && recipe != 'original') {
    _landmark(c, recipe);
  } else if (alt && i == 1) {
    // Arc de Triomphe
    final arch = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(const Rect.fromLTWH(36, 101, 128, 119))
      ..moveTo(72, 221)
      ..lineTo(72, 167)
      ..cubicTo(72, 126, 128, 126, 128, 167)
      ..lineTo(128, 221)
      ..close();
    c.drawPath(arch, ink);
    rect(31, 96, 138, 9);
    rect(34, 80, 132, 13);
    rect(40, 90, 120, 9);
    ink.color = const Color(0xff5655aa);
    for (int n = 0; n < 12; n++) {
      rect(41 + n * 10.0, 84, 7, 5);
    }
    for (final x in [41.0, 134.0]) {
      rect(x, 120, 25, 5);
      rect(x + 5, 137, 15, 51);
      rect(x, 190, 25, 5);
    }
  } else if (alt && i == 0) {
    // Golden Gate Bridge
    for (final x in [43.0, 157.0]) {
      rect(x - 12, 80, 6, 141);
      rect(x + 6, 80, 6, 141);
      for (int k = 0; k < 6; k++) {
        rect(x - 9, 88 + k * 18.0, 18, 4);
      }
    }
    rect(-24, 178, 250, 10);
    final cable = Path()
      ..moveTo(-28, 165)
      ..quadraticBezierTo(12, 150, 43, 84)
      ..quadraticBezierTo(100, 227, 157, 84)
      ..quadraticBezierTo(188, 150, 228, 165);
    c.drawPath(
      cable,
      Paint()
        ..color = ink.color
        ..strokeWidth = 4
        ..style = PaintingStyle.stroke,
    );
    for (int k = -5; k <= 5; k++) {
      final y = 155 - 2.2 * k * k;
      rect(99 + k * 10.0, y, 2, 180 - y);
    }
  } else if (alt && i == 2) {
    // Spasskaya tower
    rect(67, 132, 66, 90);
    rect(61, 131, 78, 9);
    rect(76, 102, 48, 31);
    poly([76, 101, 100, 47, 124, 101]);
    rect(98, 36, 4, 30);
    for (int k = 0; k < 4; k++) {
      rect(82 + k * 10.0, 109, 5, 16);
    }
    final star = Path();
    for (int k = 0; k < 10; k++) {
      final a = k * math.pi / 5 - math.pi / 2;
      final v =
          const Offset(100, 42) +
          Offset(math.cos(a), math.sin(a)) * (k.isEven ? 11 : 5);
      if (k == 0) {
        star.moveTo(v.dx, v.dy);
      } else {
        star.lineTo(v.dx, v.dy);
      }
    }
    c.drawPath(star..close(), ink..color = const Color(0xffffab81));
    c.drawCircle(
      const Offset(100, 165),
      19,
      ink..color = const Color(0xffb7eaff),
    );
    ink
      ..color = const Color(0xff131455)
      ..strokeWidth = 3;
    c.drawLine(const Offset(100, 165), const Offset(100, 151), ink);
    c.drawLine(const Offset(100, 165), const Offset(110, 170), ink);
    rect(0, 191, 200, 40);
    for (int n = 0; n < 20; n++) {
      if (n < 7 || n > 12) {
        rect(n * 10.0, 184, 6, 9);
      }
    }
  } else if (i == 0) {
    rect(66, 207, 75, 10);
    rect(73, 186, 61, 22);
    rect(67, 181, 73, 6);
    poly([
      74,
      181,
      87,
      136,
      82,
      111,
      65,
      84,
      63,
      69,
      72,
      68,
      81,
      89,
      97,
      102,
      95,
      89,
      114,
      89,
      112,
      104,
      121,
      110,
      128,
      102,
      138,
      109,
      128,
      136,
      120,
      141,
      132,
      181,
    ]);
    rect(64, 58, 6, 16);
    rect(59, 61, 16, 5);
    poly([61, 59, 61, 53, 70, 42, 69, 51, 74, 55, 72, 59]);
    poly([
      94,
      95,
      79,
      91,
      93,
      89,
      84,
      78,
      98,
      85,
      96,
      72,
      104,
      83,
      111,
      72,
      110,
      85,
      124,
      77,
      115,
      89,
      130,
      91,
      112,
      95,
    ]);
  } else if (i == 1) {
    final tower = Path()
      ..moveTo(41, 217)
      ..quadraticBezierTo(89, 157, 96, 69)
      ..lineTo(104, 69)
      ..quadraticBezierTo(111, 157, 159, 217)
      ..lineTo(136, 217)
      ..cubicTo(119, 176, 81, 176, 64, 217)
      ..close();
    tower.fillType = PathFillType.evenOdd;
    tower.moveTo(81, 169);
    tower.lineTo(100, 112);
    tower.lineTo(119, 169);
    tower.close();
    c.drawPath(tower, ink);
    rect(98, 49, 4, 24);
    rect(92, 65, 16, 6);
    rect(69, 145, 62, 7);
    rect(56, 175, 88, 7);
  } else if (i == 2) {
    for (final (x, y, w) in [
      (36.0, 146.0, 15.0),
      (164.0, 146.0, 15.0),
      (100.0, 91.0, 19.0),
      (65.0, 126.0, 18.0),
      (135.0, 126.0, 18.0),
    ]) {
      rect(x - w * .77, y, w * 1.54, 218 - y);
      final d = Path()
        ..moveTo(x - w * .66, y)
        ..cubicTo(x - w * 1.68, y - 20, x - w * .18, y - 24, x, y - 41)
        ..cubicTo(x + w * .18, y - 24, x + w * 1.68, y - 20, x + w * .66, y)
        ..close();
      c.drawPath(d, ink);
      rect(x - 1.6, y - 49, 3.2, 12);
      rect(x - 5, y - 46, 10, 2);
      rect(x - w * .93, y + 5, w * 1.86, 5);
    }
    rect(20, 196, 160, 24);
  }
  c.restore();
  buildings(
    pan * 23 + look.dx * 17,
    200 + look.dy * 13,
    const Color(0xff14194e),
    19,
  );
  c.drawRect(
    const Rect.fromLTWH(0, 234, 200, 66),
    ink..color = const Color(0xff0f1957),
  );
  ink.color = const Color(0x665592f9);
  for (int n = 0; n < 28; n++) {
    rect(
      (n * 43 + t * 6) % 220 - 20,
      235 + n * 2.0,
      12 + 9 * math.sin(n + t),
      1.6,
    );
  }
  c.restore();
}
