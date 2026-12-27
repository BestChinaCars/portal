import 'package:fl_clash/agent/access.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

void main() {
  testWidgets('opening access alone never starts a listener', (tester) async {
    var started = false;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(
            body: AgentAccess(
              start: () {
                started = true;
                throw StateError('sensitive path');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(started, isFalse);
    await tester.tap(find.byKey(const Key('agent-enable')));
    await tester.pumpAndSettle();
    expect(started, isTrue);
    expect(find.textContaining('sensitive'), findsNothing);
    expect(find.byKey(const Key('agent-error')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
