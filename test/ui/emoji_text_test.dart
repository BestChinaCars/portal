import 'package:fl_clash/ui/flag.dart';
import 'package:fl_clash/ui/text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets(
    'Windows uses bundled flag images inline without changing the name',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: EmojiText(
              '🇷🇺 Moscow · 🇩🇪 Berlin 😀',
              style: TextStyle(fontSize: 20),
            ),
          ),
        ),
      );
      final flags = tester
          .widgetList<CountryFlag>(find.byType(CountryFlag))
          .toList();
      expect(flags.map((flag) => flag.countryCode), ['RU', 'DE']);
      final text = tester.widget<Text>(
        find.descendant(
          of: find.byType(EmojiText),
          matching: find.byType(Text),
        ),
      );
      final spans = (text.textSpan! as TextSpan).children!;
      expect(spans.whereType<WidgetSpan>(), hasLength(2));
      expect(
        spans.whereType<TextSpan>().map((span) => span.text).join(),
        ' Moscow ·  Berlin 😀',
      );
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('Windows leaves unknown flags in text and measures known flags', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    double? width;
    double? plainWidth;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            width = EmojiText.widthOf(
              context,
              '🇷🇺 Moscow 🇩🇪',
              const TextStyle(fontSize: 20),
            );
            plainWidth = EmojiText.widthOf(
              context,
              'Moscow',
              const TextStyle(fontSize: 20),
            );
            return const EmojiText('🇿🇿 Unknown 🇷🇺 Known');
          },
        ),
      ),
    );
    expect(width, greaterThan(plainWidth!));
    expect(width!.isFinite, isTrue);
    expect(find.byType(CountryFlag), findsOneWidget);
    final text = tester.widget<Text>(
      find.descendant(of: find.byType(EmojiText), matching: find.byType(Text)),
    );
    expect(
      (text.textSpan! as TextSpan).children!
          .whereType<TextSpan>()
          .map((span) => span.text)
          .join(),
      contains('🇿🇿 Unknown'),
    );
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Windows flag assets follow accessibility text scaling', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    Widget page(double scale) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: const Scaffold(body: EmojiText('🇷🇺 Moscow')),
      ),
    );
    await tester.pumpWidget(page(1));
    final normal = tester.getSize(find.byType(CountryFlag));
    await tester.pumpWidget(page(2));
    final enlarged = tester.getSize(find.byType(CountryFlag));
    expect(enlarged.width, greaterThan(normal.width));
    expect(enlarged.height, greaterThan(normal.height));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Other platforms keep the existing emoji font path', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await tester.pumpWidget(const MaterialApp(home: EmojiText('🇷🇺 Moscow')));
    expect(find.byType(CountryFlag), findsNothing);
    final text = tester.widget<Text>(
      find.descendant(of: find.byType(EmojiText), matching: find.byType(Text)),
    );
    final spans = (text.textSpan! as TextSpan).children!;
    expect(spans.whereType<WidgetSpan>(), isEmpty);
    expect(
      spans.whereType<TextSpan>().map((span) => span.text).join(),
      '🇷🇺 Moscow',
    );
    debugDefaultTargetPlatformOverride = null;
  });
}
