import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/subscription_pairing.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/add.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_share.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/pairing.dart';
import '../../helpers/app_paths.dart';
import '../../helpers/scratch_temp.dart';
import '../../helpers/test_profiles.dart';

class RecordingImports extends ProfilesAction {
  RecordingImports({this.pending});
  final Future<void>? pending;
  final links = <String>[];
  final interactiveCalls = <bool>[];
  @override
  Future<bool> addProfilesFromLinks(
    List<String> links, {
    bool navigateToProfiles = true,
  }) async {
    expect(navigateToProfiles, isFalse);
    if (links.length == 1) {
      return super.addProfilesFromLinks(links, navigateToProfiles: false);
    }
    this.links.addAll(links);
    return true;
  }

  @override
  Future<Profile?> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
    bool sendDeviceHeaders = true,
    bool navigateToProfiles = true,
    bool interactive = true,
  }) async {
    links.add(link);
    interactiveCalls.add(interactive);
    expect(navigateToProfiles, isFalse);
    if (pending case final wait?) await wait;
    return Profile.normal(url: link);
  }
}

class NoopSetup extends SetupAction {
  @override
  void autoApplyProfile() {}
}

void main() {
  testWidgets('pairing countdown rotates the one-time session each cycle', (
    tester,
  ) async {
    final transport = FakeTransport();
    final container = ProviderContainer(
      overrides: [pairingTransportProvider.overrideWithValue(transport)],
    );
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: Scaffold(body: ReceiveSubscriptionPanel())),
      ),
    );
    await tester.pump();
    await tester.pump();
    final first = transport.session!;
    final stale = transport.import!;
    expect(find.textContaining('05:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('04:59'), findsOneWidget);
    await tester.pump(const Duration(seconds: 299));
    await tester.pump();
    expect(first.closed, isTrue);
    expect(await stale('https://example.invalid/old'), isFalse);
    final second = transport.session!;
    expect(second, isNot(same(first)));
    expect(find.textContaining('05:00'), findsOneWidget);
    expect(find.text(currentAppLocalizations.pairingRenew), findsNothing);
    await tester.pump(const Duration(minutes: 5));
    await tester.pump();
    expect(second.closed, isTrue);
    expect(transport.session, isNot(same(second)));
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  setUp(
    () => TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
  );
  late Directory root;
  setUpAll(() async {
    root = scratchTempDir('subscription_share');
    await useAppPaths(root);
  });
  tearDownAll(() => trashDir(root));
  testWidgets('a scanned Happ bundle imports all nodes locally in one batch', (
    tester,
  ) async {
    const nodes = ['ss://example@one.example:123', 'vmess://ZXhhbXBsZQ=='];
    final code = 'happ://add/${base64.encode(utf8.encode(nodes.join('\n')))}';
    final transport = FakeTransport();
    final action = RecordingImports();
    final container = ProviderContainer(
      overrides: [
        pairingTransportProvider.overrideWithValue(transport),
        subscriptionScannerProvider.overrideWithValue(
          (_) async => SubscriptionQr.first([code]),
        ),
        profilesActionProvider.overrideWith(() => action),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: Scaffold(body: ReceiveSubscriptionPanel())),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('scan-subscription-qr')));
    await tester.pumpAndSettle();
    expect(action.links, nodes);
    expect(action.interactiveCalls, isEmpty);
    expect(transport.sent, isEmpty);
  });

  for (final pairing in [false, true]) {
    testWidgets(
      'wide scan button routes ${pairing ? 'pairing to remote' : 'subscription locally'}',
      (tester) async {
        final transport = FakeTransport();
        final action = RecordingImports();
        final invitation = FakeSession().invitation;
        final profile = Profile.normal(
          label: 'My subscription',
          url: 'https://example.com/sub',
        );
        final container = ProviderContainer(
          overrides: [
            pairingTransportProvider.overrideWithValue(transport),
            subscriptionScannerProvider.overrideWithValue(
              (_) async => pairing ? invitation.payload : profile.url,
            ),
            profilesActionProvider.overrideWith(() => action),
            profilesProvider.overrideWith(() => TestProfiles([profile])),
          ],
        );
        globalState.container = container;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(
              child: Scaffold(body: ReceiveSubscriptionPanel()),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('scan-subscription-qr')));
        await tester.pumpAndSettle();
        if (pairing) {
          expect(transport.sent, isEmpty);
          expect(find.byType(CheckboxListTile), findsNothing);
          await tester.tap(find.text(currentAppLocalizations.send));
          await tester.pumpAndSettle();
          expect(transport.sent, [
            [profile.url],
          ]);
          expect(action.links, isEmpty);
          expect(
            find.text(currentAppLocalizations.pairingSent),
            findsOneWidget,
          );
        } else {
          expect(action.links, [profile.url]);
          expect(transport.sent, isEmpty);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      },
    );
  }

  testWidgets(
    'sender checks several subscriptions and cannot send an empty set',
    (tester) async {
      final transport = FakeTransport();
      final profiles = [
        Profile.normal(label: 'First', url: 'https://example.com/first'),
        Profile.normal(label: 'Second', url: 'https://example.com/second'),
      ];
      final container = ProviderContainer(
        overrides: [
          pairingTransportProvider.overrideWithValue(transport),
          currentProfileIdProvider.overrideWithBuild((_, _) => profiles[1].id),
          subscriptionScannerProvider.overrideWithValue(
            (_) async => FakeSession().invitation.payload,
          ),
          profilesProvider.overrideWith(() => TestProfiles(profiles)),
        ],
      );
      globalState.container = container;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(
            child: Scaffold(body: ReceiveSubscriptionPanel()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-subscription-qr')));
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      final checkboxes = tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .toList();
      expect(checkboxes.map((item) => item.value), [false, true]);
      await tester.tap(find.text('Second'));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, currentAppLocalizations.send),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('First'));
      await tester.pump();
      await tester.tap(find.text('Second'));
      await tester.pump();
      await tester.tap(find.text(currentAppLocalizations.send));
      await tester.pumpAndSettle();
      expect(transport.sent, [
        [profiles[0].url, profiles[1].url],
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets('typed link sends alone instead of checked subscriptions', (
    tester,
  ) async {
    final transport = FakeTransport();
    final container = ProviderContainer(
      overrides: [
        pairingTransportProvider.overrideWithValue(transport),
        subscriptionScannerProvider.overrideWithValue(
          (_) async => FakeSession().invitation.payload,
        ),
        profilesProvider.overrideWith(
          () => TestProfiles([
            Profile.normal(label: 'Saved', url: 'https://example.com/saved'),
          ]),
        ),
      ],
    );
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: Scaffold(body: ReceiveSubscriptionPanel())),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('scan-subscription-qr')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'https://example.com/manual',
    );
    await tester.tap(find.text(currentAppLocalizations.send));
    await tester.pumpAndSettle();
    expect(transport.sent, [
      ['https://example.com/manual'],
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('TV receive QR is large and has no camera scan action', (
    tester,
  ) async {
    system.setTVForTesting(true);
    addTearDown(() => system.setTVForTesting(false));
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final transport = FakeTransport();
    final container = ProviderContainer(
      overrides: [
        pairingTransportProvider.overrideWithValue(transport),
        profilesProvider.overrideWith(TestProfiles.new),
      ],
    );
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ProfilesView()),
      ),
    );
    await tester.pump();
    await tester.pump();
    final qr = find.byKey(const ValueKey('receive-subscription-qr'));
    final scan = find.byKey(const ValueKey('scan-subscription-qr'));
    expect(tester.getSize(qr).width, 280);
    expect(scan, findsNothing);
    expect(find.text(appName), findsNothing);
    expect(qr.hitTestable(), findsOneWidget);
    // Even a direct scanner request must not open the camera on TV.
    expect(
      await container.read(subscriptionScannerProvider)(tester.element(qr)),
      isNull,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('hidden pages close sessions and resume with a fresh QR', (
    tester,
  ) async {
    final transport = FakeTransport();
    final container = ProviderContainer(
      overrides: [pairingTransportProvider.overrideWithValue(transport)],
    );
    globalState.container = container;
    final active = ValueNotifier(true);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: active,
              builder: (_, value, child) =>
                  PageActivityScope(isActive: value, child: child!),
              child: const ReceiveSubscriptionPanel(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(
      find.text(currentAppLocalizations.pairingReceiveHint),
      findsOneWidget,
    );
    expect(
      find.text(currentAppLocalizations.pairingReceiveNote),
      findsOneWidget,
    );
    expect(find.text(currentAppLocalizations.pairingReceive), findsNothing);
    final first = transport.session!;
    active.value = false;
    await tester.pump();
    expect(first.closed, isTrue);
    expect(await transport.import!('https://example.com/sub'), isFalse);
    active.value = true;
    await tester.pump();
    await tester.pump();
    expect(identical(transport.session, first), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    active.dispose();
    container.dispose();
  });

  for (final page in [
    'form',
    'empty',
    'list',
    'edit',
    'picker',
    'sort',
    'add',
  ]) {
    testWidgets('$page shows receive QR only on the main subscriptions list', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final transport = FakeTransport();
      final container = ProviderContainer(
        overrides: [
          pairingTransportProvider.overrideWithValue(transport),
          setupActionProvider.overrideWith(NoopSetup.new),
          profilesProvider.overrideWith(
            () => TestProfiles(
              page == 'list'
                  ? [
                      Profile.normal(
                        label: 'Saved',
                        url: 'https://example.com/sub',
                      ),
                    ]
                  : [],
            ),
          ),
        ],
      );
      globalState.container = container;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            child: page == 'form'
                ? const Scaffold(
                    body: SingleChildScrollView(child: AddProfileForm()),
                  )
                : page == 'edit'
                ? EditProfileView(
                    profile: Profile.normal(url: 'https://example.com/sub'),
                  )
                : page == 'picker'
                ? const ProfilesView(picker: true)
                : page == 'sort'
                ? ReorderableProfilesSheet(
                    profiles: [Profile.normal(label: 'Saved')],
                  )
                : page == 'add'
                ? Scaffold(
                    body: AddProfileMenu(
                      builder: (open) => TextButton(
                        onPressed: open,
                        child: const Text('Open add'),
                      ),
                    ),
                  )
                : const ProfilesView(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      if (page == 'add') {
        await tester.tap(find.text('Open add'));
        await tester.pumpAndSettle();
      }
      final qr = find.byKey(const ValueKey('receive-subscription-qr'));
      final scan = find.byKey(const ValueKey('scan-subscription-qr'));
      final toggle = find.byKey(const Key('receive-qr-toggle'));
      if (page == 'empty' || page == 'list') {
        expect(toggle.hitTestable(), findsOneWidget);
        if (page == 'list') {
          expect(qr, findsNothing);
          expect(transport.session, isNull);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
        }
        expect(qr, findsOneWidget);
        expect(scan, findsOneWidget);
        expect(find.text(appName), findsNothing);
        expect(find.byType(AddProfileForm), findsNothing);
        if (page == 'list') {
          final ticket = tester.getRect(find.byType(ProfileItem));
          expect(ticket.top, greaterThan(tester.getRect(scan).bottom));
          expect(
            ticket.bottom,
            closeTo(tester.view.physicalSize.height - 16, 1),
          );
        }
        expect(tester.getRect(scan).width, lessThanOrEqualTo(320));
        expect(
          tester.getRect(scan).width,
          lessThan(tester.getRect(find.byType(ReceiveSubscriptionPanel)).width),
        );
        expect(
          tester.getRect(scan).top,
          greaterThan(tester.getRect(qr).bottom),
        );
      } else {
        expect(toggle, findsNothing);
        expect(qr, findsNothing);
        expect(scan, findsNothing);
        expect(find.byType(ReceiveSubscriptionPanel), findsNothing);
        expect(transport.session, isNull);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      if (page == 'empty' || page == 'list') {
        expect(transport.session!.closed, isTrue);
      }
    });
  }

  testWidgets(
    'empty library shows a receiver until the first profile arrives',
    (tester) async {
      final transport = FakeTransport();
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(TestProfiles.new),
          pairingTransportProvider.overrideWithValue(transport),
          setupActionProvider.overrideWith(NoopSetup.new),
        ],
      );
      globalState.container = container;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: ProfilesView()),
        ),
      );
      await tester.pumpAndSettle();
      final qr = find.byKey(const ValueKey('receive-subscription-qr'));
      final toggle = find.byKey(const Key('receive-qr-toggle'));
      expect(qr, findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(qr, findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final session = transport.session!;
      final profile = Profile.normal(
        label: 'Saved',
        url: 'https://example.invalid/sub',
      );
      container.read(profilesProvider.notifier).put(profile);
      await tester.pumpAndSettle();
      expect(session.closed, isTrue);
      expect(qr, findsNothing);
      await container.read(profilesProvider.notifier).del(profile.id);
      await tester.pumpAndSettle();
      expect(qr, findsOneWidget);
      expect(transport.session, isNot(same(session)));
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets('add sheet over the list does not mount a second receive panel', (
    tester,
  ) async {
    final transport = FakeTransport();
    final container = ProviderContainer(
      overrides: [
        pairingTransportProvider.overrideWithValue(transport),
        profilesProvider.overrideWith(
          () => TestProfiles([
            Profile.normal(label: 'Saved', url: 'https://example.com/sub'),
          ]),
        ),
      ],
    );
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ProfilesView()),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('receive-qr-toggle')));
    await tester.pumpAndSettle();
    expect(find.byType(ReceiveSubscriptionPanel), findsOneWidget);
    await tester.tap(find.byTooltip(currentAppLocalizations.addProfile));
    await tester.pumpAndSettle();
    expect(find.byType(AddProfileForm), findsOneWidget);
    expect(
      find.byType(ReceiveSubscriptionPanel, skipOffstage: false),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AddProfileForm),
        matching: find.byType(ReceiveSubscriptionPanel),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('received link uses silent import and confirms only afterwards', (
    tester,
  ) async {
    final transport = FakeTransport();
    final gate = Completer<void>();
    final action = RecordingImports(pending: gate.future);
    final container = ProviderContainer(
      overrides: [
        pairingTransportProvider.overrideWithValue(transport),
        setupActionProvider.overrideWith(NoopSetup.new),
        profilesActionProvider.overrideWith(() => action),
        profilesProvider.overrideWith(TestProfiles.new),
      ],
    );
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: Scaffold(body: ReceiveSubscriptionPanel())),
      ),
    );
    await tester.pump();
    await tester.pump();
    final imported = transport.import!('https://example.com/sub');
    await tester.pump();
    final scan = find.byKey(const ValueKey('scan-subscription-qr'));
    expect(tester.widget<FilledButton>(scan).onPressed, isNull);
    expect(action.interactiveCalls, [false]);
    expect(find.text(currentAppLocalizations.pairingReceived), findsNothing);
    gate.complete();
    expect(await imported, isTrue);
    expect(await transport.import!('https://example.com/other'), isTrue);
    expect(action.interactiveCalls, [false, false]);
    transport.session!.done.complete(true);
    await tester.pump();
    await tester.pump();
    expect(action.links, [
      'https://example.com/sub',
      'https://example.com/other',
    ]);
    expect(find.text(currentAppLocalizations.pairingReceived), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });
}
