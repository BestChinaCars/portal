import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:fl_clash/views/dashboard/portal_planet.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ByteData> render({required bool ring}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xFF030712), ui.BlendMode.src);
  drawPortalPlanet(canvas,
      center: const ui.Offset(64, 64), radius: 32,
      color: const ui.Color(0xFF7C6CF6), ring: ring,
      rotation: 0, craters: 0);
  final image = await recorder.endRecording().toImage(128, 128);
  final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  image.dispose();
  return pixels;
}

List<int> pixel(ByteData data, int x, int y) => [
  for (var channel = 0; channel < 4; channel++)
    data.getUint8((y * 128 + x) * 4 + channel),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('rear ring is occluded by the opaque planet; front half crosses it', () async {
    final without = await render(ring: false);
    final withRing = await render(ring: true);
    expect(pixel(withRing, 64, 46), pixel(without, 64, 46),
        reason: 'The rear ring cannot show through the upper planet disc.');
    expect(pixel(withRing, 64, 82), isNot(pixel(without, 64, 82)),
        reason: 'The lower front ring must cross in front of the planet.');
    expect(pixel(withRing, 64, 64).last, 255);
  });
}
