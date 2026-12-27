import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/views/profiles/import_choices.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/l10n/l10n.dart';

void main() {
  test('clean single-format imports keep their routing defaults', () {
    expect(
      shouldAskSubscriptionImportChoice(
        networkAvailable: true,
        simpleAvailable: false,
      ),
      isFalse,
    );
    expect(
      shouldAskSubscriptionImportChoice(
        networkAvailable: false,
        simpleAvailable: true,
      ),
      isFalse,
    );
    expect(
      shouldAskSubscriptionImportChoice(
        networkAvailable: true,
        simpleAvailable: false,
      ),
      isFalse,
    );
  });

  test('two usable formats require a choice', () {
    expect(
      shouldAskSubscriptionImportChoice(
        networkAvailable: true,
        simpleAvailable: true,
      ),
      isTrue,
    );
  });

  test('converted link-list Mihomo body is not an independent format', () {
    const yaml = '''proxies:
  - name: Node
    type: vless
    server: node.example
    port: 443
proxy-groups:
  - name: PORTAL
    type: select
    proxies: [Node]
rules:
  - MATCH,PORTAL
''';
    const links =
        'vless://00000000-0000-4000-8000-000000000001@node.example:443#Node';
    expect(isPlainXrayLinkList(yaml, links), isTrue);
    expect(
      isPlainXrayLinkList(
        yaml,
        links.replaceAll('node.example', 'other.example'),
      ),
      isFalse,
    );
    expect(isPlainXrayLinkList(yaml, null), isFalse);
  });

  test('owner panel metadata suppresses a format choice', () {
    const owner = ProviderHeaders({
      'profile-title': 'portal-connect Статус Active 177.55 GiB | 0',
      'profile-web-page-url': 'https://t.me/portal_connect',
    });
    expect(isOwnerSubscription(owner), isTrue);
    expect(
      shouldAskSubscriptionImportChoice(
        networkAvailable: true,
        simpleAvailable: true,
        ownerProvider: isOwnerSubscription(owner),
      ),
      isFalse,
    );
    expect(
      isOwnerSubscription(
        const ProviderHeaders({
          'profile-title': 'portal-connect Статус Active 163.76 GiB | 0',
          'announce': 'saved-j Portal: an active subscription',
        }),
      ),
      isTrue,
    );
    expect(
      isOwnerSubscription(
        const ProviderHeaders({'profile-title': 'portal-connect clone'}),
      ),
      isFalse,
    );
  });

  testWidgets('navigator context opens choices with Portal localizations', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          AppUiLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        home: const Scaffold(body: SizedBox.shrink()),
      ),
    );
    await tester.pumpAndSettle();

    final future = showSubscriptionImportDialog(
      navigatorKey.currentContext!,
      networkAvailable: true,
      simpleAvailable: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('Mihomo'), findsOneWidget);
    expect(find.text('Xray / WireGuard'), findsOneWidget);
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    final choice = await future;
    expect(choice?.network, isTrue);
    expect(choice?.simple, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ambiguous import asks for slots but keeps service rules', (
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
    expect(find.text('Mihomo'), findsOneWidget);
    expect(find.text('Xray / WireGuard'), findsOneWidget);
    expect(find.text('Video'), findsNothing);
    expect(find.text('Banking'), findsNothing);
    await tester.tap(find.text('Simple mode'));
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    expect(result?.network, isTrue);
    expect(result?.simple, isFalse);
  });
}
