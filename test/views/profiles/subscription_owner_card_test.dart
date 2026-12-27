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

import '../../helpers/glyph_finders.dart';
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
  Locale locale = const Locale('en'),
  Profile? profile,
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
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: SingleChildScrollView(
                child: ProfileItem(
                  profile: profile ?? _profile(),
                  groupValue: null,
                  onChanged: (_) {},
                  readHealth: _dual,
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
  testWidgets('ticket centers 0.8.02 type without shrinking on narrow cards', (
    tester,
  ) async {
    await _pumpCard(tester, 320);
    void checkType(Finder finder, AppTextStyle token, {double? height}) {
      final label = tester.widget<Text>(finder);
      expect(label.style!.fontSize, token.size, reason: label.data);
      expect(
        label.style!.height,
        height ?? token.leading / token.size,
        reason: label.data,
      );
    }

    final name = find.text('Example subscription');
    final summary = find.byKey(const Key('profile-summary-42'));
    checkType(name, AppTextStyle.headline);
    expect(tester.widget<Text>(name).style!.fontWeight, FontWeight.w600);
    checkType(summary, AppTextStyle.footnote);
    final heading = find.text('Simple mode');
    checkType(heading, AppTextStyle.caption1, height: 1.1);
    checkType(find.text('Use subscription for:'), AppTextStyle.footnote);
    checkType(find.text('Xray'), AppTextStyle.caption2, height: 1.1);
    checkType(find.text('Mihomo'), AppTextStyle.caption2, height: 1.1);
    for (final finder in [name, summary]) {
      expect(tester.widget<Text>(finder).textAlign, TextAlign.center);
    }
    await tester.tap(find.byKey(const Key('format-select-xray')));
    await tester.pump();
    expect(tester.widget<Text>(heading).style!.fontWeight, FontWeight.w600);
    await tester.tap(find.byKey(const Key('profile-settings-42')));
    await tester.pumpAndSettle();
    checkType(name, AppTextStyle.headline);
    checkType(summary, AppTextStyle.footnote);
    checkType(heading, AppTextStyle.caption1, height: 1.1);
    expect(find.text('Xray'), findsOneWidget);
    expect(find.text('Mihomo'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'ticket centers its name and single usage and expiry line above the QR',
    (tester) async {
      final date = DateTime(2027, 6, 15, 19);
      final profile = _profile().copyWith(
        label: 'portal-connect',
        subscriptionInfo: SubscriptionInfo(
          upload: 1 << 30,
          download: 4 << 30,
          total: 100 << 30,
          expire: date.millisecondsSinceEpoch ~/ 1000,
        ),
      );
      await _pumpCard(
        tester,
        411,
        locale: const Locale('ru'),
        profile: profile,
      );
      final summary = find.text('Трафик: 5GB / 100GB · Истекает: 15.06.2027');
      expect(summary, findsOneWidget);
      final card = tester.getRect(find.byType(CommonCard));
      final title = tester.getRect(find.text('portal-connect'));
      final traffic = tester.getRect(summary);
      final qr = tester.getRect(find.byKey(const Key('profile-qr-42')));
      final refresh = tester.getRect(
        find.byKey(const Key('profile-refresh-42')),
      );
      final gear = tester.getRect(find.byKey(const Key('profile-settings-42')));
      expect(title.center.dx, closeTo(card.center.dx, 1));
      expect(traffic.center.dx, closeTo(card.center.dx, 1));
      expect(title.bottom, lessThanOrEqualTo(traffic.top));
      expect(traffic.bottom, lessThanOrEqualTo(qr.top));
      expect(title.right, lessThanOrEqualTo(refresh.left));
      expect(refresh.right, lessThanOrEqualTo(gear.left));
      expect(refresh.center.dy, closeTo(gear.center.dy, 1));
      expect(find.byType(LastUpdateTimeText), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
      final variant = find.text('happ/3.99 · Серверов в сохранённом файле: 7');
      final client = tester.widget<Text>(variant);
      expect(client.style!.fontSize, AppTextStyle.caption2.size);
      expect(client.style!.height, 1.1);
      expect(
        tester.getRect(find.text('Mihomo')).bottom,
        lessThan(tester.getRect(find.text('Xray')).top),
      );
      for (final id in ['xray-0', 'mihomo']) {
        for (final action in ['info', 'restore']) {
          final button = find.byKey(Key('format-$action-$id'));
          expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
          expect(button.hitTestable(), findsOneWidget);
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('ticket hides the credential QR until the eye is tapped', (
    tester,
  ) async {
    await _pumpCard(tester, 411);
    final card = tester.getRect(find.byType(CommonCard));
    final eye = tester.getRect(find.byKey(const Key('profile-qr-42')));
    final name = tester.getRect(find.text('Example subscription'));
    expect(eye.left, greaterThanOrEqualTo(card.left));
    expect(eye.top, greaterThanOrEqualTo(name.bottom));
    final placeholder = find.byKey(const Key('profile-qr-placeholder'));
    final toggle = find.byKey(const Key('profile-qr-toggle'));
    expect(placeholder, findsOneWidget);
    expect(find.byGlyph(AppGlyphs.qrCode), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.eye), findsOneWidget);
    expect(tester.getSize(toggle).shortestSide, greaterThanOrEqualTo(48));
    expect(tester.getCenter(toggle), eye.center);
    expect(eye.width, greaterThanOrEqualTo(128));
    expect(eye.width, greaterThanOrEqualTo(card.height * .45));
    expect(find.byType(QrCodeView), findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(placeholder, findsNothing);
    expect(find.byGlyph(AppGlyphs.eyeOff), findsOneWidget);
    final qr = tester.getRect(find.byType(QrCodeView));
    expect(qr.width, greaterThanOrEqualTo(128));
    expect(qr.width, closeTo(qr.height, .001));
    expect(qr.overlaps(tester.getRect(toggle)), isFalse);
    expect(tester.getRect(find.byType(CommonCard)), card);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.byType(QrCodeView), findsNothing);
    expect(placeholder, findsOneWidget);
    expect(tester.getRect(find.byType(CommonCard)), card);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('release selectors keep each checkbox before the mode and core', (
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
      expect(box.right, lessThanOrEqualTo(text.left));
      expect(box.shortestSide, greaterThanOrEqualTo(48));
      expect(box.top, lessThan(text.bottom));
      expect(box.bottom, greaterThan(text.top));
      await tester.tap(checkbox);
      await tester.pump();
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('gear opens a menu without replacing or moving the selectors', (
    tester,
  ) async {
    await _pumpCard(tester, 411);
    final gear = find.byKey(const Key('profile-settings-42'));
    final stable = [
      find.byType(CommonCard),
      find.byKey(const Key('profile-qr-42')),
      find.byKey(const Key('profile-refresh-42')),
      find.text('Simple mode'),
      find.text('Portal network'),
      find.byKey(const Key('format-restore-mihomo')),
    ];
    final before = stable.map(tester.getRect).toList();
    expect(find.byKey(const Key('profile-delete-42')), findsNothing);
    await tester.tap(gear);
    await tester.pumpAndSettle();
    expect(stable.map(tester.getRect), orderedEquals(before));
    expect(find.byType(Checkbox), findsNWidgets(2));
    expect(find.byGlyph(AppGlyphs.undo), findsNWidgets(2));
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('format-restore-xray')))
          .onPressed,
      isNull,
      reason: 'restore must not run without a certified backup',
    );
    var bottom = tester
        .getRect(find.byKey(const Key('profile-summary-42')))
        .bottom;
    for (final key in ['details', 'extend', 'delete', 'edit']) {
      final button = find.byKey(Key('profile-$key-42'));
      expect(button.hitTestable(), findsOneWidget);
      final rect = tester.getRect(button);
      expect(rect.top, greaterThanOrEqualTo(bottom));
      expect(rect.right, closeTo(tester.getRect(gear).right, 1));
      bottom = rect.bottom;
    }
    await tester.tap(gear);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-delete-42')), findsNothing);
    expect(stable.map(tester.getRect), orderedEquals(before));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('320 dp large text keeps the menu reachable by scrolling', (
    tester,
  ) async {
    await _pumpCard(tester, 320, scale: 3);
    final card = tester.getRect(find.byType(CommonCard));
    await tester.tap(find.byKey(const Key('profile-settings-42')));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(CommonCard)), card);
    for (final name in ['details', 'extend', 'delete', 'edit']) {
      final button = find.byKey(Key('profile-$name-42'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
      final rect = tester.getRect(button);
      expect(rect.right, lessThanOrEqualTo(card.right));
      expect(rect.left, greaterThanOrEqualTo(card.left));
      expect(rect.shortestSide, greaterThanOrEqualTo(48));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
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
            matching: find.text('$name · Servers in the saved file: $count'),
          ),
          findsOneWidget,
        );
        for (final action in ['info', 'restore']) {
          final target = tester.getRect(find.byKey(Key('format-$action-$id')));
          expect(
            target.right,
            lessThanOrEqualTo(tester.getRect(find.byType(CommonCard)).right),
          );
          expect(target.shortestSide, greaterThanOrEqualTo(48));
        }
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('ticket keeps QR on left, header above formats on right', (
    tester,
  ) async {
    await _pumpCard(tester, 1200);
    final card = tester.getRect(find.byType(CommonCard));
    final qr = tester.getRect(find.byKey(const Key('profile-qr-42')));
    final name = tester.getRect(find.text('Example subscription'));
    final network = tester.getRect(
      find.byKey(const Key('format-select-mihomo')),
    );
    final simple = tester.getRect(find.byKey(const Key('format-select-xray')));
    final refresh = tester.getRect(find.byKey(const Key('profile-refresh-42')));
    final gear = tester.getRect(find.byKey(const Key('profile-settings-42')));
    expect(qr.right, lessThanOrEqualTo(simple.left));
    expect(name.center.dx, closeTo(card.center.dx, 1));
    expect(name.bottom, lessThanOrEqualTo(qr.top));
    expect(network.bottom, lessThanOrEqualTo(simple.top));
    expect(refresh.top, lessThan(network.top));
    expect(gear.left, greaterThan(refresh.left));
    expect(simple.right, lessThan(card.right));
    expect(find.byType(Checkbox), findsNWidgets(2));
    final summary = tester.getRect(find.byKey(const Key('profile-summary-42')));
    await tester.tap(find.byKey(const Key('profile-settings-42')));
    await tester.pumpAndSettle();
    final details = tester.getRect(find.byKey(const Key('profile-details-42')));
    expect(details.right, closeTo(gear.right, 1));
    expect(details.top, closeTo(summary.bottom, 6));
    expect(tester.getRect(find.byType(CommonCard)), card);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      'profile-settings-42',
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
      'profile-settings-42',
    ]) {
      final rect = tester.getRect(find.byKey(Key(key)));
      expect(rect.right, lessThanOrEqualTo(card.right), reason: key);
      expect(rect.bottom, lessThanOrEqualTo(card.bottom), reason: key);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
