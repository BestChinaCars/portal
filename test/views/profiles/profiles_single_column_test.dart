import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/popup.dart';
import 'package:fl_clash/ui/qr_code.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/views/profiles/extend/extend.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_lights.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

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
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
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
    final gear = tester.getRect(
      find.byKey(Key('profile-settings-${profile.id}')),
    );
    expect(qr.left, greaterThanOrEqualTo(card.left));
    expect(qr.right, lessThan(refresh.left));
    expect(refresh.right, lessThanOrEqualTo(gear.left));
    expect(gear.right, lessThanOrEqualTo(card.right));
    expect(find.byKey(Key('profile-delete-${profile.id}')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('gear slides down details, extension, delete and edit', (
    tester,
  ) async {
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
    );
    await tester.tap(find.byKey(Key('profile-settings-${profile.id}')));
    await tester.pump(const Duration(milliseconds: 600));
    for (final action in ['details', 'extend', 'delete', 'edit']) {
      final button = find.byKey(Key('profile-$action-${profile.id}'));
      expect(button, findsOneWidget);
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    }
    expect(find.byType(Checkbox), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long press remains a secondary way to open settings', (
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
    for (final action in ['settings', 'refresh']) {
      final button = tester.widget<IconButton>(
        find.byKey(Key('profile-$action-${profile.id}')),
      );
      expect(button.onPressed, isNull, reason: action);
    }
    expect(
      tester.widget<InkWell>(find.byKey(Key('profile-qr-${profile.id}'))).onTap,
      isNull,
    );
    expect(find.byKey(Key('profile-delete-${profile.id}')), findsNothing);
    expect(find.byKey(Key('profile-edit-${profile.id}')), findsNothing);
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
    expect(find.byType(QrCodeView), findsNothing);
    await tester.tap(find.byKey(Key('profile-qr-${profile.id}')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(QrCodeView), findsOneWidget);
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
    await tester.tap(find.byKey(Key('profile-settings-${other.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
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
    final profile = _subscription(1);
    await _pumpProfiles(
      tester,
      profiles: [profile],
      size: const Size(411, 900),
      mobile: true,
    );
    await tester.tap(find.byKey(Key('profile-settings-${profile.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.ensureVisible(find.byKey(Key('profile-extend-${profile.id}')));
    await tester.pump();
    await tester.tap(find.byKey(Key('profile-extend-${profile.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(ExtendView), findsOneWidget);
    expect(tester.takeException(), isNull);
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
    await tester.tap(find.byKey(Key('profile-settings-${profile.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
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

    await tester.tap(find.byKey(Key('profile-settings-${profile.id}')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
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
    final xrayInfo = tester.getRect(
      find.byKey(const Key('format-info-xray')).first,
    );

    expect(mihomo.top, greaterThanOrEqualTo(card.top));
    expect(xray.top, greaterThanOrEqualTo(mihomo.bottom));
    expect(xrayInfo.bottom, lessThanOrEqualTo(card.bottom));
    expect(tester.takeException(), isNull);
  });
}
