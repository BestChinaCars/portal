import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/subscription_facts.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/scratch_temp.dart';
import '../helpers/setup_actions.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

const _nodeBody = '''
proxies:
  - name: de-3
    type: ss
    server: de-3.example.com
    port: 443
''';

Uint8List _bytes(String body) => Uint8List.fromList(utf8.encode(body));

Response<Uint8List> _answer(String url, Uint8List body) => Response(
  requestOptions: RequestOptions(path: url),
  statusCode: 200,
  data: body,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _MockCoreHandlerInterface core;

  setUpAll(() async {
    root = scratchTempDir('profile_refresh_test');
    await useAppPaths(root);
    await AppLocalizations.load(const Locale('en'));
    globalState.packageInfo = PackageInfo(
      appName: 'Portal',
      packageName: 'io.portal.xfc',
      version: '0.8.03',
      buildNumber: '336',
    );
  });

  tearDownAll(() => trashDir(root));

  setUp(() {
    core = _MockCoreHandlerInterface();
    when(() => core.validateConfig(any())).thenAnswer((_) async => '');
    when(
      () => core.fetchSubscription(
        any(),
        userAgent: any(named: 'userAgent'),
        headers: any(named: 'headers'),
        onHeaders: any(named: 'onHeaders'),
      ),
    ).thenAnswer((_) async => null);
  });

  (ProviderContainer, ProfilesAction, ApplyRecordingSetupAction) buildContainer(
    List<Profile> profiles,
  ) {
    final container = ProviderContainer(
      overrides: [
        currentProfileIdProvider.overrideWithBuild(
          (_, _) => profiles.isEmpty ? null : profiles.first.id,
        ),
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        setupActionProvider.overrideWith(ApplyRecordingSetupAction.new),
      ],
    );
    addTearDown(container.dispose);
    final setupAction =
        container.read(setupActionProvider.notifier)
            as ApplyRecordingSetupAction;
    final action = container.read(profilesActionProvider.notifier);
    return (container, action, setupAction);
  }

  test(
    'the default core request uses the stock mihomo agent for expiry',
    () async {
      final profile = Profile.normal(
        label: 'Sub',
        url: 'https://sub.example.com/x',
        sendDeviceHeaders: false,
      );
      final (container, action, _) = buildContainer([profile]);
      final seconds =
          DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch ~/
          1000;
      final agents = <String>[];
      when(
        () => core.fetchSubscription(
          any(),
          userAgent: any(named: 'userAgent'),
          headers: any(named: 'headers'),
          onHeaders: any(named: 'onHeaders'),
        ),
      ).thenAnswer((invocation) async {
        final agent = invocation.namedArguments[#userAgent] as String;
        agents.add(agent);
        if (agent.startsWith('mihomo/v')) {
          final onHeaders =
              invocation.namedArguments[#onHeaders]
                  as void Function(Map<String, List<String>>)?;
          onHeaders?.call({
            'Subscription-Userinfo': [
              'upload=1; download=2; total=100; expire=$seconds',
            ],
          });
        }
        return _bytes(_nodeBody);
      });
      action.fetch =
          (
            url, {
            timeout = downloadTimeoutDuration,
            headers = const {},
          }) async => _answer(url, _bytes(_nodeBody));

      await action.updateProfile(profile);

      expect(agents.first, startsWith('mihomo/v'));
      final stored = container.read(profilesProvider).single;
      expect(stored.subscriptionInfo?.expire, seconds);
      expect(SubscriptionFacts.of(stored).mark, '✅');
    },
  );

  group('an identical refresh', () {
    test('missing expiry header clears a previously shown date', () async {
      final profile =
          Profile.normal(
            label: 'Sub',
            url: 'https://sub.example.com/x',
            sendDeviceHeaders: false,
          ).copyWith(
            subscriptionInfo: SubscriptionInfo(
              expire:
                  DateTime.now()
                      .add(const Duration(days: 30))
                      .millisecondsSinceEpoch ~/
                  1000,
            ),
          );
      final accepted = await profile.saveFile(_bytes(_nodeBody), validate: _ok);
      final (container, action, setupAction) = buildContainer([accepted]);
      action.fetch =
          (
            url, {
            timeout = downloadTimeoutDuration,
            headers = const {},
          }) async => _answer(url, _bytes(_nodeBody));

      await action.updateProfile(accepted);

      final stored = container.read(profilesProvider).single;
      expect(stored.subscriptionInfo?.expire, 0);
      expect(SubscriptionFacts.of(stored).mark, '⏳');
      expect(SubscriptionFacts.of(stored).expiry, '—');
      expect(setupAction.applyCount, 0);
    });

    test(
      'stores expiry metadata without replacing the config or applying core',
      () async {
        final profile = Profile.normal(
          label: 'Sub',
          url: 'https://sub.example.com/x',
          sendDeviceHeaders: false,
        );
        final accepted = await profile.saveFile(
          _bytes(_nodeBody),
          validate: _ok,
        );
        final (container, action, setupAction) = buildContainer([accepted]);
        final seconds =
            DateTime.now()
                .add(const Duration(days: 30))
                .millisecondsSinceEpoch ~/
            1000;
        action.fetch =
            (
              url, {
              timeout = downloadTimeoutDuration,
              headers = const {},
            }) async => Response(
              requestOptions: RequestOptions(path: url),
              statusCode: 200,
              data: _bytes(_nodeBody),
              headers: Headers.fromMap({
                'subscription-userinfo': [
                  'upload=1; download=2; total=100; expire=$seconds',
                ],
              }),
            );

        await action.updateProfile(accepted);

        final stored = container.read(profilesProvider).single;
        expect(stored.lastUpdateDate, accepted.lastUpdateDate);
        expect(stored.subscriptionInfo?.expire, seconds);
        expect(SubscriptionFacts.of(stored).mark, '✅');
        expect(SubscriptionFacts.of(stored).expiry, isNot('—'));
        expect(setupAction.applyCount, 0);
      },
    );

    test('does not reapply the core and leaves the update date', () async {
      final profile = Profile.normal(
        label: 'Sub',
        url: 'https://sub.example.com/x',
        sendDeviceHeaders: false,
      );
      final accepted = await profile.saveFile(_bytes(_nodeBody), validate: _ok);
      final (container, action, setupAction) = buildContainer([accepted]);

      // The panel answers with the same bytes the engine already runs.
      action.fetch =
          (
            url, {
            timeout = downloadTimeoutDuration,
            headers = const {},
          }) async => _answer(url, _bytes(_nodeBody));

      await action.updateProfile(accepted);

      expect(setupAction.applyCount, 0);
      final stored = container.read(profilesProvider).single;
      expect(stored.lastUpdateDate, accepted.lastUpdateDate);
      // Nothing was put either: the record (and its counters) stay as they were.
      expect(stored.subscriptionInfo, isNull);
      expect(stored.providerHeaders, isEmpty);
    });
  });

  group('a failed refresh', () {
    test('skips one next due update of that profile, then resumes', () async {
      final profile =
          Profile.normal(
            label: 'Sub',
            url: 'https://sub.example.com/x',
            sendDeviceHeaders: false,
          ).copyWith(
            lastUpdateDate: DateTime.now().subtract(const Duration(days: 10)),
          );
      final (_, action, _) = buildContainer([profile]);

      var engineCalls = 0;
      action.fetch =
          (url, {timeout = downloadTimeoutDuration, headers = const {}}) async {
            // Only the engine fetch carries no user-agent; the xray probe does.
            if (!headers.containsKey('User-Agent')) {
              engineCalls++;
              if (engineCalls == 1) throw StateError('panel down');
            }
            return _answer(url, _bytes(_nodeBody));
          };

      // Pass 1: the refresh fails and is recorded.
      expect(await action.autoUpdateProfiles(), isEmpty);
      expect(engineCalls, 1);

      // Pass 2: the next due update is skipped, no fetch is made.
      expect(await action.autoUpdateProfiles(), isEmpty);
      expect(engineCalls, 1);

      // Pass 3: the profile is due again and the panel answers.
      expect(await action.autoUpdateProfiles(), {profile.id});
      expect(engineCalls, 2);
    });
  });
}

Future<String> _ok(String path, String key) async => '';
