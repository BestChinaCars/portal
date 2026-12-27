import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../helpers/scratch_temp.dart';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/plugins/desktop_packages.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('$packageName/desktop_icons');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final runProcess = desktopPackages.runProcess;

  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    desktopPackages.runProcess = runProcess;
  });

  group('macOS listing', () {
    test(
      'includes running bundles not found by Spotlight and keeps installed icons',
      () async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'listRunning') {
            return [
              {
                'exe': 'Editor',
                'name': 'Open Editor',
                'bundle': '/Applications/Editor.app',
              },
              {
                'exe': 'Portable',
                'name': 'Portable App',
                'bundle': '/Volumes/Apps/Portable.app',
              },
              {
                'exe': '',
                'name': 'Invalid',
                'bundle': '/Volumes/Apps/Invalid.app',
              },
            ];
          }
          return null;
        });
        desktopPackages.runProcess = (executable, args) async {
          if (executable == '/usr/bin/mdfind') {
            return ProcessResult(1, 0, '/Applications/Editor.app\x00', '');
          }
          return ProcessResult(2, 0, 'Editor\n', '');
        };
        final packages = await desktopPackages.getPackages();
        expect(packages.map((p) => p.packageName), ['Editor', 'Portable']);
        expect(packages.map((p) => p.label), ['Editor', 'Portable App']);
        await desktopPackages.iconFor(packages.last);
        expect(calls.map((call) => call.method), contains('listRunning'));
        expect(calls.last.arguments['source'], '/Volumes/Apps/Portable.app');
      },
      skip: !Platform.isMacOS,
    );

    test('still lists running apps when Spotlight fails', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'listRunning') {
          return [
            {
              'exe': 'Portable',
              'name': 'Portable',
              'bundle': '/Applications/Portable.app',
            },
          ];
        }
        return null;
      });
      desktopPackages.runProcess = (executable, args) async =>
          throw const ProcessException('mdfind', []);
      final packages = await desktopPackages.getPackages();
      expect(packages.map((p) => p.packageName), ['Portable']);
    }, skip: !Platform.isMacOS);

    test('resolves each bundle separately from its executable', () async {
      const bundles = [
        "/Fixture/App's Folder/Editor.app",
        '/Fixture/Other/Editor.app',
      ];
      desktopPackages.runProcess = (executable, args) async {
        if (executable == '/usr/bin/mdfind') {
          expect(args, contains('-0'));
          return ProcessResult(1, 0, bundles.join('\x00'), '');
        }
        expect(executable, '/usr/bin/defaults');
        expect(
          args[1],
          isIn(bundles.map((path) => '$path/Contents/Info.plist')),
        );
        return ProcessResult(2, 0, 'Editor Helper\n', '');
      };
      final packages = await desktopPackages.listMacOSApps();
      expect(packages, hasLength(2));
      for (final package in packages) {
        expect(package.packageName, 'Editor Helper');
        expect(package.label, 'Editor');
        expect(jsonEncode(package), isNot(contains('Fixture')));
        expect(package.toString(), isNot(contains('Fixture')));
        await desktopPackages.iconFor(package);
      }
      expect(calls.map((call) => call.arguments['source']), bundles);
    });

    test('extracts CFBundleExecutable from an XML Info.plist', () {
      const plist = '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.tencent.xinWeChat</string>
  <key>CFBundleExecutable</key>
  <string>WeChat</string>
  <key>CFBundleName</key>
  <string>微信</string>
</dict>
</plist>
''';
      expect(DesktopPackages.parseMacOSExecutable(plist), 'WeChat');
    });

    test('a binary plist has no XML executable to read', () {
      expect(
        DesktopPackages.parseMacOSExecutable('bplist00\u0000\u0001\u0002'),
        isNull,
      );
      expect(DesktopPackages.parseMacOSExecutable('<dict></dict>'), isNull);
    });
  });

  group('Windows listing', () {
    test('PowerShell emits both registry shapes with UTF-8 names', () async {
      // Run the production script with synthetic providers, never the machine's
      // installed app inventory.
      const fixture = r'''
function Get-ItemProperty {
  [PSCustomObject]@{ DisplayName = 'Чат'; DisplayIcon = '"C:\Apps, Inc\Chat.exe",1' }
}
function Get-ChildItem {
  [PSCustomObject]@{ PSChildName = 'Viewer.exe' } |
    Add-Member -MemberType ScriptMethod -Name GetValue -Value { 'C:\Apps\View.exe' } -PassThru
}
function Get-Process {
  [PSCustomObject]@{ ProcessName = 'Portable'; Path = 'D:\Portable\Portable.exe'; MainWindowHandle = 123 }
}
''';
      desktopPackages.runProcess = (command, args) =>
          runProcess(command, [...args.take(3), '$fixture\n${args.last}']);
      final packages = await desktopPackages.listWindowsApps();
      expect(packages.map((p) => p.label), ['Чат', 'Viewer.exe', 'Portable']);
      for (final package in packages) {
        await desktopPackages.iconFor(package);
      }
      expect(calls.map((call) => call.arguments), [
        {'source': r'C:\Apps, Inc\Chat.exe', 'index': 1},
        {'source': r'C:\Apps\View.exe', 'index': 0},
        {'source': r'D:\Portable\Portable.exe', 'index': 0},
      ]);
    }, skip: !Platform.isWindows);

    test(
      'uses the registry values as data and retains executable keys',
      () async {
        const exe = r"C:\Vendor, Inc\A & B's $(app)\Редактор.EXE";
        const path = r'D:\Program Files\Viewer\viewer.exe';
        desktopPackages.runProcess = (command, args) async {
          expect(command, endsWith(r'\powershell.exe'));
          expect(args.take(3), ['-NoProfile', '-NonInteractive', '-Command']);
          expect(args.last, contains('DisplayIcon'));
          expect(args.last, contains("GetValue('')"));
          expect(args.last, contains('Get-Process'));
          expect(args.last, contains('MainWindowHandle'));
          expect(args.last, isNot(contains(exe)));
          return ProcessResult(
            1,
            0,
            jsonEncode([
              {'name': 'Editor', 'icon': '"$exe", -12'},
              {'exe': 'редактор.exe', 'icon': exe},
              {'exe': 'Viewer.exe', 'icon': path},
            ]),
            '',
          );
        };
        final packages = await desktopPackages.listWindowsApps();
        expect(packages.map((p) => p.packageName), [
          'Редактор.EXE',
          'Viewer.exe',
        ]);
        expect(packages.map((p) => p.label), ['Editor', 'Viewer.exe']);
        expect(jsonEncode(packages), isNot(contains('Vendor')));
        expect(packages.first.toString(), isNot(contains('Vendor')));
        for (final package in packages) {
          await desktopPackages.iconFor(package);
        }
        expect(calls.map((call) => call.arguments), [
          {'source': exe, 'index': -12},
          {'source': path, 'index': 0},
        ]);
      },
    );

    test('never opens non-local or malformed sources or routes by a DLL', () {
      for (final value in [
        r'\\server\share\Viewer.exe',
        r'\\?\C:\Viewer.exe',
        r'..\Viewer.exe',
        r'C:\A\..\Viewer.exe',
        r'C:\Viewer.exe,99999999999',
        r'C:\Viewer.exe --flag',
        r'"C:\Viewer.exe',
      ]) {
        final package = DesktopPackages.parseWindowsAppsJson(
          jsonEncode({'exe': 'Viewer.exe', 'icon': value}),
        ).single;
        expect(desktopPackages.iconFor(package), isNull);
      }
      expect(
        DesktopPackages.parseWindowsAppsJson(
          jsonEncode({'name': 'DLL', 'icon': r'C:\Icons.dll,1'}),
        ),
        isEmpty,
      );
      expect(DesktopPackages.parseWindowsAppsJson(''), isEmpty);
    });

    test('ignores uninstallers without dropping similarly named real apps', () {
      final packages = DesktopPackages.parseWindowsAppsJson(
        jsonEncode([
          {'name': 'Editor', 'icon': r'C:\Apps\Editor\unins000.exe,0'},
          {'name': 'Chat', 'icon': r'C:\Apps\Chat\Uninstall.exe'},
          {'exe': 'UNINS001.EXE', 'icon': r'C:\Apps\unins001.exe'},
          {'exe': 'uninstall.exe', 'icon': r'C:\Apps\uninstall.exe'},
          {'name': 'Editor', 'icon': r'C:\Apps\Editor\Editor.exe'},
          {'exe': 'UninstallTool.exe', 'name': 'Uninstall Tool'},
        ]),
      );
      expect(packages.map((p) => p.packageName), [
        'Editor.exe',
        'UninstallTool.exe',
      ]);
    });

    test(
      'merges running processes with installed apps by executable',
      () async {
        final packages = DesktopPackages.parseWindowsAppsJson(
          jsonEncode([
            {
              'exe': 'Chat.exe',
              'name': 'Installed Chat',
              'icon': r'C:\Apps\Chat.exe',
            },
            {
              'exe': 'chat.EXE',
              'name': 'Open Chat',
              'icon': r'C:\Apps\Chat.exe',
              'running': true,
            },
            {
              'exe': 'Portable.exe',
              'name': 'Portable Chat',
              'icon': r'D:\Portable\Portable.exe',
              'running': true,
            },
            {'exe': 'unins000.exe', 'name': 'Uninstaller', 'running': true},
          ]),
        );
        expect(packages.map((p) => p.packageName), [
          'Chat.exe',
          'Portable.exe',
        ]);
        expect(packages.map((p) => p.label), [
          'Installed Chat',
          'Portable Chat',
        ]);
        expect(jsonEncode(packages), isNot(contains(r'D:\Portable')));
        await desktopPackages.iconFor(packages.last);
        expect(calls.last.arguments, {
          'source': r'D:\Portable\Portable.exe',
          'index': 0,
        });
      },
    );

    test('marks Windows system processes without hiding user applications', () {
      final packages = DesktopPackages.parseWindowsAppsJson(
        jsonEncode([
          {
            'exe': 'notepad.exe',
            'name': 'Notepad',
            'icon': r'C:\Windows\notepad.exe',
            'system': true,
          },
          {
            'exe': 'Portable.exe',
            'name': 'Portable',
            'icon': r'D:\Portable\Portable.exe',
            'system': false,
          },
        ]),
      );
      expect(packages.map((p) => p.system), [true, false]);
    });

    test('parses the PowerShell JSON payload', () {
      final packages = DesktopPackages.parseWindowsAppsJson(
        '[{"exe":"WeChat.exe","name":"WeChat"},'
        '{"exe":"VK.exe","name":"VK Messenger"}]',
      );
      expect(packages, hasLength(2));
      expect(packages.first.packageName, 'WeChat.exe');
      expect(packages.first.label, 'WeChat');
      expect(packages.last.packageName, 'VK.exe');
      expect(packages.last.label, 'VK Messenger');
    });

    test('a single object still parses', () {
      final packages = DesktopPackages.parseWindowsAppsJson(
        '{"exe":"Ozon.exe","name":"Ozon"}',
      );
      expect(packages.single.packageName, 'Ozon.exe');
      final bare = DesktopPackages.parseWindowsAppsJson(
        '{"name":"Chat","icon":"Chat.exe,0"}',
      ).single;
      expect(bare.packageName, 'Chat.exe');
      expect(desktopPackages.iconFor(bare), isNull);
    });
  });

  group('Linux listing', () {
    test('discovers a live portable executable from proc entries', () {
      final fixture = scratchTempDir('desktop-proc-');
      addTearDown(() => trashDir(fixture));
      final executable = File('${fixture.path}/Portable App');
      executable.createSync();
      final process = Directory('${fixture.path}/123');
      process.createSync();
      Link('${process.path}/exe').createSync(executable.absolute.path);
      final noise = Directory('${fixture.path}/not-a-pid');
      noise.createSync();
      Link('${noise.path}/exe').createSync(executable.absolute.path);
      final apps = DesktopPackages.listLinuxRunningApps(procRoot: fixture.path);
      expect(apps.map((p) => p.packageName), ['Portable App']);
    });

    test(
      'recognizes running executable paths and ignores non-app binaries',
      () {
        final portable = DesktopPackages.parseLinuxRunningExecutable(
          '/home/user/Apps/Portable Chat',
        );
        expect(portable?.packageName, 'Portable Chat');
        expect(portable?.label, 'Portable Chat');
        expect(
          DesktopPackages.parseLinuxRunningExecutable(
            '/usr/bin/editor',
          )?.system,
          isTrue,
        );
        expect(
          DesktopPackages.parseLinuxRunningExecutable(
            '/usr/lib/systemd/systemd',
          ),
          isNull,
        );
        expect(
          DesktopPackages.parseLinuxRunningExecutable('/proc/self/exe'),
          isNull,
        );
      },
    );

    test(
      'takes local image files and theme names, not launch arguments',
      () async {
        for (final icon in [
          'org.example.Chat',
          '/opt/Chat App/app.png',
          '../relative.png',
          '/opt/../private.png',
          '/etc/passwd',
          '',
        ]) {
          final package = DesktopPackages.parseLinuxDesktopFile(
            '[Desktop Entry]\nName=Chat\nExec=/bin/chat %u\nIcon=$icon\n'
                '[Desktop Action Help]\nIcon=help',
            '/usr/share/applications/chat.desktop',
          )!;
          expect(package.packageName, 'chat');
          expect(jsonEncode(package), isNot(contains('app.png')));
          await desktopPackages.iconFor(package);
        }
        expect(calls.map((call) => call.arguments['source']), [
          'org.example.Chat',
          '/opt/Chat App/app.png',
        ]);
      },
    );

    test('reads the executable from a .desktop entry', () {
      const entry = '''
[Desktop Entry]
Type=Application
Name=Telegram Desktop
Exec=/opt/telegram/Telegram -- %u
Icon=telegram
''';
      final package = DesktopPackages.parseLinuxDesktopFile(
        entry,
        '/usr/share/applications/telegram.desktop',
      );
      expect(package?.packageName, 'Telegram');
      expect(package?.label, 'Telegram Desktop');
      expect(package?.system, isTrue);
    });

    test('skips hidden and terminal entries', () {
      expect(
        DesktopPackages.parseLinuxDesktopFile(
          'NoDisplay=true\nName=Hidden\nExec=hidden',
          '/usr/share/applications/hidden.desktop',
        ),
        isNull,
      );
      expect(
        DesktopPackages.parseLinuxDesktopFile(
          'Terminal=true\nName=Console\nExec=top',
          '/usr/share/applications/top.desktop',
        ),
        isNull,
      );
      expect(
        DesktopPackages.parseLinuxDesktopFile(
          'Name=Broken',
          '/usr/share/applications/broken.desktop',
        ),
        isNull,
      );
    });
  });

  test(
    'bounds native concurrency, shares requests and caches misses',
    () async {
      final packages = DesktopPackages.parseWindowsAppsJson(
        jsonEncode([
          for (var i = 0; i < maxConcurrentIconLoads * 2; i++)
            {'icon': 'C:\\Apps\\app$i.exe,2'},
        ]),
      );
      final release = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        await release.future;
        throw PlatformException(code: 'missing');
      });
      final pending = [for (final p in packages) desktopPackages.iconFor(p)!];
      expect(desktopPackages.iconFor(packages.first), same(pending.first));
      await pumpEventQueue();
      expect(calls, hasLength(maxConcurrentIconLoads));
      release.complete();
      expect(await Future.wait(pending), everyElement(isNull));
      expect(await desktopPackages.iconFor(packages.first), isNull);
      expect(calls, hasLength(packages.length));
    },
  );

  test('evicts old sources and distinguishes resource indexes', () async {
    for (final index in [...List.generate(129, (i) => i), 128, 0]) {
      final package = DesktopPackages.parseWindowsAppsJson(
        jsonEncode({'exe': 'Editor.exe', 'icon': 'C:\\Apps\\Icons.dll,$index'}),
      ).single;
      await desktopPackages.iconFor(package);
    }
    expect(calls, hasLength(130));
    expect(calls.last.arguments['index'], 0);
  });
}
