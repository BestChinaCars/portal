import 'package:fl_clash/common/qr_image.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_lights.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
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
  ThemeData? theme,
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
        theme: theme,
        child: Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(scale),
                disableAnimations: disableAnimations,
              ),
              child: SingleChildScrollView(
                child: RepaintBoundary(
                  key: const Key('ticket-image'),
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
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  final root = scratchTempDir('ticket_');
  setUpAll(() => useAppPaths(root));
  tearDownAll(() => trashDir(root));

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

  testWidgets('ticket eye animates QR size both ways and stays below it', (
    tester,
  ) async {
    await _pumpCard(tester, 411);
    final code = find.byKey(const Key('profile-qr-42'));
    final eye = find.byKey(const Key('profile-qr-toggle'));
    final closed = tester.getSize(code).width;
    expect(
      find.descendant(of: eye, matching: find.byGlyph(AppGlyphs.eye)),
      findsOneWidget,
    );
    await tester.tap(eye);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final opening = tester.getSize(code).width;
    await tester.pumpAndSettle();
    final open = tester.getSize(code).width;
    expect(opening, inExclusiveRange(closed, open));
    expect(find.byGlyph(AppGlyphs.eyeOff), findsOneWidget);
    expect(
      tester.getRect(eye).top,
      greaterThanOrEqualTo(tester.getRect(find.byType(QrCodeView)).bottom),
    );
    await tester.tap(eye);
    await tester.pump();
    expect(find.byType(QrCodeView), findsNothing);
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getSize(code).width, inExclusiveRange(closed, open));
    await tester.pumpAndSettle();
    expect(tester.getSize(code).width, closed);
  });

  testWidgets('only a revealed ticket decodes, in place, until covered', (
    tester,
  ) async {
    await _pumpCard(tester, 379, theme: ThemeData.dark());
    final code = find.byKey(const Key('profile-qr-42'));
    final tap = tester.getCenter(code);
    Future<List<String>?> decode() => tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('ticket-image')),
      );
      final image = await boundary.toImage(pixelRatio: 2);
      try {
        final bytes = await image.toByteData();
        return qrCodesInRgba((
          rgba: bytes!.buffer.asUint8List(),
          width: image.width,
          height: image.height,
        ));
      } finally {
        image.dispose();
      }
    });
    expect(await decode(), isEmpty);
    await tester.tapAt(tap);
    await tester.pumpAndSettle();
    expect(tester.getRect(code).contains(tap), isTrue);
    expect(await decode(), [_profile().url]);
    await tester.tapAt(tap);
    await tester.pumpAndSettle();
    expect(await decode(), isEmpty);
    await tester.tap(code);
    await tester.pump();
    await tester.tap(find.byKey(const Key('profile-passport-42')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close').last);
    await tester.pumpAndSettle();
    expect(find.byType(QrCodeView), findsNothing);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets('QR collapses on hide, not desktop blur ($platform)', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        final container = await _pumpCard(tester, 411);
        final window = container.read(portalWindowVisualProvider.notifier);
        final qr = find.byKey(const Key('profile-qr-42'));
        await tester.tap(qr);
        await tester.pump();
        expect(find.byType(QrCodeView), findsOneWidget);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        if (platform == TargetPlatform.macOS) {
          window.setFocused(false);
          await tester.pump();
          expect(find.byType(QrCodeView), findsOneWidget);
          window.setVisible(false);
          await tester.pump();
          window.setVisible(true);
        }
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(find.byType(QrCodeView), findsNothing);
        await tester.tap(qr);
        await tester.pump();
        expect(find.byType(QrCodeView), findsOneWidget);
        container
            .read(updatingKeysProvider.notifier)
            .start(_profile().updatingKey);
        await tester.pump();
        expect(find.byType(QrCodeView), findsNothing);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('ticket palette and reduced motion in $brightness', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        411,
        disableAnimations: true,
        theme: ThemeData(brightness: brightness),
      );
      final option = find.byKey(const Key('format-select-mihomo'));
      final before = tester.getRect(
        find.byKey(const Key('format-select-xray')),
      );
      await tester.tap(option);
      await tester.pump();
      expect(
        tester.getRect(find.byKey(const Key('format-select-xray'))),
        before,
      );
      final check = tester.widget<Checkbox>(
        find.descendant(of: option, matching: find.byType(Checkbox)),
      );
      expect(check.value, isTrue);
      final colors = Theme.of(tester.element(option)).colorScheme;
      expect(check.activeColor, const Color(0xff00cfa8));
      final title = tester.widget<Text>(find.text('Example subscription'));
      expect(title.style!.color, colors.onSurface);
      final qr = find.byKey(const Key('profile-qr-42'));
      final hidden = tester.getSize(qr);
      final icon = tester.widget<GlyphIcon>(
        find.descendant(of: qr, matching: find.byGlyph(AppGlyphs.qrCode)),
      );
      expect(icon.color, colors.primary);
      await tester.tap(qr);
      await tester.pump();
      expect(
        tester.getSize(find.byType(QrCodeView)).width,
        greaterThanOrEqualTo(144),
      );
      await tester.tap(qr);
      await tester.pump();
      expect(tester.getSize(qr), hidden);
      await tester.tap(qr);
      await tester.pump();
      expect(find.byType(QrCodeView), findsOneWidget);
      expect(find.bySemanticsLabel(_profile().url), findsNothing);
      await tester.tap(find.byKey(const Key('profile-restore-42')));
      await tester.pump();
      expect(find.byType(QrCodeView), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('an oversized QR shows only the warning, never the URL', (
    tester,
  ) async {
    final profile = _profile().copyWith(
      url: 'https://example.invalid/${'x' * 4000}',
    );
    await _pumpCard(tester, 320, profile: profile);
    final qr = find.byKey(const Key('profile-qr-42'));
    await tester.tap(qr);
    await tester.pump();
    expect(find.byType(QrCodeView), findsNothing);
    expect(find.textContaining('https://'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('https://')), findsNothing);
    expect(find.text('Close'), findsOneWidget);
    await tester.tap(qr);
    await tester.pump();
    expect(find.text('Close'), findsNothing);
  });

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

  testWidgets(
    'a saved name and email use the top line, not a generic service title',
    (tester) async {
      await _pumpCard(
        tester,
        435,
        profile: _profile().copyWith(
          label: 'Annual',
          providerHeaders: {
            'profile-title': 'portal-connect Status Active 12.35 GiB | 0',
            'flclashx-servicename': 'Portal-Connect',
            'profile-email': 'member@example.io',
          },
        ),
      );
      final name = tester.getRect(find.text('Annual'));
      final email = tester.getRect(find.text('member@example.io'));
      expect(email.center.dy, closeTo(name.center.dy, 1));
      expect(email.left, greaterThan(name.right));
      expect(
        email.bottom,
        lessThan(tester.getRect(find.byKey(const Key('profile-qr-42'))).top),
      );
      expect(
        find.textContaining(RegExp('portal-connect', caseSensitive: false)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy subscriber labels survive a packed title without mining URLs or announcements',
    (tester) async {
      for (final (label, title) in [
        ('member@example.io', 'portal-connect Status Active 42 GiB | 0'),
        (
          'portal-connect Status Active 1 GiB | 0',
          'portal-connect | member@example.io',
        ),
      ]) {
        await _pumpCard(
          tester,
          360,
          profile: _profile().copyWith(
            label: label,
            url: 'https://example.invalid/private@example.io',
            providerHeaders: {
              'profile-title': title,
              'announce': 'support@example.io',
            },
          ),
        );
        final heading = find.byKey(const Key('profile-passport-42'));
        expect(
          find.descendant(of: heading, matching: find.text('portal-connect')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: heading,
            matching: find.text('member@example.io'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('private@example.io'), findsNothing);
        expect(find.textContaining('support@example.io'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets('ticket and passport show each identity and fact only once', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      411,
      profile: _profile().copyWith(
        label: 'portal-connect Status Active 1 GiB | 0',
        providerHeaders: {
          'profile-title': 'portal-connect Status Active 2 GiB | 0',
          'subscription-name': 'portal-connect',
          'flclashx-servicename': 'Portal-Connect',
          'subscription-username': 'MEMBER@example.io',
          'profile-email': 'member@example.io',
          'subscription-devices': '2',
          'subscription-device-limit': '5',
          'profile-web-page-url': 'https://account.invalid/view',
          'support-url': 'https://account.invalid/view',
          'announce': 'News https://account.invalid/view',
        },
      ),
    );
    final name = find.textContaining(
      RegExp('portal-connect', caseSensitive: false),
    );
    expect(name, findsOneWidget);
    await tester.tap(find.byKey(const Key('profile-passport-42')));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    for (final match in [
      name,
      find.textContaining(RegExp('member@example.io', caseSensitive: false)),
      find.textContaining('2 / 5'),
      find.textContaining('Traffic:'),
      find.textContaining('Expires:'),
      find.textContaining('Active'),
    ]) {
      expect(
        find.descendant(of: dialog, matching: match),
        findsOneWidget,
        reason: '$match',
      );
    }
    expect(
      find.descendant(of: dialog, matching: find.byType(TextButton)),
      findsNWidgets(2),
    );
    expect(find.textContaining('account.invalid'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ticket pairs the plan and email with a bullet when they fit', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      850,
      profile: _profile().copyWith(
        providerHeaders: {
          'subscription-name': 'Annual',
          'profile-email': 'member@example.invalid',
        },
      ),
    );
    final name = tester.getRect(find.text('Annual'));
    final dot = tester.getRect(find.text('•'));
    final email = tester.getRect(find.text('member@example.invalid'));
    expect(dot.left, greaterThan(name.right));
    expect(email.left, greaterThan(dot.right));
    expect(email.center.dy, closeTo(name.center.dy, 1));
  });

  Future<void> restore(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('profile-restore-42')));
    await tester.pumpAndSettle();
    expect(find.byType(CommonPopupMenu), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  }

  for (final width in [320.0, 411.0, 1200.0]) {
    testWidgets('ticket geometry, inline QR and five actions at $width', (
      tester,
    ) async {
      await _pumpCard(tester, width);
      final card = tester.getRect(find.byType(CommonCard));
      final qr = tester.getRect(find.byKey(const Key('profile-qr-42')));
      final title = tester.getRect(find.text('Example subscription'));
      expect(title.left, greaterThanOrEqualTo(qr.right));
      expect(find.byType(LastUpdateTimeText), findsOneWidget);
      expect(find.byKey(const Key('profile-menu-42')), findsNothing);
      expect(find.text('•'), findsNothing);
      final rail = find.byKey(const Key('profile-rail-42'));
      expect(
        find.descendant(of: rail, matching: find.byType(IconButton)),
        findsNWidgets(5),
      );
      final column = tester.getRect(rail);
      expect(column.right, closeTo(card.right, 1));
      for (final name in ['edit', 'details', 'delete', 'restore', 'refresh']) {
        final button = find.byKey(Key('profile-$name-42'));
        expect(button.hitTestable(), findsOneWidget);
        final rect = tester.getRect(button);
        expect(rect.center.dx, closeTo(column.center.dx, 1));
        expect(rect.shortestSide, greaterThanOrEqualTo(48));
      }
      expect(find.byKey(const Key('profile-account-42')), findsNothing);
      expect(find.byType(QrCodeView), findsNothing);
      if (width >= 411) expect(card.height, lessThanOrEqualTo(265));
      await tester.tap(find.byKey(const Key('profile-qr-42')));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(QrCodeView)).width,
        greaterThanOrEqualTo(144),
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.descendant(
          of: find.byType(CommonCard),
          matching: find.byType(QrCodeView),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byType(QrCodeView));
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

  testWidgets(
    'ticket uses the globe for Simple and the Portal letter for Network',
    (tester) async {
      await _pumpCard(tester, 411);
      expect(
        find.descendant(
          of: find.byKey(const Key('format-option-xray')),
          matching: find.byGlyph(AppGlyphs.globe),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('format-option-mihomo')),
          matching: find.byGlyph(AppGlyphs.portalLetter),
        ),
        findsOneWidget,
      );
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
      await tester.runAsync(() async {
        await _profile().file;
      });
      await _pumpCard(tester, 411);
      final hint = find.text(
        'Connect once with the selected configuration so the system can create a backup.',
      );
      final positions = [
        for (var index = 0; index < 2; index++)
          tester.getRect(find.byType(Checkbox).at(index)),
      ];
      final stub = tester.getRect(find.byKey(const Key('profile-stub-42')));
      await restore(tester);
      expect(find.text('Simple mode'), findsNothing);
      expect(find.text('Portal network'), findsNothing);
      expect(find.byKey(const Key('profile-summary-42')), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('profile-stub-42'))).width,
        stub.width,
      );
      for (final (index, mode) in ['mihomo', 'xray'].indexed) {
        final arrow = tester.getRect(find.byKey(Key('format-restore-$mode')));
        expect(arrow.center.dx, closeTo(positions[index].center.dx, 1));
        expect(
          arrow.top -
              tester.getRect(find.byType(SubscriptionFormatsLights)).top,
          closeTo(positions[index].top - positions.first.top + 2, 1),
        );
      }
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
      expect(find.byType(LastUpdateTimeText), findsOneWidget);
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
      'profile-rail-42',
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
      'profile-rail-42',
    ]) {
      final rect = tester.getRect(find.byKey(Key(key)));
      expect(rect.right, lessThanOrEqualTo(card.right), reason: key);
      expect(rect.bottom, lessThanOrEqualTo(card.bottom), reason: key);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
