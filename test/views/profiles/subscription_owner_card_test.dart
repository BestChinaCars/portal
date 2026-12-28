import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_lights.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/glyph_finders.dart';
import '../../helpers/scratch_temp.dart';
import '../../helpers/test_app.dart';

Future<SubscriptionHealth> _dual(Profile _) async => (
  mihomo: const FormatHealth(4, null),
  xray: const FormatHealth(3, null),
  wireguard: const FormatHealth(0, FormatProblem.missing),
  amnezia: false,
);

Profile _profile() =>
    Profile.normal(
      label: 'Example subscription',
      url: 'https://example.invalid/subscription',
    ).copyWith(
      id: 42,
      subscriptionInfo: const SubscriptionInfo(
        upload: 1024,
        total: 1073741824,
        expire: 4102444800,
      ),
      lastUpdateDate: DateTime.utc(2026, 1, 1),
    );

Future<ProviderContainer> _pumpCard(
  WidgetTester tester,
  double width, {
  double scale = 1,
  bool disableAnimations = false,
  Locale locale = const Locale('en'),
  Profile? profile,
  SubscriptionHealthReader readHealth = _dual,
  VariantBodyReader readVariantBody = readProfileVariantBody,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: locale,
        child: Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: disableAnimations,
              ),
              child: SingleChildScrollView(
                child: ProfileItem(
                  profile: profile ?? _profile(),
                  groupValue: null,
                  onChanged: (_) {},
                  readHealth: readHealth,
                  readVariantBody: readVariantBody,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  testWidgets(
    'ticket distinguishes account, plan, email, traffic and expiry without exposing link credentials',
    (tester) async {
      final profile = _profile().copyWith(
        label: 'Personal',
        providerHeaders: {
          'profile-title': 'Service',
          'subscription-name': 'Yearly',
          'subscription-username': 'subscriber',
          'profile-email': 'member@example.invalid',
          'subscription-devices': '2',
          'subscription-device-limit': '4',
          'subscription-status': 'ACTIVE',
          'subscription-reset-at': '2030-01-01T10:00:00Z',
          'profile-update-interval': '6',
          'announce': 'Some news https://panel.invalid/secret',
          'support-url': 'https://help.invalid/path',
          'profile-web-page-url': 'https://panel.invalid/secret',
          'authorization': 'hidden-value',
          'x-hwid': 'hidden-device',
        },
        subscriptionInfo: const SubscriptionInfo(
          download: 1024,
          total: 0,
          expire: 1893456000,
        ),
      );
      await _pumpCard(tester, 320, profile: profile);
      expect(find.text('Service'), findsOneWidget);
      expect(find.text('Yearly'), findsOneWidget);
      expect(find.text('member@example.invalid'), findsOneWidget);
      expect(find.text('2 / 4'), findsOneWidget);
      expect(find.textContaining('Some news'), findsNothing);
      expect(find.byKey(const Key('profile-account-42')), findsOneWidget);
      await tester.tap(find.text('Yearly'));
      await tester.pumpAndSettle();
      for (final text in [
        'Personal',
        'Yearly',
        'subscriber',
        'member@example.invalid',
        '2 / 4',
        'ACTIVE',
        '2030',
        '6 hours',
        'Some news',
        'Support',
        'Website',
      ]) {
        expect(find.textContaining(text), findsWidgets, reason: text);
      }
      for (final text in [
        'hidden-value',
        'hidden-device',
        'https://',
        'secret',
        '♾',
        '∞',
      ]) {
        expect(find.textContaining(text), findsNothing, reason: text);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a title with usage alone does not assert unlimited traffic or time',
    (tester) async {
      await _pumpCard(
        tester,
        360,
        profile: _profile().copyWith(
          label: 'Service',
          providerHeaders: {
            'profile-title': 'Service Status Active 12.35 GiB | 0',
          },
          subscriptionInfo: null,
        ),
      );
      expect(find.textContaining('12.35 GiB'), findsOneWidget);
      expect(find.textContaining('♾'), findsNothing);
      expect(find.textContaining('Email'), findsNothing);
      expect(find.textContaining('Never expires'), findsNothing);
    },
  );

  Future<void> restore(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('profile-menu-42')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore').last);
    await tester.pumpAndSettle();
  }

  for (final width in [320.0, 411.0, 1200.0]) {
    testWidgets('ticket geometry, hidden QR and menu at $width', (
      tester,
    ) async {
      await _pumpCard(tester, width);
      final card = tester.getRect(find.byType(CommonCard));
      final qr = tester.getRect(find.byKey(const Key('profile-qr-42')));
      final title = tester.getRect(find.text('Example subscription'));
      expect(title.left, greaterThanOrEqualTo(qr.right));
      final refresh = find.byKey(const Key('profile-refresh-42'));
      expect(
        find.descendant(of: refresh, matching: find.byType(LastUpdateTimeText)),
        findsOneWidget,
      );
      expect(find.byKey(const Key('profile-account-42')), findsNothing);
      expect(find.byType(QrCodeView), findsNothing);
      if (width >= 411) expect(card.height, lessThanOrEqualTo(265));
      await tester.tap(find.byKey(const Key('profile-qr-42')));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(QrCodeView)).width,
        greaterThanOrEqualTo(144),
      );
      await tester.tap(find.text('Close').last);
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsNothing);
      expect(tester.getRect(find.byType(CommonCard)), card);
      await tester.longPress(find.text('Example subscription'));
      await tester.pumpAndSettle();
      for (final label in ['Edit', 'Details', 'Delete', 'Restore']) {
        expect(find.text(label), findsWidgets);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('reject unsafe or credential links and omit absent identity', (
    tester,
  ) async {
    for (final link in [
      'http://example.invalid',
      'https://user:pass@example.invalid',
      _profile().url,
    ]) {
      await _pumpCard(
        tester,
        320,
        profile: _profile().copyWith(
          providerHeaders: {'profile-web-page-url': link},
        ),
      );
      expect(find.byKey(const Key('profile-account-42')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'release selector keeps the client, count and actions with its own format',
    (tester) async {
      final profile = _profile().copyWith(
        subscriptionVariants: const [
          SubscriptionVariant(
            id: 'xray-0',
            format: SimplePortalFormat.xray,
            userAgent: 'happ/3.99',
            serverCount: 7,
          ),
        ],
      );
      await _pumpCard(
        tester,
        411,
        profile: profile,
        locale: const Locale('ru'),
        readVariantBody: (_, _) async => null,
      );
      final variant = find.text('happ/3.99, 7 нод');
      final client = tester.widget<Text>(variant);
      expect(client.style!.fontSize, AppTextStyle.caption2.size);
      expect(client.style!.height, 1.1);
      expect(find.text('Mihomo, 4 нод'), findsOneWidget);
      for (final id in ['xray-0', 'mihomo']) {
        for (final action in ['info', 'restore']) {
          expect(find.byKey(Key('format-$action-$id')), findsNothing);
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('release selectors keep each checkbox after the mode and core', (
    tester,
  ) async {
    await _pumpCard(tester, 411);
    for (final (key, label) in [
      ('mihomo', 'Portal network'),
      ('xray', 'Simple mode'),
    ]) {
      final checkbox = find.descendant(
        of: find.byKey(Key('format-option-$key')),
        matching: find.byType(Checkbox),
      );
      final box = tester.getRect(checkbox);
      final text = tester.getRect(find.textContaining(label));
      expect(box.left, greaterThanOrEqualTo(text.right));
      expect(box.shortestSide, greaterThanOrEqualTo(48));
      expect(box.top, lessThan(text.bottom));
      expect(box.bottom, greaterThan(text.top));
      await tester.tap(checkbox);
      await tester.pump();
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'restore swaps selectors for arrows, hides QR and explains an empty backup',
    (tester) async {
      final root = scratchTempDir('empty_ticket_');
      addTearDown(() => trashDir(root));
      await tester.runAsync(() async {
        await useAppPaths(root);
        await _profile().file;
      });
      await _pumpCard(tester, 411);
      final hint = find.text(
        'Connect once with the selected configuration so the system can create a backup.',
      );
      await restore(tester);
      for (var i = 0; i < 100 && hint.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('No backup available'), findsNWidgets(2));
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byType(LastUpdateTimeText), findsNothing);
      expect(hint, findsOneWidget);
      for (final mode in ['mihomo', 'xray']) {
        final button = find.byKey(Key('format-restore-$mode'));
        expect(tester.widget<IconButton>(button).onPressed, isNull);
        expect(
          find.descendant(of: button, matching: find.byGlyph(AppGlyphs.undo)),
          findsOneWidget,
        );
        expect(
          tester.getRect(button).bottom,
          lessThanOrEqualTo(tester.getRect(hint).top),
        );
      }
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(find.byType(LastUpdateTimeText), findsOneWidget);
      expect(find.byType(QrCodeView), findsNothing);
      expect(hint, findsNothing);
    },
  );

  testWidgets('restore exits on outside tap', (tester) async {
    await _pumpCard(tester, 320);
    await restore(tester);
    await tester.tapAt(const Offset(2, 850));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNWidgets(2));
  });

  for (final width in [320.0, 1200.0]) {
    testWidgets('each variant gets its own restore action at $width', (
      tester,
    ) async {
      final profile = _profile().copyWith(
        subscriptionVariants: const [
          SubscriptionVariant(
            id: 'xray-0',
            format: SimplePortalFormat.xray,
            userAgent: 'Client A',
            serverCount: 2,
          ),
          SubscriptionVariant(
            id: 'xray-1',
            format: SimplePortalFormat.xray,
            userAgent: 'Client B',
            serverCount: 3,
          ),
        ],
      );
      await _pumpCard(tester, width, profile: profile);
      expect(find.text('Simple mode'), findsNWidgets(2));
      for (final (id, name, count) in [
        ('xray-0', 'Client A', 2),
        ('xray-1', 'Client B', 3),
      ]) {
        final selector = find.byKey(Key('format-select-$id'));
        expect(
          find.descendant(
            of: selector,
            matching: find.text('$name, $count nodes'),
          ),
          findsOneWidget,
        );
      }
      await restore(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('Client A'), findsOneWidget);
      expect(find.textContaining('Client B'), findsOneWidget);
      for (final id in ['xray-0', 'xray-1']) {
        expect(find.byKey(Key('format-restore-$id')), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('both choices can be checked without cancelling each other', (
    tester,
  ) async {
    final container = await _pumpCard(tester, 411);
    await tester.tap(find.byKey(const Key('format-select-mihomo')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('format-select-xray')));
    await tester.pump();
    final slots = container.read(portalProfileSlotsProvider);
    expect(slots.networkProfileId, 42);
    expect(slots.simpleProfileId, 42);
    expect(slots.simpleProfileFormat, SimplePortalFormat.xray);
    final card = tester.getRect(find.byType(CommonCard));
    for (final key in const [
      'format-select-mihomo',
      'format-select-xray',
      'profile-refresh-42',
      'profile-qr-42',
      'profile-menu-42',
    ]) {
      final rect = tester.getRect(find.byKey(Key(key)));
      expect(rect.right, lessThanOrEqualTo(card.right), reason: key);
      expect(rect.bottom, lessThanOrEqualTo(card.bottom), reason: key);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('clearing one mode does not clear the other mode', (
    tester,
  ) async {
    final container = await _pumpCard(tester, 411);
    await tester.tap(find.byKey(const Key('format-select-mihomo')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('format-select-xray')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('format-select-mihomo')));
    await tester.pump();
    final slots = container.read(portalProfileSlotsProvider);
    expect(slots.networkProfileId, isNull);
    expect(slots.simpleProfileId, 42);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('320 dp card at 3x text scale keeps all controls inside', (
    tester,
  ) async {
    await _pumpCard(tester, 320, scale: 3);
    final card = tester.getRect(find.byType(CommonCard));
    for (final key in const [
      'format-select-mihomo',
      'format-select-xray',
      'profile-refresh-42',
      'profile-qr-42',
      'profile-menu-42',
    ]) {
      final rect = tester.getRect(find.byKey(Key(key)));
      expect(rect.right, lessThanOrEqualTo(card.right), reason: key);
      expect(rect.bottom, lessThanOrEqualTo(card.bottom), reason: key);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
