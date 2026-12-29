import 'dart:io';

class MeasureCleanupException implements Exception {
  const MeasureCleanupException();
}

/// Owns a unique temporary config directory under [Directory.systemTemp] and
/// deletes its config file and empty directory directly on every exit path
/// (without sending ephemeral files to the OS Trash / Recycle Bin).
Future<T> withTemporaryMeasureConfig<T>(
  String config,
  Future<T> Function(String configPath) work, {
  Future<Directory> Function()? createDirectory,
  Future<void> Function(String path, String contents)? writeConfig,
  Future<void> Function(Directory directory, String configPath)?
  cleanupDirectory,
}) async {
  final create =
      createDirectory ??
      () => Directory.systemTemp.createTemp('portal-xray-measure-');
  final write =
      writeConfig ??
      (String path, String contents) async {
        await File(path).writeAsString(contents);
      };
  final cleanup =
      cleanupDirectory ??
      (Directory dir, String configPath) async {
        final file = File(configPath);
        if (await file.exists()) {
          await file.delete();
        }
        if (await dir.exists()) {
          await dir.delete();
        }
      };
  final directory = await create();
  final configPath = '${directory.path}${Platform.pathSeparator}config.json';
  try {
    await write(configPath, config);
    return await work(configPath);
  } finally {
    try {
      await cleanup(directory, configPath);
    } catch (_) {
      throw const MeasureCleanupException();
    }
  }
}
