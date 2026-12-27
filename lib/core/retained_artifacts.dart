import 'dart:io';

import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:path/path.dart' show basename, join;

/// Cleanup is maintenance, never a reason to fail a successful commit or boot.
Future<void> pruneRetainedArtifactsBestEffort(String directory) async {
  try {
    await pruneRetainedArtifacts(directory);
  } catch (error) {
    commonPrint.log(
      'retained artifact prune failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  }
}

/// Rejected refresh staging names contain a fresh random id on each attempt;
/// therefore the quarantine is bounded globally rather than per source name.
Future<void> pruneRefreshQuarantine(String path, {int keep = 10}) async {
  if (keep < 1) throw ArgumentError.value(keep);
  final dir = Directory(path);
  if (!await dir.exists()) return;
  final files = <({File file, int time})>[];
  await for (final entity in dir.list(followLinks: false)) {
    if (await FileSystemEntity.type(entity.path, followLinks: false) !=
        FileSystemEntityType.file) {
      continue;
    }
    final match = RegExp(
      r'^.+\.tmp\.([0-9]+)$',
    ).firstMatch(basename(entity.path));
    if (match == null) continue;
    files.add((file: File(entity.path), time: int.parse(match.group(1)!)));
  }
  files.sort((a, b) => b.time.compareTo(a.time));
  for (final old in files.skip(keep)) {
    await old.file.delete();
  }
}

Future<void> pruneRefreshQuarantineBestEffort(String directory) async {
  try {
    await pruneRefreshQuarantine(directory);
  } catch (error) {
    commonPrint.log(
      'refresh quarantine prune failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  }
}

/// Quarantine is crash recovery, not an unlimited archive. Keep a short history
/// for each original name, including directories of displaced profile files.
/// Only recognized, completed retirement names are eligible; pending/staging,
/// live files, symlinks and unrelated user files are never touched.
Future<void> pruneRetainedArtifacts(
  String directory, {
  int keepPerName = 5,
  String? preserve,
}) async {
  if (keepPerName < 1) throw ArgumentError.value(keepPerName);
  final root = Directory(directory);
  if (!await root.exists()) return;
  final groups =
      <String, List<({FileSystemEntity entity, int time, int seq})>>{};
  await for (final entity in root.list(followLinks: false)) {
    final type = await FileSystemEntity.type(entity.path, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.directory) {
      continue;
    }
    final name = basename(entity.path);
    final match = RegExp(
      r'^(.+\.retained\.|.+\.refresh-(?:retained|recovered)-)([0-9]+(?:[-_][0-9]+)*)$',
    ).firstMatch(name);
    if (match == null) continue;
    final token = match.group(2)!;
    final numbers = token.split(RegExp('[-_]')).map(int.parse).toList();
    // Profile tokens are pid_micros_seq; refresh markers are micros[-seq].
    final time = token.contains('_') && numbers.length > 1
        ? numbers[1]
        : numbers.first;
    (groups[match.group(1)!] ??= []).add((
      entity: entity,
      time: time,
      seq: numbers.last,
    ));
  }
  for (final groupEntry in groups.entries) {
    final prefix = groupEntry.key;
    // Legacy restore recovery can reattach the *uniquely matching* archived
    // journal while an intent exists. Keep every candidate until it resolves.
    if (prefix.endsWith('.restore.retained.') &&
        await File(
          join(
            directory,
            '${prefix.substring(0, prefix.length - '.retained.'.length)}.intent.json',
          ),
        ).exists()) {
      continue;
    }
    final group = groupEntry.value;
    group.sort((a, b) {
      final byTime = b.time.compareTo(a.time);
      return byTime != 0 ? byTime : b.seq.compareTo(a.seq);
    });
    if (preserve != null) {
      final index = group.indexWhere(
        (candidate) => candidate.entity.path == preserve,
      );
      if (index > 0) group.insert(0, group.removeAt(index));
    }
    for (final old in group.skip(keepPerName)) {
      if (old.entity is Directory) {
        await (old.entity as Directory).delete(recursive: true);
      } else {
        await (old.entity as File).delete();
      }
    }
  }
}
