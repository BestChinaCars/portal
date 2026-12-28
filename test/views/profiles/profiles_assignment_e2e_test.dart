import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/profiles/subscription_lights.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

/// Both format lights usable, the shape a dual-format subscription carries.
Future<SubscriptionHealth> _bothFormats(Profile profile) async => (
  mihomo: const FormatHealth(21, null),
  xray: const FormatHealth(17, null),
  wireguard: const FormatHealth(0, FormatProblem.missing),
  amnezia: false,
);

Profile _subscription(int id) => Profile.normal(
  label: 'profile $id',
  url: 'https://example.invalid/subscription/$id',
).copyWith(id: id);

class _MemoryFailures extends SubscriptionRefreshFailuresNotifier {
  @override
  Set<int> build() => {};

  @override
  Future<void> markSucceeded(int id) async {}
}

class _RecordingProfilesAction extends ProfilesAction {
  final downloads = <int>[];

  @override
  void build() {}

  @override
  Future<Profile> download(
    Profile profile, {
    bool Function()? isCurrent,
  }) async {
    downloads.add(profile.id);
    return profile;
  }
}

class _RecordingSetupAction extends SetupAction {
  int applyCount = 0;
  int childCount = 0;
  bool childSucceeds = true;
  int? appliedId;
  bool? forced;
  bool? silent;

  @override
  void build() {}

  @override
  Future<bool> fullSetup() => applyProfile(force: true, silence: true);

  @override
  Future<bool> reapplyPortalDocument() async {
    childCount++;
    return childSucceeds;
  }

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    applyCount++;
    appliedId = ref.read(currentProfileIdProvider);
    forced = force;
    silent = silence;
    return true;
  }
}

Future<ProviderContainer> _pumpProfiles(
  WidgetTester tester, {
  required List<Profile> profiles,
  Future<bool> Function()? onApplyActiveProfile,
  bool activeAssigned = false,
  bool pickerSheet = false,
  _RecordingSetupAction? setup,
  bool simpleRunning = false,
}) async {
  tester.view.physicalSize = const Size(411, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
      subscriptionRefreshFailuresProvider.overrideWith(_MemoryFailures.new),
      profilesActionProvider.overrideWith(_RecordingProfilesAction.new),
      profilesProvider.overrideWith(() => TestProfiles(profiles)),
      currentProfileIdProvider.overrideWithBuild((_, _) => profiles.first.id),
      if (setup != null) setupActionProvider.overrideWith(() => setup),
      if (simpleRunning) isStartProvider.overrideWith((ref) => true),
    ],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  if (activeAssigned) {
    container
        .read(portalProfileSlotsProvider.notifier)
        .selectNetwork(profiles.first.id);
    container
        .read(patchClashConfigProvider.notifier)
        .update((config) => config.copyWith(mode: Mode.rule));
  }
  container.read(viewSizeProvider.notifier).value = const Size(411, 900);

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
        home: pickerSheet
            ? const Scaffold(body: Text('dashboard'))
            : ProfilesView(
                readHealth: _bothFormats,
                onApplyActiveProfile: onApplyActiveProfile,
              ),
      ),
    ),
  );
  if (pickerSheet) {
    unawaited(
      showSheet<void>(
        context: globalState.navigatorKey.currentContext!,
        builder: (_) => ProfilesView(
          picker: true,
          readHealth: _bothFormats,
          onApplyActiveProfile: onApplyActiveProfile,
        ),
      ),
    );
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return container;
}

void main() {
  testWidgets(
    'Switching Network tickets fetches and applies the new source on Back',
    (tester) async {
      final setup = _RecordingSetupAction();
      final container = await _pumpProfiles(
        tester,
        profiles: [_subscription(1), _subscription(2)],
        activeAssigned: true,
        setup: setup,
      );
      final actions = container.read(
        profilesActionProvider.notifier,
      ) as _RecordingProfilesAction;
      final choice = find.byKey(const Key('format-select-mihomo')).last;
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pump();
      expect(container.read(portalProfileSlotsProvider).networkProfileId, 2);
      expect(setup.applyCount, 0);
      expect(actions.downloads, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(actions.downloads, [2]);
      expect(setup.appliedId, 2);
      expect(setup.applyCount, 1);
      expect(setup.forced, true);
    },
  );

  testWidgets(
    'a Simple variant change reloads the same subscription and child on root exit',
    (tester) async {
      final setup = _RecordingSetupAction();
      final container = await _pumpProfiles(
        tester,
        profiles: [_subscription(1)],
        setup: setup,
        simpleRunning: true,
      );
      final slots = container.read(portalProfileSlotsProvider.notifier);
      slots.selectSimple(1, SimplePortalFormat.xray, variantId: 'xray-0');
      container.read(currentPageLabelProvider.notifier).toProfiles();
      await tester.pump();
      slots.selectSimple(1, SimplePortalFormat.xray, variantId: 'xray-1');
      container
          .read(currentPageLabelProvider.notifier)
          .toPage(PageLabel.dashboard);
      await tester.pump();
      final actions = container.read(
        profilesActionProvider.notifier,
      ) as _RecordingProfilesAction;
      expect(actions.downloads, [1]);
      expect(setup.appliedId, 1);
      expect(setup.childCount, 1);
      expect(setup.applyCount, 1);
      expect(
        container.read(portalProfileSlotsProvider).simpleProfileVariantId,
        'xray-1',
      );
    },
  );

  testWidgets('clearing Network switches to the remaining Simple assignment', (
    tester,
  ) async {
    final setup = _RecordingSetupAction();
    final container = await _pumpProfiles(
      tester,
      profiles: [_subscription(1), _subscription(2)],
      activeAssigned: true,
      setup: setup,
    );
    container.read(portalProfileSlotsProvider.notifier)
      ..selectSimple(2, SimplePortalFormat.xray)
      ..clearNetwork(1);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(container.read(patchClashConfigProvider).mode, Mode.global);
    expect(container.read(currentProfileIdProvider), 2);
    expect(setup.appliedId, 2);
    expect(setup.applyCount, 1);
  });

  testWidgets('Back applies the edited active subscription before leaving', (
    tester,
  ) async {
    var applies = 0;
    final active = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [active, _subscription(2)],
      activeAssigned: true,
      onApplyActiveProfile: () async {
        applies++;
        return true;
      },
    );
    container
        .read(profilesProvider.notifier)
        .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(applies, 1);
  });

  testWidgets('Back without edits does not apply the active subscription', (
    tester,
  ) async {
    var applies = 0;
    await _pumpProfiles(
      tester,
      profiles: [_subscription(1), _subscription(2)],
      activeAssigned: true,
      onApplyActiveProfile: () async {
        applies++;
        return true;
      },
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(applies, 0);
  });

  testWidgets('Editing a non-active subscription does not apply on Back', (
    tester,
  ) async {
    var applies = 0;
    final other = _subscription(2);
    final container = await _pumpProfiles(
      tester,
      profiles: [_subscription(1), other],
      activeAssigned: true,
      onApplyActiveProfile: () async {
        applies++;
        return true;
      },
    );
    container
        .read(profilesProvider.notifier)
        .put(other.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(applies, 0);
  });

  testWidgets('Toggling the active Network format applies on Back', (
    tester,
  ) async {
    var applies = 0;
    final container = await _pumpProfiles(
      tester,
      profiles: [_subscription(1), _subscription(2)],
      activeAssigned: true,
      onApplyActiveProfile: () async {
        applies++;
        return true;
      },
    );
    await tester.tap(find.byKey(const Key('format-select-mihomo')).first);
    await tester.pump();
    expect(container.read(portalProfileSlotsProvider).networkProfileId, isNull);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(applies, 1);
  });

  testWidgets(
    'A restored active document applies even without metadata edits',
    (tester) async {
      var applies = 0;
      final container = await _pumpProfiles(
        tester,
        profiles: [_subscription(1), _subscription(2)],
        activeAssigned: true,
        onApplyActiveProfile: () async {
          applies++;
          return true;
        },
      );
      container.read(profileDocumentChangesProvider.notifier).markChanged(1);
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(applies, 1);
    },
  );

  testWidgets('Switching root destinations applies the edited subscription', (
    tester,
  ) async {
    var applies = 0;
    final active = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [active],
      activeAssigned: true,
      onApplyActiveProfile: () async {
        applies++;
        return true;
      },
    );
    container.read(currentPageLabelProvider.notifier).toProfiles();
    await tester.pump();
    container
        .read(profilesProvider.notifier)
        .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
    await tester.pump();
    container
        .read(currentPageLabelProvider.notifier)
        .toPage(PageLabel.dashboard);
    await tester.pump();
    expect(applies, 1);
  });

  testWidgets('Back shows loading until the active config has applied', (
    tester,
  ) async {
    final applying = Completer<bool>();
    final active = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [active],
      activeAssigned: true,
      onApplyActiveProfile: () => applying.future,
    );
    container
        .read(profilesProvider.notifier)
        .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
    await tester.pump();
    final pop = tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    applying.complete(true);
    await pop;
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('A non-active document restore does not apply on Back', (
    tester,
  ) async {
    var applies = 0;
    final container = await _pumpProfiles(
      tester,
      profiles: [_subscription(1), _subscription(2)],
      activeAssigned: true,
      onApplyActiveProfile: () async {
        applies++;
        return true;
      },
    );
    container.read(profileDocumentChangesProvider.notifier).markChanged(2);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(applies, 0);
  });

  testWidgets('Choosing the active Simple format applies on Back', (
    tester,
  ) async {
    var applies = 0;
    await _pumpProfiles(
      tester,
      profiles: [_subscription(1), _subscription(2)],
      onApplyActiveProfile: () async {
        applies++;
        return true;
      },
    );
    await tester.tap(find.byKey(const Key('format-select-xray')).first);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(applies, 1);
  });

  testWidgets(
    'Choosing Simple while Network is assigned does not apply on Back',
    (tester) async {
      var applies = 0;
      final container = await _pumpProfiles(
        tester,
        profiles: [_subscription(1), _subscription(2)],
        activeAssigned: true,
        onApplyActiveProfile: () async {
          applies++;
          return true;
        },
      );
      await tester.ensureVisible(
        find.byKey(const Key('format-select-xray')).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('format-select-xray')).last);
      await tester.pump();
      expect(container.read(portalProfileSlotsProvider).simpleProfileId, 2);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(applies, 0);
    },
  );

  testWidgets(
    'A refused apply keeps the subscription page and retries on Back',
    (tester) async {
      var attempts = 0;
      final active = _subscription(1);
      final container = await _pumpProfiles(
        tester,
        profiles: [active],
        activeAssigned: true,
        onApplyActiveProfile: () async => ++attempts == 2,
      );
      container
          .read(profilesProvider.notifier)
          .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(ProfilesView), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(attempts, 2);
    },
  );

  testWidgets(
    'The picker sheet close button applies an edited active profile',
    (tester) async {
      var applies = 0;
      final active = _subscription(1);
      final container = await _pumpProfiles(
        tester,
        profiles: [active],
        activeAssigned: true,
        pickerSheet: true,
        onApplyActiveProfile: () async {
          applies++;
          return true;
        },
      );
      container
          .read(profilesProvider.notifier)
          .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
      await tester.pump();
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      expect(applies, 1);
    },
  );

  testWidgets('A rapid return keeps failed root apply pending for retry', (
    tester,
  ) async {
    final applying = Completer<bool>();
    var attempts = 0;
    final active = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [active],
      activeAssigned: true,
      onApplyActiveProfile: () {
        attempts++;
        return attempts == 1 ? applying.future : Future.value(true);
      },
    );
    container.read(currentPageLabelProvider.notifier).toProfiles();
    await tester.pump();
    container
        .read(profilesProvider.notifier)
        .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
    await tester.pump();
    container
        .read(currentPageLabelProvider.notifier)
        .toPage(PageLabel.dashboard);
    await tester.pump();
    container.read(currentPageLabelProvider.notifier).toProfiles();
    applying.complete(false);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(attempts, 2);
  });

  testWidgets('Back forces the selected profile through SetupAction', (
    tester,
  ) async {
    final setup = _RecordingSetupAction();
    final active = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [active, _subscription(2)],
      activeAssigned: true,
      setup: setup,
    );
    container
        .read(profilesProvider.notifier)
        .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(setup.applyCount, 1);
    expect(setup.appliedId, active.id);
    expect(setup.forced, true);
    expect(setup.silent, true);
  });

  testWidgets('A running Simple child reloads before the config apply', (
    tester,
  ) async {
    final setup = _RecordingSetupAction();
    final active = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [active],
      setup: setup,
      simpleRunning: true,
    );
    container
        .read(profilesProvider.notifier)
        .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(setup.childCount, 1);
    expect(setup.applyCount, 1);
  });

  testWidgets('A refused Simple child reload keeps Back on subscriptions', (
    tester,
  ) async {
    final setup = _RecordingSetupAction()..childSucceeds = false;
    final active = _subscription(1);
    final container = await _pumpProfiles(
      tester,
      profiles: [active],
      setup: setup,
      simpleRunning: true,
    );
    container
        .read(profilesProvider.notifier)
        .put(active.copyWith(lastUpdateDate: DateTime.utc(2026, 12, 28)));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(setup.childCount, 1);
    expect(setup.applyCount, 0);
    expect(find.byType(ProfilesView), findsOneWidget);
  });

  testWidgets(
    'checking a format on the Profiles page assigns that subscription slot',
    (tester) async {
      final container = await _pumpProfiles(
        tester,
        profiles: [_subscription(1), _subscription(2)],
      );

      // The real page renders both a Network and a Simple choice per card.
      expect(find.byKey(const Key('format-select-mihomo')), findsWidgets);
      expect(find.byKey(const Key('format-select-xray')), findsWidgets);

      // Assign profile 1's Mihomo to the Network slot from the actual page.
      await tester.tap(find.byKey(const Key('format-select-mihomo')).first);
      await tester.pump();

      expect(
        container.read(portalProfileSlotsProvider).networkProfileId,
        1,
        reason:
            'Tapping the Network checkbox on the page must assign the slot.',
      );

      // Assign profile 1's Xray to the Simple slot as well.
      await tester.tap(find.byKey(const Key('format-select-xray')).first);
      await tester.pump();

      final slots = container.read(portalProfileSlotsProvider);
      expect(slots.simpleProfileId, 1);
      expect(slots.simpleProfileFormat, SimplePortalFormat.xray);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unchecking a format on the Profiles page clears only that slot',
    (tester) async {
      final container = await _pumpProfiles(
        tester,
        profiles: [_subscription(1)],
      );
      container.read(portalProfileSlotsProvider.notifier).restore((
        networkProfileId: 1,
        simpleProfileId: 1,
        simpleProfileFormat: SimplePortalFormat.xray,
        simpleProfileVariantId: null,
      ));
      await tester.pump();

      await tester.tap(find.byKey(const Key('format-select-mihomo')).first);
      await tester.pump();

      final slots = container.read(portalProfileSlotsProvider);
      expect(slots.networkProfileId, isNull);
      expect(slots.simpleProfileId, 1);
    },
  );
}
