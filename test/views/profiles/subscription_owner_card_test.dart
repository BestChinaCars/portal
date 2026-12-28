import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_lights.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph;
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

  const actions = ['details', 'delete', 'restore', 'refresh'];

  testWidgets(
    'ticket has four ordered actions, edit beside info and a compact height',
    (tester) async {
      await _pumpCard(tester, 411);
      expect(find.byKey(const Key('profile-settings-42')), findsNothing);
      expect(find.byKey(const Key('profile-extend-42')), findsNothing);
      final info = tester.getRect(find.byKey(const Key('profile-details-42')));
      final edit = tester.getRect(find.byKey(const Key('profile-edit-42')));
      expect(edit.right, lessThanOrEqualTo(info.left));
      expect(edit.center.dy, closeTo(info.center.dy, 1));
      expect(
        tester.getRect(find.byType(CommonCard)).height,
        lessThanOrEqualTo(265),
      );
      final column = info.center.dx;
      var bottom = 0.0;
      for (final name in actions) {
        final button = find.byKey(Key('profile-$name-42'));
        expect(button.hitTestable(), findsOneWidget);
        final control = tester.widget<IconButton>(button);
        expect(
          tester.getSemantics(button).label,
          control.tooltip,
          reason: name,
        );
        final rect = tester.getRect(button);
        expect(rect.center.dx, closeTo(column, .1));
        expect(rect.top, greaterThanOrEqualTo(bottom));
        expect(rect.shortestSide, greaterThanOrEqualTo(48));
        bottom = rect.bottom;
      }
    },
  );

  for (final width in [320.0, 411.0, 1200.0]) {
    testWidgets('ticket title and action glyphs share an axis at $width', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        width,
        profile: _profile().copyWith(label: 'portal-connect'),
      );
      final title = tester.getRect(find.text('portal-connect'));
      for (final name in ['edit', 'details']) {
        final button = find.byKey(Key('profile-$name-42'));
        final glyph = find.descendant(
          of: button,
          matching: find.byType(GlyphIcon),
        );
        expect(tester.getCenter(glyph).dy, closeTo(title.center.dy, .5));
        expect(tester.getRect(button).left, greaterThanOrEqualTo(title.right));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('last update centers in the remaining ticket space at $width', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        width,
        locale: const Locale('ru'),
        profile: _profile().copyWith(lastUpdateDate: DateTime.now()),
        // A single format on desktop leaves extra room under the selectors:
        // the QR and the rail determine the ticket's minimum height.
        readHealth: width < 1000
            ? _dual
            : (_) async => (
                mihomo: const FormatHealth(4, null),
                xray: const FormatHealth(0, FormatProblem.missing),
                wireguard: const FormatHealth(0, FormatProblem.missing),
                amnezia: false,
              ),
      );
      final qr = tester.getRect(find.byKey(const Key('profile-qr-42')));
      final rail = tester.getRect(find.byKey(const Key('profile-rail-42')));
      final formats = tester.getRect(find.byType(SubscriptionFormatsLights));
      final time = tester.getRect(find.text('Только что'));
      expect(time.left - qr.right, closeTo(rail.left - time.right, .5));
      expect(time.top - formats.bottom, closeTo(rail.bottom - time.bottom, .5));
      expect(time.top, greaterThan(formats.bottom));
      if (width >= 1000) {
        expect(time.top - formats.bottom, greaterThan(time.height));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  const names = ['Details', 'Delete', 'Restore', 'Sync'];

  testWidgets(
    'hover slides only the pointed label left without moving the card',
    (tester) async {
      await _pumpCard(tester, 1200);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final button = find.byKey(const Key('profile-delete-42'));
      final icon = tester.getRect(button);
      final card = tester.getRect(find.byType(CommonCard));
      final formats = tester.getRect(find.byType(SubscriptionFormatsLights));
      expect(find.text('Delete'), findsNothing);
      await mouse.moveTo(icon.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 35));
      final sliding = tester.getRect(find.text('Delete'));
      await tester.pumpAndSettle();
      final text = tester.getRect(find.text('Delete'));
      expect(text.left, lessThan(sliding.left));
      expect(text.right, lessThan(icon.left));
      expect(text.center.dy, closeTo(icon.center.dy, 1));
      expect(tester.getRect(button), icon);
      expect(tester.getRect(find.byType(CommonCard)), card);
      expect(tester.getRect(find.byType(SubscriptionFormatsLights)), formats);
      for (final other in names.where((name) => name != 'Delete')) {
        expect(find.text(other), findsNothing);
      }
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsNothing);
    },
  );

  testWidgets(
    'reduced motion presents the full hover label on the first frame',
    (tester) async {
      await _pumpCard(tester, 800, scale: 2, disableAnimations: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final button = find.byKey(const Key('profile-restore-42'));
      await mouse.moveTo(tester.getCenter(button));
      await tester.pump();
      final initial = tester.getRect(find.text('Restore'));
      expect(initial.right, lessThan(tester.getRect(button).left));
      expect(initial.height, greaterThan(24));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Restore')), initial);
    },
  );

  testWidgets(
    'large compact captions fit their rows and invoke the same actions',
    (tester) async {
      await _pumpCard(tester, 320, locale: const Locale('ru'), scale: 2);
      await tester.longPress(find.text('Example subscription'));
      await tester.pumpAndSettle();
      var bottom = 0.0;
      for (final name in actions) {
        final button = find.byKey(Key('profile-$name-42'));
        final label = find.text(tester.widget<IconButton>(button).tooltip!);
        final paragraph = tester.renderObject<RenderParagraph>(label);
        expect(paragraph.didExceedMaxLines, isFalse, reason: name);
        expect(tester.getRect(label).top, greaterThanOrEqualTo(bottom));
        bottom = tester.getRect(label).bottom;
      }
      final restore = find.byKey(const Key('profile-restore-42'));
      final text = find.text('Восстановить');
      await tester.ensureVisible(text);
      await tester.pumpAndSettle();
      await tester.tap(text);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(restore).isSelected, isTrue);
      expect(find.byKey(const Key('format-restore-mihomo')), findsOneWidget);
      expect(text, findsNothing);
    },
  );

  testWidgets('compact long press reveals all names until tapping elsewhere', (
    tester,
  ) async {
    await _pumpCard(tester, 320);
    for (final name in names) {
      expect(find.text(name), findsNothing);
    }
    final card = tester.getRect(find.byType(CommonCard));
    await tester.longPress(find.text('Example subscription'));
    await tester.pumpAndSettle();
    expect(find.byType(CommonPopupMenu), findsNothing);
    for (final (index, name) in names.indexed) {
      final label = tester.getRect(find.text(name));
      final button = tester.getRect(
        find.byKey(Key('profile-${actions[index]}-42')),
      );
      expect(label.right, lessThan(button.left));
      expect(label.center.dy, closeTo(button.center.dy, 1));
    }
    expect(tester.getRect(find.byType(CommonCard)), card);
    expect(find.byType(Checkbox), findsNWidgets(2));
    await tester.tapAt(const Offset(5, 895));
    await tester.pumpAndSettle();
    for (final name in names) {
      expect(find.text(name), findsNothing);
    }
  });

  testWidgets('narrow ticket puts name and metadata right of QR', (
    tester,
  ) async {
    await _pumpCard(tester, 320);
    final qr = tester.getRect(find.byKey(const Key('profile-qr-42')));
    final card = tester.getRect(find.byType(CommonCard));
    expect(qr.height, closeTo(card.height, 2));
    expect(
      tester.getRect(find.text('Example subscription')).left,
      greaterThanOrEqualTo(qr.right),
    );
    expect(find.text('Mihomo, 4 nodes'), findsOneWidget);
    expect(find.text('Xray, 3 nodes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ticket places usage and expiry beside the QR', (tester) async {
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
    await _pumpCard(tester, 411, locale: const Locale('ru'), profile: profile);
    final summary = find.textContaining('5GB / 100GB\n');
    expect(summary, findsOneWidget);
    final card = tester.getRect(find.byType(CommonCard));
    final title = tester.getRect(find.text('portal-connect'));
    final traffic = tester.getRect(summary);
    final qr = tester.getRect(find.byKey(const Key('profile-qr-42')));
    final refresh = tester.getRect(find.byKey(const Key('profile-refresh-42')));
    final first = tester.getRect(find.byKey(const Key('profile-details-42')));
    expect(title.left, greaterThanOrEqualTo(qr.right));
    expect(traffic.left, closeTo(title.left, 1));
    expect(title.bottom, lessThanOrEqualTo(traffic.top));
    expect(traffic.bottom, lessThanOrEqualTo(card.bottom));
    expect(title.right, lessThanOrEqualTo(refresh.left));
    expect(refresh.top, greaterThanOrEqualTo(first.bottom));
    expect(refresh.center.dx, closeTo(first.center.dx, 1));
    expect(find.byType(LastUpdateTimeText), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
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

  testWidgets('ticket hides the credential QR until the eye is tapped', (
    tester,
  ) async {
    await _pumpCard(tester, 411);
    final card = tester.getRect(find.byType(CommonCard));
    final eye = tester.getRect(find.byKey(const Key('profile-qr-42')));
    final name = tester.getRect(find.text('Example subscription'));
    expect(eye.left, greaterThanOrEqualTo(card.left));
    expect(eye.right, lessThanOrEqualTo(name.left));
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
      final restore = find.byKey(const Key('profile-restore-42'));
      final hint = find.text(
        'Connect once with the selected configuration so the system can create a backup.',
      );
      expect(tester.widget<IconButton>(restore).isSelected, isFalse);
      expect(find.byType(LastUpdateTimeText), findsOneWidget);
      expect(hint, findsNothing);
      await tester.tap(find.byKey(const Key('profile-qr-toggle')));
      await tester.pump();
      await tester.tap(restore);
      // Let the real, empty history resolve outside the widget test's fake clock.
      await tester.runAsync(() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      });
      for (var i = 0; i < 100 && hint.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('No backup available'), findsNWidgets(2));
      await tester.pumpAndSettle();
      final pressed = tester.widget<IconButton>(restore);
      expect(pressed.isSelected, isTrue);
      expect(
        pressed.style!.backgroundColor!.resolve({WidgetState.selected}),
        Theme.of(tester.element(restore)).colorScheme.primary,
      );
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
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(restore).isSelected, isFalse);
      expect(find.byType(Checkbox), findsNWidgets(2));
      expect(find.byType(LastUpdateTimeText), findsOneWidget);
      expect(find.byType(QrCodeView), findsNothing);
      expect(hint, findsNothing);
    },
  );

  testWidgets('restore exits on free space inside or outside the ticket', (
    tester,
  ) async {
    await _pumpCard(tester, 411);
    final restore = find.byKey(const Key('profile-restore-42'));
    for (final point in [const Offset(5, 95), const Offset(10, 850)]) {
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(restore).isSelected, isTrue);
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(restore).isSelected, isFalse);
      expect(find.byType(Checkbox), findsNWidgets(2));
    }
  });

  testWidgets(
    '320 dp large text keeps the four rail actions reachable by scrolling',
    (tester) async {
      await _pumpCard(tester, 320, scale: 3);
      final card = tester.getRect(find.byType(CommonCard));
      expect(find.byType(Checkbox), findsNWidgets(2));
      for (final name in actions) {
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
      await tester.tap(find.byKey(const Key('profile-restore-42')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Client A'), findsOneWidget);
      expect(find.textContaining('Client B'), findsOneWidget);
      for (final id in ['xray-0', 'xray-1']) {
        expect(find.byKey(Key('format-restore-$id')), findsOneWidget);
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
    final first = tester.getRect(find.byKey(const Key('profile-details-42')));
    expect(qr.right, lessThanOrEqualTo(simple.left));
    expect(name.left, greaterThanOrEqualTo(qr.right));
    expect(name.top, greaterThanOrEqualTo(qr.top));
    expect(network.bottom, lessThanOrEqualTo(simple.top));
    expect(first.top, lessThan(network.top));
    expect(first.bottom, lessThanOrEqualTo(refresh.top));
    expect(simple.right, lessThan(card.right));
    expect(find.byType(Checkbox), findsNWidgets(2));
    final summary = tester.getRect(find.byKey(const Key('profile-summary-42')));
    expect(first.right, closeTo(card.right, 2));
    expect(first.left, greaterThanOrEqualTo(summary.right));
    expect(refresh.center.dx, closeTo(first.center.dx, 1));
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
      'profile-restore-42',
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
      'profile-restore-42',
    ]) {
      final rect = tester.getRect(find.byKey(Key(key)));
      expect(rect.right, lessThanOrEqualTo(card.right), reason: key);
      expect(rect.bottom, lessThanOrEqualTo(card.bottom), reason: key);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
