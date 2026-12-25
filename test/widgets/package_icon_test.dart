import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/models/models.dart' show Package;
import 'package:fl_clash/plugins/desktop_packages.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/access.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Package _package(String? icon) => DesktopPackages.parseWindowsAppsJson(
  jsonEncode({'exe': 'Chat.exe', 'name': 'Chat', 'icon': icon}),
).single;

Future<void> _pumpRow(
  WidgetTester tester,
  Package package, {
  bool dimmed = false,
}) async {
  await tester.pumpWidget(
    TestApp(
      child: Scaffold(
        body: PackageListItem(
          package: package,
          value: true,
          dimmed: dimmed,
          onChanged: (_) {},
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('$packageName/desktop_icons');
  final messenger = TestDefaultBinaryMessengerBinding.instance;

  tearDown(() {
    messenger.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('a desktop Access row paints its decoded application icon', (
    tester,
  ) async {
    const source = r'C:\Program Files\Chat, Inc\Chat.exe';
    final package = _package('"$source",-7');
    final calls = <MethodCall>[];
    messenger.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return _png;
    });

    await _pumpRow(tester, package);
    final image = find.descendant(
      of: find.byType(PackageListItem),
      matching: find.byType(Image),
    );
    expect(image, findsOneWidget);
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(image).image,
        tester.element(image),
      ),
    );
    await tester.pump();
    final raw = find.descendant(of: image, matching: find.byType(RawImage));
    final decoded = tester.widget<RawImage>(raw).image!;
    final pixels = await tester.runAsync(() => decoded.toByteData());
    expect(pixels!.getUint8(3), greaterThan(0));
    expect(tester.getSize(raw), const Size.square(48));
    await _pumpRow(tester, package, dimmed: true);
    expect(
      find.ancestor(of: image, matching: find.byType(ColorFiltered)),
      findsOneWidget,
    );
    expect(tester.widget<RawImage>(raw).image, isNotNull);
    expect(calls.single.method, 'load');
    expect(calls.single.arguments, {'source': source, 'index': -7});
    expect(find.text('Chat.exe'), findsOneWidget);
  });

  testWidgets('a late reply cannot replace another bundle or its fallback', (
    tester,
  ) async {
    final delayed = Completer<Uint8List>();
    messenger.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.arguments['source'] == r'C:\A\Chat.exe') return delayed.future;
      return Uint8List(65537);
    });
    await _pumpRow(tester, _package(r'C:\A\Chat.exe'));
    await _pumpRow(tester, _package(r'C:\B\Chat.exe'));
    delayed.complete(_png);
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    expect(find.byGlyph(AppGlyphs.iconTile), findsOneWidget);
    await _pumpRow(tester, _package(null));
    expect(
      tester.getSize(find.byGlyph(AppGlyphs.iconTile)),
      const Size.square(48),
    );
  });
}
