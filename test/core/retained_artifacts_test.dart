import 'dart:io';

import 'package:fl_clash/core/retained_artifacts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' show basename;

import '../helpers/scratch_temp.dart';

void main() {
  late Directory root;
  setUp(() => root = scratchTempDir('retained_artifacts_test'));
  tearDown(() => trashDir(root));

  test(
    'bounds each profile quarantine family independently, files and directories',
    () async {
      for (var i = 0; i < 8; i++) {
        final token = '123_${(1000 + i)}_$i';
        await File(
          '${root.path}/a.yaml.rollback.live.json.retained.$token',
        ).writeAsString('$i');
        final journal = Directory(
          '${root.path}/a.yaml.restore.retained.$token',
        );
        await journal.create();
        await File('${journal.path}/old.0').writeAsString('sensitive $i');
        await Directory(
          '${root.path}/b.yaml.rollback.retained.$token',
        ).create();
      }
      await File('${root.path}/a.yaml.restore.pending').writeAsString('active');
      await File('${root.path}/a.yaml').writeAsString('live');
      await File(
        '${root.path}/a.yaml.restore.retained.broken',
      ).writeAsString('unrecognized');

      await pruneRetainedArtifacts(root.path);

      final names = root
          .listSync()
          .map((entry) => basename(entry.path))
          .toList();
      for (final prefix in [
        'a.yaml.rollback.live.json.retained.',
        'a.yaml.restore.retained.',
        'b.yaml.rollback.retained.',
      ]) {
        expect(
          names.where((name) => name.startsWith(prefix)),
          hasLength(prefix.contains('restore') ? 6 : 5),
        );
        expect(names, contains('${prefix}123_1007_7'));
        expect(names, isNot(contains('${prefix}123_1000_0')));
      }
      expect(await File('${root.path}/a.yaml').readAsString(), 'live');
      expect(names, contains('a.yaml.restore.pending'));
      await pruneRetainedArtifacts(root.path);
      expect(root.listSync().length, names.length);
    },
  );

  test('pending restore intent protects archived recovery journals', () async {
    for (var i = 0; i < 8; i++) {
      await Directory(
        '${root.path}/a.yaml.restore.retained.1_${1000 + i}_$i',
      ).create();
    }
    final intent = File('${root.path}/a.yaml.restore.intent.json');
    await intent.writeAsString('pending');
    await pruneRetainedArtifacts(root.path);
    expect(
      root.listSync().where((e) => e.path.contains('.restore.retained.')),
      hasLength(8),
    );
    await trashFile(intent);
    await pruneRetainedArtifacts(root.path);
    expect(
      root.listSync().where((e) => e.path.contains('.restore.retained.')),
      hasLength(5),
    );
  });

  test(
    'a symlink named as a retained artifact is not followed or removed',
    () async {
      final outside = Directory('${root.path}/outside');
      await outside.create();
      await File('${outside.path}/keep.txt').writeAsString('keep');
      for (var i = 0; i < 7; i++) {
        await Directory(
          '${root.path}/a.yaml.restore.retained.1_${1000 + i}_$i',
        ).create();
      }
      final link = Link('${root.path}/a.yaml.restore.retained.1_999_0');
      await link.create(outside.path);
      await pruneRetainedArtifacts(root.path);
      expect(await link.exists(), isTrue);
      expect(await File('${outside.path}/keep.txt').readAsString(), 'keep');
    },
  );

  test('refresh quarantine keeps ten newest rejected staged files', () async {
    final quarantine = Directory('${root.path}/refresh_quarantine');
    await quarantine.create();
    for (var i = 0; i < 13; i++) {
      await File(
        '${quarantine.path}/a.yaml.unique$i.tmp.${1000 + i}',
      ).writeAsString('$i');
    }
    await File(
      '${quarantine.path}/notes.txt',
    ).writeAsString('not a staged file');
    await pruneRefreshQuarantine(quarantine.path);
    expect(
      quarantine.listSync().where((e) => e.path.contains('.tmp.')),
      hasLength(10),
    );
    expect(
      await File('${quarantine.path}/a.yaml.unique12.tmp.1012').exists(),
      isTrue,
    );
    expect(
      await File('${quarantine.path}/a.yaml.unique0.tmp.1000').exists(),
      isFalse,
    );
    expect(await File('${quarantine.path}/notes.txt').exists(), isTrue);
    await pruneRefreshQuarantine(quarantine.path);
    expect(quarantine.listSync(), hasLength(11));
  });

  test('refresh and generation journals have a bounded history', () async {
    for (var i = 0; i < 7; i++) {
      await Directory(
        '${root.path}/a.yaml.refresh-retained-${1000 + i}',
      ).create();
      await Directory(
        '${root.path}/a.yaml.refresh-recovered-${1000 + i}',
      ).create();
      await Directory(
        '${root.path}/.generation.retained.7_${1000 + i}_$i',
      ).create();
    }
    await pruneRetainedArtifacts(root.path);
    expect(
      root.listSync().where((e) => e.path.contains('refresh-retained-')),
      hasLength(5),
    );
    expect(
      root.listSync().where((e) => e.path.contains('refresh-recovered-')),
      hasLength(5),
    );
    expect(
      root.listSync().where((e) => e.path.contains('.generation.retained.')),
      hasLength(5),
    );
  });
}
