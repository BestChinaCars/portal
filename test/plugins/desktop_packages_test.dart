import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
''';
      desktopPackages.runProcess = (command, args) =>
          runProcess(command, [...args.take(3), '$fixture\n${args.last}']);
      final packages = await desktopPackages.listWindowsApps();
      expect(packages.map((p) => p.label), ['Чат', 'Viewer.exe']);
      for (final package in packages) {
        await desktopPackages.iconFor(package);
      }
      expect(calls.map((call) => call.arguments), [
        {'source': r'C:\Apps, Inc\Chat.exe', 'index': 1},
        {'source': r'C:\Apps\View.exe', 'index': 0},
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
