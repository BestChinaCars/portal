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
  TicketConnectionReader readConnectedAt = readTicketConnection,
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
                  clock: () => DateTime(2027, 1, 12, 12),
                  readHealth: _dual,
                  readConnectedAt: readConnectedAt,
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
      expect(label.textAlign, TextAlign.center, reason: label.data);
    }

    final name = find.text('Example subscription');
    final summary = find.byKey(const Key('profile-summary-42'));
    checkType(name, AppTextStyle.headline);
    expect(tester.widget<Text>(name).style!.fontWeight, FontWeight.w600);
    checkType(summary, AppTextStyle.footnote);
    final heading = find.text('Simple mode');
    checkType(heading, AppTextStyle.caption1, height: 1.1);
    final count = find.text('3 nodes x-ray');
    checkType(count, AppTextStyle.footnote);
    expect(
      tester.getCenter(heading).dx,
      closeTo(tester.getCenter(count).dx, 1),
    );
    await tester.tap(find.byKey(const Key('format-select-xray')));
    await tester.pump();
    expect(tester.widget<Text>(heading).style!.fontWeight, FontWeight.w600);
    await tester.tap(find.byKey(const Key('profile-settings-42')));
    await tester.pumpAndSettle();
    checkType(name, AppTextStyle.headline);
    checkType(summary, AppTextStyle.footnote);
    checkType(heading, AppTextStyle.caption1, height: 1.1);
    final time = find.textContaining('Last connected:').first;
    checkType(time, AppTextStyle.footnote);
    expect(tester.getCenter(heading).dx, closeTo(tester.getCenter(time).dx, 1));
    final gear = tester.getCenter(find.byKey(const Key('profile-settings-42')));
    for (final action in ['details', 'edit', 'delete', 'extend']) {
      final button = find.byKey(Key('profile-$action-42'));
      expect(tester.getCenter(button).dx, closeTo(gear.dx, 1));
      expect(tester.getSize(button), const Size.square(48));
    }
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
      final summary = find.text('5/100гб, до 15.06.2027 (154 дня)');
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
      expect(find.byType(LastUpdateTimeText), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('each restore timestamp belongs to its own saved format', (
    tester,
  ) async {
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
      readConnectedAt: (_, key, member) async => switch (key) {
        'network:mihomo' => DateTime(2026, 12, 26, 16, 53),
        'simple:xray:xray-0' => DateTime(2026, 12, 25, 19, 12),
        _ => null,
      },
    );
    final gear = find.byKey(const Key('profile-settings-42'));
    await tester.pumpAndSettle();
    final variant = find.text('happ 3.99');
    final client = tester.widget<Text>(variant);
    expect(client.style!.fontSize, AppTextStyle.caption2.size);
    expect(client.style!.height, 1.1);
    expect(client.textAlign, TextAlign.center);
    expect(
      tester.getCenter(variant).dx,
      closeTo(tester.getCenter(find.text('простой режим')).dx, 1),
    );
    expect(
      find.textContaining('7 нод'),
      findsNothing,
      reason: 'Do not repeat a stale count from the UA record.',
    );
    final card = tester.getRect(find.byType(CommonCard));
    await tester.tap(gear);
    await tester.pumpAndSettle();
    final rail = tester.getRect(find.byKey(const Key('profile-details-42')));
    final qr = tester.getRect(find.byKey(const Key('profile-qr-42')));
    expect(tester.getRect(find.byType(CommonCard)), card);
    for (final (key, stamp) in [
      ('xray-0', '25.12.2026 19:12'),
      ('mihomo', '26.12.2026 16:53'),
    ]) {
      final target = find.byKey(Key('format-option-$key'));
      final label = find.descendant(
        of: target,
        matching: find.text('последнее подключение:\n$stamp'),
      );
      final icon = tester.getRect(find.byKey(Key('format-restore-$key')));
      final time = tester.getRect(label);
      expect(icon.shortestSide, greaterThanOrEqualTo(48));
      expect(icon.left, greaterThanOrEqualTo(qr.right));
      expect(time.left, greaterThan(icon.center.dx));
      expect(time.right, lessThanOrEqualTo(rail.left));
      expect(qr.top, lessThanOrEqualTo(time.top));
      expect(time.bottom, lessThanOrEqualTo(qr.bottom));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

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

  testWidgets('Simple then Network, each with a leading checkbox and a count', (
    tester,
  ) async {
    await _pumpCard(tester, 411);
    for (final (key, label) in [
      ('mihomo', '4 nodes'),
      ('xray', '3 nodes x-ray'),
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

  testWidgets(
    'gear replaces assignments with restore and opens a four-action column',
    (tester) async {
      await _pumpCard(tester, 411);
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(find.textContaining('4 nodes'), findsOneWidget);
      expect(find.textContaining('3 nodes x-ray'), findsOneWidget);
      expect(find.byKey(const Key('profile-delete-42')), findsNothing);
      await tester.tap(find.byKey(const Key('profile-settings-42')));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byKey(const Key('format-restore-mihomo')), findsOneWidget);
      expect(find.byKey(const Key('format-restore-xray')), findsOneWidget);
      expect(find.byGlyph(AppGlyphs.undo), findsNWidgets(2));
      expect(find.text('Restore'), findsNothing);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('format-restore-xray')))
            .onPressed,
        isNull,
        reason: 'restore must not run without a certified backup',
      );
      for (final key in ['details', 'extend', 'delete', 'edit']) {
        expect(find.byKey(Key('profile-$key-42')), findsOneWidget);
      }
      final details = tester.getRect(
        find.byKey(const Key('profile-details-42')),
      );
      final extend = tester.getRect(find.byKey(const Key('profile-extend-42')));
      final delete = tester.getRect(find.byKey(const Key('profile-delete-42')));
      final edit = tester.getRect(find.byKey(const Key('profile-edit-42')));
      expect(details.bottom, lessThanOrEqualTo(edit.top));
      expect(edit.bottom, lessThanOrEqualTo(delete.top));
      expect(delete.bottom, lessThanOrEqualTo(extend.top));
      expect(find.byKey(const Key('profile-refresh-42')), findsNothing);
      expect(find.text('3 nodes x-ray'), findsNothing);
      expect(find.textContaining('Last connected:'), findsNWidgets(2));
      final summary = tester.getRect(
        find.byKey(const Key('profile-summary-42')),
      );
      expect(details.top, greaterThanOrEqualTo(summary.bottom));
      for (final stamp in find.textContaining('Last connected:').evaluate()) {
        final rect = tester.getRect(find.byWidget(stamp.widget));
        expect(rect.right, lessThanOrEqualTo(details.left));
      }
      await tester.tap(find.byKey(const Key('profile-settings-42')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(find.byKey(const Key('profile-delete-42')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    '320 dp large text keeps the edit actions and restore rows inside',
    (tester) async {
      await _pumpCard(tester, 320, scale: 3);
      final original = tester.getRect(find.byType(CommonCard));
      await tester.tap(find.byKey(const Key('profile-settings-42')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final card = tester.getRect(find.byType(CommonCard));
      expect(card, original);
      final actions = find.byKey(const Key('profile-edit-42'));
      final menu = find
          .ancestor(of: actions, matching: find.byType(SingleChildScrollView))
          .first;
      final firstRestore = tester.getRect(
        find.byKey(const Key('format-restore-xray')),
      );
      expect(tester.getRect(menu).bottom, lessThanOrEqualTo(firstRestore.top));
      expect(
        tester.getSize(find.byKey(const Key('format-option-mihomo'))).height,
        lessThan(700),
        reason: 'the restore icon must leave room for the description',
      );
      for (final key in [
        'format-restore-mihomo',
        'format-restore-xray',
        'profile-details-42',
        'profile-extend-42',
        'profile-delete-42',
        'profile-edit-42',
      ]) {
        final rect = tester.getRect(find.byKey(Key(key)));
        expect(rect.right, lessThanOrEqualTo(card.right), reason: key);
        expect(rect.left, greaterThanOrEqualTo(card.left), reason: key);
        expect(rect.height, greaterThanOrEqualTo(48), reason: key);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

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
      expect(find.text('Simple mode'), findsOneWidget);
      expect(find.text('Client A'), findsOneWidget);
      final heading = tester.getRect(find.text('Simple mode'));
      expect(
        heading.bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const Key('format-select-xray-0'))).top,
        ),
      );
      expect(find.textContaining('Client B'), findsOneWidget);
      for (final id in ['xray-0', 'xray-1']) {
        expect(find.byKey(Key('format-select-$id')), findsOneWidget);
        expect(find.byKey(Key('format-restore-$id')), findsNothing);
      }
      await tester.tap(find.byKey(const Key('profile-settings-42')));
      await tester.pump(const Duration(milliseconds: 350));
      for (final id in ['xray-0', 'xray-1']) {
        final restore = tester.getRect(find.byKey(Key('format-restore-$id')));
        expect(
          restore.right,
          lessThanOrEqualTo(tester.getRect(find.byType(CommonCard)).right),
        );
      }
      expect(find.byKey(const Key('profile-restore-42')), findsNothing);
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
    expect(simple.bottom, lessThanOrEqualTo(network.top));
    expect(refresh.top, lessThan(network.top));
    expect(gear.left, greaterThan(refresh.left));
    expect(simple.right, lessThan(card.right));
    expect(find.byType(Checkbox), findsNWidgets(2));
    final summary = tester.getRect(find.byKey(const Key('profile-summary-42')));
    await tester.tap(find.byKey(const Key('profile-settings-42')));
    await tester.pumpAndSettle();
    final details = tester.getRect(find.byKey(const Key('profile-details-42')));
    expect(details.left, greaterThanOrEqualTo(summary.right));
    expect(details.top, closeTo(gear.bottom, 6));
    expect(details.top, lessThan(summary.bottom));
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
