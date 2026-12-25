import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

typedef _IconSource = ({String source, int index});

/// Installed desktop applications, discovered via Spotlight on
/// macOS, the registry through PowerShell on Windows, and `.desktop` files on
/// Linux. `packageName` carries the name the engine matches with
/// PROCESS-NAME — the executable basename — so a picked app is also the rule
/// it becomes.
class DesktopPackages {
  DesktopPackages._internal();

  static DesktopPackages? _instance;

  factory DesktopPackages() {
    _instance ??= DesktopPackages._internal();
    return _instance!;
  }

  @visibleForTesting
  ProcessRunner runProcess = (executable, arguments) =>
      Process.run(executable, arguments, stdoutEncoding: utf8);

  // Keep local paths out of Package JSON, diagnostics and PROCESS-NAME rules.
  // Two bundles with the same executable may have different icons.
  static final _sources = Expando<_IconSource>();
  static const _channel = MethodChannel('$packageName/desktop_icons');
  static const _maxIcons = 128;
  final _pool = TaskPool(maxConcurrentIconLoads);
  final _icons = <_IconSource, Future<Uint8List?>>{};

  Future<Uint8List?>? iconFor(Package package) {
    final key = _sources[package];
    if (key == null) return null;
    final cached = _icons.remove(key);
    if (cached != null) return _icons[key] = cached;
    // Include in-flight lookups and misses in the LRU. Limit a fast scroll's
    // backlog even if the native host stops replying.
    if (_pool.pendingCount >= _maxIcons) return null;
    if (_icons.length >= _maxIcons) _icons.remove(_icons.keys.first);
    return _icons[key] = _pool.run(() async {
      try {
        final bytes = await _channel
            .invokeMethod<Uint8List>('load', {
              'source': key.source,
              'index': key.index,
            })
            .timeout(const Duration(seconds: 5));
        if (bytes != null &&
            bytes.length >= 24 &&
            bytes.length <= 65536 &&
            ByteData.sublistView(bytes).getUint32(0) == 0x89504e47) {
          return bytes;
        }
      } catch (_) {
        // A missing icon is local to this row. Errors may contain paths.
      }
      return null;
    });
  }

  Future<List<Package>> getPackages() async {
    try {
      if (system.isMacOS) return _sortByName(await listMacOSApps());
      if (system.isWindows) return _sortByName(await listWindowsApps());
      if (system.isLinux) return _sortByName(_listLinuxApps());
    } catch (_) {
      commonPrint.log('desktop app listing failed', logLevel: LogLevel.warning);
    }
    return [];
  }

  static List<Package> _sortByName(List<Package> packages) {
    final sorted = [...packages];
    sorted.sort(
      (a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()),
    );
    return sorted;
  }

  // ---- macOS: Spotlight for the bundles, Info.plist for the executable ----

  static const _macOSMaxConcurrency = 8;

  @visibleForTesting
  Future<List<Package>> listMacOSApps() async {
    final found = await runProcess('/usr/bin/mdfind', const [
      '-0',
      'kMDItemContentType == "com.apple.application-bundle"',
    ]);
    if (found.exitCode != 0) return [];
    final paths = (found.stdout as String)
        .split('\x00')
        .where((item) => item.startsWith('/') && item.endsWith('.app'))
        .toList();
    final pool = TaskPool(_macOSMaxConcurrency);
    final apps = await Future.wait(
      paths.map((path) => pool.run(() => _macOSAppFrom(path))),
    );
    return apps.whereType<Package>().toList();
  }

  Future<Package?> _macOSAppFrom(String path) async {
    final executable = await _macOSExecutable(path);
    if (executable.isEmpty || executable.contains('/')) return null;
    final name = path.split('/').last;
    final label = name.endsWith('.app')
        ? name.substring(0, name.length - '.app'.length)
        : name;
    final systemApp =
        path.startsWith('/System/') ||
        path.startsWith('/Library/') ||
        path.startsWith('/usr/');
    final package = Package(
      packageName: executable,
      label: label,
      system: systemApp,
      internet: true,
      lastUpdateTime: 0,
    );
    _sources[package] = (source: path, index: 0);
    return package;
  }

  /// The executable name an app's processes run as, from its Info.plist —
  /// the exact string PROCESS-NAME matches.
  Future<String> _macOSExecutable(String appPath) async {
    final plist = File('$appPath/Contents/Info.plist');
    try {
      final text = await plist.readAsString();
      final executable = parseMacOSExecutable(text);
      if (executable != null) return executable;
    } catch (_) {
      // The file is missing or unreadable; the slow path below reports it.
    }
    try {
      final result = await runProcess('/usr/bin/defaults', [
        'read',
        '$appPath/Contents/Info.plist',
        'CFBundleExecutable',
      ]);
      if (result.exitCode == 0) {
        final value = (result.stdout as String).trim();
        if (value.isNotEmpty) return value;
      }
    } catch (_) {}
    return '';
  }

  @visibleForTesting
  static String? parseMacOSExecutable(String plistText) {
    return RegExp(
      r'<key>\s*CFBundleExecutable\s*</key>\s*<string>([^<]+)</string>',
    ).firstMatch(plistText)?.group(1)?.trim();
  }

  // ---- Windows: uninstall registry + App Paths, in one PowerShell call ----

  static const _windowsScript = r'''
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$roots = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
$paths = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths'
& {
  Get-ItemProperty $roots | Where-Object { $_.DisplayName -and $_.DisplayIcon } | ForEach-Object {
    [PSCustomObject]@{ name = $_.DisplayName; icon = [Environment]::ExpandEnvironmentVariables($_.DisplayIcon) }
  }
  Get-ChildItem $paths | ForEach-Object {
    [PSCustomObject]@{ exe = $_.PSChildName; icon = $_.GetValue('') }
  }
} | ConvertTo-Json -Compress
''';

  @visibleForTesting
  Future<List<Package>> listWindowsApps() async {
    final shell = p.windows.join(
      Platform.environment['SystemRoot'] ?? r'C:\Windows',
      r'System32\WindowsPowerShell\v1.0\powershell.exe',
    );
    final result = await runProcess(shell, [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      _windowsScript,
    ]);
    if (result.exitCode != 0) return [];
    return parseWindowsAppsJson(result.stdout as String);
  }

  @visibleForTesting
  static List<Package> parseWindowsAppsJson(String output) {
    if (output.trim().isEmpty) return [];
    final decoded = json.decode(output);
    final entries = decoded is List ? decoded : [decoded];
    final packages = <String, Package>{};
    for (final entry in entries.whereType<Map>()) {
      final raw = entry['icon'];
      final match = raw is String ? _displayIcon.firstMatch(raw.trim()) : null;
      final path = match?[2];
      // Keep a valid process even if the registry has only a bare filename.
      final exe =
          entry['exe'] ?? (path == null ? null : p.windows.basename(path));
      if (exe is! String || !_exeName.hasMatch(exe)) continue;
      final package = packages.putIfAbsent(
        exe.toLowerCase(),
        () => Package(
          packageName: exe,
          label: entry['name'] is String ? entry['name'] : exe,
          system: false,
          internet: true,
          lastUpdateTime: 0,
        ),
      );
      final index = int.tryParse(match?[3] ?? '0');
      if (path != null &&
          _localPath.hasMatch(path) &&
          !p.windows.split(path).contains('..') &&
          index != null &&
          index.abs() <= 0x7fffffff) {
        _sources[package] ??= (source: path, index: index);
      }
    }
    return packages.values.toList();
  }

  static final _exeName = RegExp(
    r'^[^\\/:*?"<>|\x00-\x1f]+\.exe$',
    caseSensitive: false,
  );
  // DisplayIcon can be quoted, contain commas, and end in a signed resource ID.
  static final _displayIcon = RegExp(
    r'^("?)([^*?"<>|\x00-\x1f]+\.(?:exe|dll|ico))\1\s*(?:,\s*(-?\d+))?$',
    caseSensitive: false,
  );
  static final _localPath = RegExp(r'^[A-Za-z]:[\\/][^:]+$');

  // ---- Linux: .desktop entries, executables stripped of launch args ----

  static List<Package> _listLinuxApps() {
    final dirs = [
      '/usr/share/applications',
      '/usr/local/share/applications',
      '${Platform.environment['HOME']}/.local/share/applications',
    ];
    final packages = <String, Package>{};
    for (final dir in dirs) {
      final directory = Directory(dir);
      if (!directory.existsSync()) continue;
      final entries = directory.listSync().whereType<File>();
      for (final file in entries) {
        if (!file.path.endsWith('.desktop')) continue;
        final String content;
        try {
          content = file.readAsStringSync();
        } on FileSystemException {
          continue;
        }
        final package = parseLinuxDesktopFile(content, file.path);
        if (package != null) {
          packages.putIfAbsent(package.packageName, () => package);
        }
      }
    }
    return packages.values.toList();
  }

  @visibleForTesting
  static Package? parseLinuxDesktopFile(String content, String path) {
    // Action groups may describe different executables and icons.
    final action = content.indexOf('\n[Desktop Action ');
    if (action >= 0) content = content.substring(0, action);
    if (content.contains('NoDisplay=true')) return null;
    if (content.contains('Terminal=true')) return null;
    String? value(String key) {
      final match = RegExp('^$key=(.*)\$', multiLine: true).firstMatch(content);
      return match?.group(1)?.trim();
    }

    final exec = value('Exec');
    if (exec == null || exec.isEmpty) return null;
    final command = exec
        .replaceAll(RegExp(r'%[fFuUdDnNickvm]'), '')
        .trim()
        .split(RegExp(r'\s+'))
        .first;
    final executable = command
        .replaceAll("'", '')
        .replaceAll('"', '')
        .split('/')
        .last;
    if (executable.isEmpty) return null;
    final name =
        value('Name') ?? path.split('/').last.replaceAll('.desktop', '');
    final package = Package(
      packageName: executable,
      label: name,
      system: !path.startsWith('${Platform.environment['HOME']}'),
      internet: true,
      lastUpdateTime: 0,
    );
    final icon = value('Icon');
    if (icon != null &&
        _linuxIcon.hasMatch(icon) &&
        !p.posix.split(icon).contains('..')) {
      _sources[package] = (source: icon, index: 0);
    }
    return package;
  }

  static final _linuxIcon = RegExp(
    r'^(?:[\w.+@-]+|/[^/\x00][^\x00]*\.(?:png|svg|xpm|ico|webp))$',
    caseSensitive: false,
  );
}

final desktopPackages = DesktopPackages();
