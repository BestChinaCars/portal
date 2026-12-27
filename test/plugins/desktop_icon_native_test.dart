import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../helpers/scratch_temp.dart';

// Exercise the actual runner helpers without building or installing Portal.
// On Windows run flutter test from a Visual Studio Developer PowerShell.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'AppKit returns distinct visible icons for two system bundles',
    () async {
      final runner = await File(
        'macos/Runner/MainFlutterWindow.swift',
      ).readAsString();
      final helper = runner.substring(
        runner.indexOf('private func applicationIcon('),
      );
      Future<Uint8List> read(String app) async {
        final result = await Process.run('xcrun', [
          'swift',
          '-e',
          '''import Cocoa
$helper
FileHandle.standardOutput.write(applicationIcon(CommandLine.arguments[1])!)
''',
          '/System/Applications/$app.app',
        ], stdoutEncoding: null);
        expect(result.exitCode, 0);
        return _pixels(result.stdout as Uint8List);
      }

      expect(await read('Calculator'), isNot(equals(await read('TextEdit'))));
    },
    skip: !Platform.isMacOS,
  );

  test('the Windows ICO fixtures carry a mask and partial alpha', () async {
    for (final modern in [false, true]) {
      _checkAlpha(await _pixels(_ico(modern: modern)), modern: modern);
    }
  });

  test(
    'Windows extracts EXE and ICO icons with legacy masks and modern alpha',
    () async {
      final dir = scratchTempDir('icons_').absolute;
      addTearDown(() => trashDir(dir));
      final compile = await Process.run('cl.exe', [
        '/nologo',
        '/std:c++17',
        '/EHsc',
        '/W4',
        '/WX',
        '/DNOMINMAX',
        '/I${p.absolute('windows', 'runner')}',
        '/Fecheck.exe',
        p.absolute('test', 'plugins', 'desktop_icon_probe.cpp'),
        'gdi32.lib',
        'ole32.lib',
        'user32.lib',
        'shell32.lib',
        'windowscodecs.lib',
      ], workingDirectory: dir.path);
      expect(compile.exitCode, 0, reason: compile.stdout as String);
      Future<Uint8List> read(String path, {bool probeMask = false}) async {
        final result = await Process.run(p.join(dir.path, 'check.exe'), [
          path,
          if (probeMask) '--probe-mask',
        ], workingDirectory: dir.path);
        if (probeMask) stdout.write(result.stdout);
        expect(result.exitCode, 0);
        return _pixels(await File(p.join(dir.path, 'icon.png')).readAsBytes());
      }

      for (final modern in [false, true]) {
        final fixture = File(
          p.join(dir.path, modern ? 'alpha.ico' : 'mask.ico'),
        );
        await fixture.writeAsBytes(_ico(modern: modern));
        final rgba = await read(fixture.path, probeMask: !modern);
        _checkAlpha(rgba, modern: modern);
      }

      final explorer = await read(
        p.join(Platform.environment['SystemRoot']!, 'explorer.exe'),
      );
      final portal = await read(
        p.absolute('windows', 'runner', 'resources', 'app_icon.ico'),
      );
      expect(explorer, isNot(equals(portal)));
    },
    skip: !Platform.isWindows,
  );
}

// Single-frame ICO. The 24-bit image has no alpha channel. Only the AND
// plane distinguishes the transparent border from the opaque black center.
Uint8List _ico({required bool modern}) {
  const size = 96;
  const header = 6 + 16;
  const color = header + 40;
  const stride = size ~/ 8; // Mask rows are already DWORD-aligned.
  final channels = modern ? 4 : 3;
  final mask = color + size * size * channels;
  final data = ByteData(mask + stride * size);
  void word(int offset, int n) => data.setUint16(offset, n, Endian.little);
  void dword(int offset, int n) => data.setUint32(offset, n, Endian.little);
  word(2, 1); // Icon, one directory entry.
  word(4, 1);
  data.setUint8(6, size);
  data.setUint8(7, size);
  word(10, 1);
  word(12, channels * 8);
  dword(14, data.lengthInBytes - header);
  dword(18, header);
  dword(header, 40); // BITMAPINFOHEADER
  dword(header + 4, size);
  dword(header + 8, size * 2);
  word(header + 12, 1);
  word(header + 14, channels * 8);
  final bytes = data.buffer.asUint8List();
  for (var y = 0; y < size; y++) {
    final row = size - 1 - y;
    for (var x = 0; x < size; x++) {
      final pixel = color + (row * size + x) * channels;
      if (x < 8 || x >= 88 || y < 16 || y >= 88) {
        bytes[mask + row * stride + x ~/ 8] |= 0x80 >> (x % 8);
      } else {
        if (x < 32) bytes[pixel + 2] = 255;
        if (modern) bytes[pixel + 3] = x < 32 ? 128 : 255;
      }
    }
  }
  return bytes;
}

void _checkAlpha(Uint8List rgba, {required bool modern}) {
  int alpha(int x, int y) => rgba[(y * 96 + x) * 4 + 3];
  for (final (x, y) in [(0, 0), (95, 0), (0, 95), (95, 95), (48, 12)]) {
    expect(
      alpha(x, y),
      0,
      reason: '${modern ? 32 : 24}-bit transparency at ($x, $y)',
    );
  }
  expect(alpha(48, 83), 255);
  const center = (48 * 96 + 48) * 4;
  expect(rgba.sublist(center, center + 4), [
    0,
    0,
    0,
    255,
  ], reason: 'opaque black is part of the artwork');
  expect(alpha(18, 48), modern ? 128 : 255);
}

Future<Uint8List> _pixels(Uint8List encoded) async {
  expect(encoded.length, inInclusiveRange(24, 65536));
  final codec = await ui.instantiateImageCodec(encoded);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    expect((image.width, image.height), (96, 96));
    final pixels = (await image.toByteData())!.buffer.asUint8List();
    var opaque = 0;
    for (var i = 3; i < pixels.length; i += 4) {
      if (pixels[i] > 230) opaque++;
    }
    expect(opaque, greaterThan(900));
    return pixels;
  } finally {
    image.dispose();
    codec.dispose();
  }
}
