import 'dart:io';

import 'package:fl_clash/core/desktop/measure_config_file.dart';
import 'package:test/test.dart';

void main() {
  test('deletes the temp file and directory after successful measurement', () async {
    final root = await Directory.systemTemp.createTemp('measure-test-');
    addTearDown(() async {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });
    late String usedPath;
    final result = await withTemporaryMeasureConfig(
      '{"ok":true}',
      (path) async {
        usedPath = path;
        expect(await File(path).readAsString(), '{"ok":true}');
        return 42;
      },
      createDirectory: () async =>
          Directory('${root.path}${Platform.pathSeparator}item').create(),
    );

    expect(result, 42);
    expect(await File(usedPath).exists(), isFalse);
    expect(await Directory(usedPath).parent.exists(), isFalse);
  });

  test('cleans up the directory after a config write failure', () async {
    final cleaned = <String>[];
    await expectLater(
      withTemporaryMeasureConfig(
        '{"secret":true}',
        (_) async => 'unreachable',
        createDirectory: () async => Directory('/tmp/measure-write-fail'),
        writeConfig: (_, _) async => throw const FileSystemException('disk full'),
        cleanupDirectory: (dir, _) async => cleaned.add(dir.path),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(cleaned, ['/tmp/measure-write-fail']);
  });

  test('cleans up the directory after measurement failure', () async {
    final cleaned = <String>[];
    await expectLater(
      withTemporaryMeasureConfig(
        '{"secret":true}',
        (_) async => throw StateError('xray failed'),
        createDirectory: () async => Directory('/tmp/measure-work-fail'),
        writeConfig: (_, _) async {},
        cleanupDirectory: (dir, _) async => cleaned.add(dir.path),
      ),
      throwsStateError,
    );
    expect(cleaned, ['/tmp/measure-work-fail']);
  });

  test('reports a failed cleanup even after successful work', () async {
    await expectLater(
      withTemporaryMeasureConfig(
        '{"ok":true}',
        (_) async => 'done',
        createDirectory: () async => Directory('/tmp/measure-clean-fail'),
        writeConfig: (_, _) async {},
        cleanupDirectory: (_, _) async =>
            throw const FileSystemException('locked'),
      ),
      throwsA(isA<MeasureCleanupException>()),
    );
  });

  test('measurement config code never sends temp files to Recycle Bin or uses recursive delete', () {
    final source =
        File('lib/core/desktop/xray_child.dart').readAsStringSync() +
        File('lib/core/desktop/measure_config_file.dart').readAsStringSync();
    expect(source, isNot(contains('SendToRecycleBin')));
    expect(source, isNot(contains('recursive: true')));
  });
}
