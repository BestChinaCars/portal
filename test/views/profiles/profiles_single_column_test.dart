import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/popup.dart';
import 'package:fl_clash/ui/icons/glyph_icon.dart';
import 'package:fl_clash/ui/qr_code.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/views/profiles/extend/extend.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_lights.dart';
import 'package:fl_clash/views/profiles/subscription_share.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/pairing.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

class _ProfilesActionWithoutDatabase extends ProfilesAction {
  @override
  Future<List<Profile>> providerUsers(Profile profile) async => [];

  @override
  Future<void> deleteProfile(int id) =>
      ref.read(profilesProvider.notifier).del(id);
}

const _contentPadding = 16.0;

/// Both format lights on, which is the tallest card the page ever draws.
Future<SubscriptionHealth> _bothFormats(Profile profile) async => (
  mihomo: const FormatHealth(21, null),
  xray: const FormatHealth(17, null),
  wireguard: const FormatHealth(0, FormatProblem.missing),
  amnezia: false,
);

Profile _subscription(int index) => Profile.normal(
  label: 'profile $index',
  url: 'https://example.invalid/subscription/$index',
);

Future<ProviderContainer> _pumpProfiles(
  WidgetTester tester, {
  required List<Profile> profiles,
  required Size size,
  bool mobile = false,
  bool updating = false,
  FakeTransport? transport,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
      if (transport != null)
        pairingTransportProvider.overrideWithValue(transport),
      profilesProvider.overrideWith(() => TestProfiles(profiles)),
      profilesActionProvider.overrideWith(_ProfilesActionWithoutDatabase.new),
      if (mobile) isMobileViewProvider.overrideWith((_) => true),
      if (updating)
        for (final profile in profiles)
          isUpdatingProvider(profile.updatingKey).overrideWithValue(true),
      currentProfileIdProvider.overrideWithBuild((_, _) => profiles.first.id),
    ],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  container.read(viewSizeProvider.notifier).value = size;

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: globalState.navigatorKey,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          AppUiLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.delegate.supportedLocales,
        builder: (context, child) => wrapAppScopes(context, child!),
        home: const ProfilesView(readHealth: _bothFormats),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return container;
}

List<Rect> _cardRects(WidgetTester tester, List<Profile> profiles) => [
  for (final profile in profiles)
    tester.getRect(
      find.ancestor(
        of: find.text(profile.label),
        matching: find.byType(ProfileItem),
      ),
    ),
];

void main() {
  for (final count in [6, 30]) {
    testWidgets('receive header folds and returns with $count tickets', (
      tester,
    ) async {
      final profiles = List.generate(count, _subscription);
      final transport = FakeTransport();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpProfiles(
        tester,
        profiles: profiles,
        size: const Size(411, 800),
        transport: transport,
      );
      await tester.pumpAndSettle();
      final first = transport.session!;
      expect(find.textContaining('05:00'), findsOneWidget);
      final header = find.byKey(const ValueKey('scan-subscription-qr'));
      expect(header.hitTestable(), findsOneWidget);
      final list = find.byKey(profilesStoreKey);
      await tester.dragFrom(const Offset(100, 690), const Offset(0, -505));
      await tester.pumpAndSettle();
      expect(header.hitTestable(), findsNothing);
      expect(first.closed, isTrue);
      await tester.pump(const Duration(minutes: 5));
      expect(transport.session, same(first));
      expect(tester.getRect(list).top, lessThan(150));
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)),
      );
      scroll.position.jumpTo(0);
      await tester.pumpAndSettle();
      expect(header.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(header).bottom,
        lessThan(tester.getRect(find.text(profiles.first.label)).top),
      );
      expect(transport.session, isNot(same(first)));
      expect(find.textContaining('05:00'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  const names = ['details', 'delete', 'restore', 'refresh'];

  for (final size in const [
    Size(320, 900),
    Size(411, 900),
    Size(900, 900),
    Size(1400, 900),
  ]) {
    testWidgets(
      'subscriptions fill one full-width column at ${size.width.toInt()} dp',
      (tester) async {
        final profiles = [
          for (var index = 0; index < 6; index++) _subscription(index),
        ];
        await _pumpProfiles(tester, profiles: profiles, size: size);

        // Content-sized cards are lazy: inspect every row in the frame where
        // it is built, comparing neighbors only in the same scroll position.
        final list = find.byKey(profilesStoreKey);
        final scrollableFinder = find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        );
        var checkedNeighbors = 0;
        for (var index = 0; index < profiles.length; index++) {
          final profile = profiles[index];
          await tester.scrollUntilVisible(
            find.text(profile.label),
            300,
            scrollable: scrollableFinder,
          );
          final rect = _cardRects(tester, [profile]).single;
          expect(rect.left, closeTo(_contentPadding, 0.5), reason: '$size');
          expect(
            rect.right,
            closeTo(size.width - _contentPadding, 0.5),
            reason: '$size',
          );
          if (index + 1 < profiles.length &&
              find.text(profiles[index + 1].label).evaluate().isNotEmpty) {
            final next = _cardRects(tester, [profiles[index + 1]]).single;
            expect(
              next.top,
              greaterThan(rect.bottom),
              reason: 'card ${index + 1} must sit below card $index at $size',
            );
            checkedNeighbors++;
          }
        }
        expect(checkedNeighbors, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a short list rests against the bottom inset', (tester) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
    );
    final list = tester.getRect(find.byKey(profilesStoreKey));
    final card = _cardRects(tester, [profile]).single;
    expect(list.bottom, 900);
    expect(card.bottom, closeTo(list.bottom - 16, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('four short tickets share the bottom edge on a tall screen', (
    tester,
  ) async {
    final profiles = [
      for (var index = 0; index < 4; index++) _subscription(index),
    ];
    await _pumpProfiles(
      tester,
      profiles: profiles,
      size: const Size(1400, 1600),
    );
    final list = tester.getRect(find.byKey(profilesStoreKey));
    final last = _cardRects(tester, [profiles.last]).single;
    expect(list.bottom, 1600);
    expect(last.bottom, closeTo(list.bottom - 16, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the column scrolls down to the last subscription', (
    tester,
  ) async {
    final profiles = [
      for (var index = 0; index < 30; index++) _subscription(index),
    ];
    await _pumpProfiles(tester, profiles: profiles, size: const Size(411, 600));

    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.byKey(profilesStoreKey),
        matching: find.byType(Scrollable),
      ),
    );
    expect(scrollable.position.axis, Axis.vertical);
    expect(scrollable.position.pixels, 0);
    expect(
      scrollable.position.maxScrollExtent,
      greaterThan(0),
      reason: 'thirty subscriptions do not fit one phone screen',
    );
    expect(find.text(profiles.last.label), findsNothing);

    await tester.scrollUntilVisible(
      find.text(profiles.last.label),
      420,
      scrollable: find.descendant(
        of: find.byKey(profilesStoreKey),
        matching: find.byType(Scrollable),
      ),
      maxScrolls: 40,
    );

    expect(scrollable.position.pixels, greaterThan(0));
    expect(find.text(profiles.last.label), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ticket keeps the QR zone and top-right actions inside', (
    tester,
  ) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
    );
    final card = _cardRects(tester, [profile]).single;
    final qr = tester.getRect(find.byKey(Key('profile-qr-${profile.id}')));
    final refresh = tester.getRect(
      find.byKey(Key('profile-refresh-${profile.id}')),
    );
    final details = tester.getRect(
      find.byKey(Key('profile-details-${profile.id}')),
    );
    expect(qr.left, greaterThanOrEqualTo(card.left));
    expect(qr.right, lessThan(refresh.left));
    expect(refresh.top, greaterThanOrEqualTo(details.bottom));
    expect(details.right, lessThanOrEqualTo(card.right));
    expect(find.byKey(Key('profile-delete-${profile.id}')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compact labels leave a bottom-pinned ticket and selectors in place',
    (tester) async {
      final profile = _subscription(1);
      await _pumpProfiles(
        tester,
        profiles: [profile],
        size: const Size(320, 900),
        mobile: true,
      );
      final card = _cardRects(tester, [profile]).single;
      final formats = tester.getRect(find.byType(SubscriptionFormatsLights));
      final summary = tester.getRect(
        find.byKey(Key('profile-summary-${profile.id}')),
      );
      await tester.longPress(find.text(profile.label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 45));
      expect(_cardRects(tester, [profile]).single, card);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(SubscriptionFormatsLights)), formats);
      for (final name in names) {
        final button = find.byKey(Key('profile-$name-${profile.id}'));
        expect(button.hitTestable(), findsOneWidget);
        final bounds = tester.getRect(button);
        expect(bounds.left, greaterThanOrEqualTo(summary.right));
        expect(bounds.height, greaterThanOrEqualTo(48));
        expect(bounds.right, closeTo(card.right, 2));
        expect(bounds.bottom, lessThanOrEqualTo(card.bottom));
        expect(
          find.text(tester.widget<IconButton>(button).tooltip!),
          findsOneWidget,
        );
      }
      expect(find.byType(Checkbox), findsNWidgets(2));
      await tester.tapAt(card.centerLeft + const Offset(12, 0));
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsNothing);
      expect(
        find.text(
          AppLocalizations.of(tester.element(find.byType(ProfileItem))).edit,
        ),
        findsNothing,
      );
      expect(_cardRects(tester, [profile]).single, card);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ticket action glyphs are centered in the colored rail', (
    tester,
  ) async {
    for (final width in [320.0, 411.0, 1200.0]) {
      final profile = _subscription(1);
      await _pumpProfiles(tester, profiles: [profile], size: Size(width, 900));
      final actions = [
        for (final name in names)
          find.byKey(Key('profile-$name-${profile.id}')),
      ];
      final rail = tester.getRect(
        find.byKey(Key('profile-rail-${profile.id}')),
      );
      final glyphs = [
        for (final button in actions)
          tester.getRect(
            find.descendant(of: button, matching: find.byType(GlyphIcon)).first,
          ),
      ];
      for (final glyph in glyphs) {
        expect(
          glyph.center.dx,
          closeTo(rail.center.dx, 1),
          reason: 'width $width',
        );
      }
      for (var index = 1; index < glyphs.length; index++) {
        expect(
          glyphs[index].center.dy - glyphs[index - 1].center.dy,
          closeTo(glyphs[1].center.dy - glyphs[0].center.dy, 1),
        );
      }
      expect(glyphs.first.top - rail.top, closeTo(14.5, 1));
      expect(glyphs.last.bottom, lessThanOrEqualTo(rail.bottom));
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'restoring another ticket releases the first without hiding either rail',
    (tester) async {
      final profiles = [_subscription(1), _subscription(2)];
      await _pumpProfiles(
        tester,
        profiles: profiles,
        // The receive panel is above the list; keep enough height to
        // compare both complete ticket rails in the same viewport.
        size: const Size(411, 1400),
      );
      final cards = _cardRects(tester, profiles);
      for (final profile in profiles) {
        await tester.ensureVisible(find.byKey(Key('profile-restore-${profile.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('profile-restore-${profile.id}')));
        await tester.pumpAndSettle();
        expect(find.byKey(Key('profile-qr-${profile.id}')), findsNothing);
        expect(find.byKey(const Key('format-restore-mihomo')), findsOneWidget);
        for (final item in profiles) {
          final button = find.byKey(Key('profile-restore-${item.id}'));
          expect(tester.widget<IconButton>(button).isSelected, item == profile);
          expect(
            find.byKey(Key('profile-details-${item.id}')).hitTestable(),
            findsOneWidget,
          );
        }
      }
      await tester.tapAt(const Offset(20, 140));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('format-restore-mihomo')), findsNothing);
      expect(_cardRects(tester, profiles), cards);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('small-screen stub stays scannable and leaves room for actions', (
    tester,
  ) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(320, 600),
    );
    final before = _cardRects(tester, [profile]).single;
    await tester.ensureVisible(find.byKey(Key('profile-qr-${profile.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('profile-qr-${profile.id}')));
    await tester.pumpAndSettle();
    final qr = tester.getRect(find.byType(QrCodeView));
    expect(qr.width, greaterThanOrEqualTo(128));
    expect(qr.width, lessThanOrEqualTo(before.height));
    await tester.ensureVisible(find.byKey(Key('profile-restore-${profile.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('profile-restore-${profile.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(QrCodeView), findsNothing);
    final restore = tester.getRect(
      find.byKey(const Key('format-restore-xray')),
    );
    for (final action in names) {
      final button = find.byKey(Key('profile-$action-${profile.id}'));
      expect(tester.getRect(button).left, greaterThanOrEqualTo(restore.right));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
    }
    expect(find.byType(Checkbox), findsNothing);
    await tester.ensureVisible(find.byKey(Key('profile-restore-${profile.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('profile-restore-${profile.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(QrCodeView), findsNothing);
    expect(_cardRects(tester, [profile]).single.size, before.size);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all actions become disabled during an update', (tester) async {
    final profile = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
    );
    container.read(updatingKeysProvider.notifier).start(profile.updatingKey);
    await tester.pump();
    for (final action in names) {
      final button = find.byKey(Key('profile-$action-${profile.id}'));
      expect(
        tester.widget<IconButton>(button).onPressed,
        isNull,
        reason: action,
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('wide long press retains the secondary context menu', (
    tester,
  ) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
    );
    await tester.longPress(find.text(profile.label));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(CommonPopupMenu), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('update disables actions that formerly lived in the menu', (
    tester,
  ) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
      updating: true,
    );
    for (final action in names) {
      final button = tester.widget<IconButton>(
        find.byKey(Key('profile-$action-${profile.id}')),
      );
      expect(button.onPressed, isNull, reason: action);
    }
    expect(
      tester.widget<InkWell>(find.byKey(Key('profile-qr-${profile.id}'))).onTap,
      isNull,
    );
    final refresh = find.byKey(Key('profile-refresh-${profile.id}'));
    expect(
      find.descendant(
        of: refresh,
        matching: find.byKey(const ValueKey('updating')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: refresh, matching: find.byType(GlyphIcon)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('QR credential appears in the ticket only after eye tap', (
    tester,
  ) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
    );
    final before = _cardRects(tester, [profile]).single;
    final stub = find.byKey(Key('profile-qr-${profile.id}'));
    expect(find.byType(QrCodeView), findsNothing);
    await tester.tap(stub);
    await tester.pump(const Duration(milliseconds: 300));
    final code = tester.getRect(find.byType(QrCodeView));
    expect(code.width, greaterThanOrEqualTo(before.height * .45));
    expect(code.width, greaterThanOrEqualTo(144));
    expect(_cardRects(tester, [profile]).single, before);
    await tester.tap(stub);
    await tester.pump();
    expect(find.byType(QrCodeView), findsNothing);
    expect(_cardRects(tester, [profile]).single, before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('details belong to the chosen ticket, not the current profile', (
    tester,
  ) async {
    final current = _subscription(1);
    final other = _subscription(2);
    await _pumpProfiles(
      tester,
      profiles: [current, other],
      size: const Size(411, 900),
    );
    await tester.ensureVisible(find.byKey(Key('profile-details-${other.id}')));
    await tester.pump();
    await tester.tap(find.byKey(Key('profile-details-${other.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(other.realLabel),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('extension action opens the existing extension view', (
    tester,
  ) async {
    final profile = _subscription(2);
    await _pumpProfiles(
      tester,
      profiles: [_subscription(1), profile],
      size: const Size(411, 900),
      mobile: true,
    );
    await tester.ensureVisible(
      find.byKey(Key('profile-details-${profile.id}')),
    );
    await tester.pump();
    expect(find.byKey(Key('profile-extend-${profile.id}')), findsNothing);
    await tester.tap(find.byKey(Key('profile-details-${profile.id}')));
    await tester.pumpAndSettle();
    final extend = find.byKey(Key('profile-extend-${profile.id}'));
    expect(
      find.descendant(of: find.byType(AlertDialog), matching: extend),
      findsOneWidget,
    );
    await tester.tap(extend);
    await tester.pumpAndSettle();
    expect(find.byType(ExtendView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selected ticket also offers Extend in its details sheet', (
    tester,
  ) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
      mobile: true,
    );
    await tester.tap(find.byKey(Key('profile-details-${profile.id}')));
    await tester.pumpAndSettle();
    final extend = find.byKey(Key('profile-extend-${profile.id}'));
    expect(extend, findsOneWidget);
    await tester.tap(extend);
    await tester.pumpAndSettle();
    expect(find.byType(ExtendView), findsOneWidget);
  });

  testWidgets('delete button asks for confirmation before removal', (
    tester,
  ) async {
    final profile = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
    );
    await tester.ensureVisible(find.byKey(Key('profile-delete-${profile.id}')));
    await tester.pump();
    await tester.tap(find.byKey(Key('profile-delete-${profile.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(container.read(profilesProvider), contains(profile));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.text(
        AppLocalizations.of(tester.element(find.byType(ProfileItem))).delete,
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('edit button opens the profile editor', (tester) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
      mobile: true,
    );

    await tester.ensureVisible(find.byKey(Key('profile-edit-${profile.id}')));
    await tester.pump();
    await tester.tap(find.byKey(Key('profile-edit-${profile.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(EditProfileView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a full-width card still fits both format indicators', (
    tester,
  ) async {
    final profiles = [
      for (var index = 0; index < 3; index++) _subscription(index),
    ];
    await _pumpProfiles(tester, profiles: profiles, size: const Size(411, 900));

    final card = _cardRects(tester, profiles).first;
    final mihomo = tester.getRect(
      find.byKey(const Key('format-option-mihomo')).first,
    );
    final xray = tester.getRect(
      find.byKey(const Key('format-option-xray')).first,
    );
    final qr = tester.getRect(
      find.byKey(Key('profile-qr-${profiles.first.id}')),
    );

    expect(mihomo.top, greaterThanOrEqualTo(card.top));
    expect(xray.top, greaterThanOrEqualTo(mihomo.bottom));
    expect(xray.left, greaterThanOrEqualTo(qr.right));
    expect(mihomo.bottom, lessThanOrEqualTo(card.bottom));
    expect(tester.takeException(), isNull);
  });
}
