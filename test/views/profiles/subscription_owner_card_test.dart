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
  Profile? profile,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: const Locale('en'),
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
  testWidgets('subscription row renders a fetched expiry, not an hourglass', (
    tester,
  ) async {
    final seconds =
        DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch ~/
        1000;
    final profile = _profile().copyWith(
      subscriptionInfo: SubscriptionInfo.formHString(
        'upload=1; download=2; total=100; expire=$seconds',
      ),
    );
    await _pumpCard(tester, 411, profile: profile);

    final date = profile.subscriptionInfo!.expireDate!;
    final printed =
        '${date.day.toString().padLeft(2, '0')}.'
        '${date.month.toString().padLeft(2, '0')}.${date.year}';
    expect(find.textContaining('Expires: $printed'), findsOneWidget);
    expect(find.textContaining('✅'), findsOneWidget);
    expect(find.textContaining('⏳'), findsNothing);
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
    expect(eye.right, lessThan(name.left));
    final placeholder = find.byKey(const Key('profile-qr-placeholder'));
    final toggle = find.byKey(const Key('profile-qr-toggle'));
    expect(placeholder, findsOneWidget);
    expect(find.byGlyph(AppGlyphs.qrCode), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.eye), findsOneWidget);
    expect(tester.getSize(toggle).shortestSide, greaterThanOrEqualTo(48));
    expect(eye.width, greaterThanOrEqualTo(128));
    expect(eye.width, greaterThanOrEqualTo(card.height * .45));
    expect(find.byType(QrCodeView), findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(placeholder, findsNothing);
    expect(find.byGlyph(AppGlyphs.eyeOff), findsOneWidget);
    final qr = tester.getRect(find.byType(QrCodeView));
    expect(qr.width, greaterThanOrEqualTo(128));
    expect(qr.width, qr.height);
    expect(qr.overlaps(tester.getRect(toggle)), isFalse);
    expect(tester.getRect(find.byType(CommonCard)), card);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.byType(QrCodeView), findsNothing);
    expect(placeholder, findsOneWidget);
    expect(tester.getRect(find.byType(CommonCard)), card);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'ticket checkboxes precede the entire mode / core / count label',
    (tester) async {
      await _pumpCard(tester, 411);
      for (final (key, label) in [
        ('mihomo', 'Portal network / Mihomo / 4'),
        ('xray', 'Simple mode / Xray / 3'),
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
    },
  );

  testWidgets(
    'gear replaces assignments with restore and opens a four-action column',
    (tester) async {
      await _pumpCard(tester, 411);
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(
        find.textContaining('Portal network / Mihomo / 4'),
        findsOneWidget,
      );
      expect(find.textContaining('Simple mode / Xray / 3'), findsOneWidget);
      expect(find.byKey(const Key('profile-delete-42')), findsNothing);
      await tester.tap(find.byKey(const Key('profile-settings-42')));
      await tester.pump(const Duration(milliseconds: 350));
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
      expect(details.bottom, lessThanOrEqualTo(extend.top));
      expect(extend.bottom, lessThanOrEqualTo(delete.top));
      expect(delete.bottom, lessThanOrEqualTo(edit.top));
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
      expect(find.textContaining('Client A'), findsOneWidget);
      expect(find.textContaining('Client B'), findsOneWidget);
      for (final id in ['xray-0', 'xray-1']) {
        expect(find.byKey(Key('format-info-$id')), findsOneWidget);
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
    expect(qr.right, lessThan(name.left));
    expect(name.top, lessThan(network.top));
    expect(network.bottom, lessThanOrEqualTo(simple.top));
    expect(refresh.top, lessThan(network.top));
    expect(gear.left, greaterThan(refresh.left));
    expect(simple.right, lessThan(card.right));
    expect(find.byType(Checkbox), findsNWidgets(2));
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
      'format-info-mihomo',
      'format-info-xray',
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
      'format-info-mihomo',
      'format-info-xray',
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
