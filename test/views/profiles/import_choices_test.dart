import 'package:fl_clash/views/profiles/import_choices.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/l10n/l10n.dart';

void main() {
  testWidgets('ambiguous import asks for a slot and service rules', (
    tester,
  ) async {
    SubscriptionImportChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          DefaultMaterialLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showSubscriptionImportDialog(
                  context,
                  networkAvailable: true,
                  simpleAvailable: true,
                  services: const ['Video', 'Banking'],
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Banking'), findsOneWidget);
    await tester.tap(find.text('Banking'));
    await tester.tap(find.text('Simple mode'));
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    expect(result?.network, isTrue);
    expect(result?.simple, isFalse);
    expect(result?.services, ['Video']);
  });
}
