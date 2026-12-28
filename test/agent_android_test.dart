import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/agent/api.dart';
import 'package:fl_clash/agent/runtime.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/app_paths.dart';
import 'helpers/scratch_temp.dart';
import 'helpers/test_profiles.dart';

// App initialization normally attaches the coordinator before access starts.
// Keep its launch-time telemetry and timer hooks out of a read-only API test.
class _Setup extends SetupAction {
  @override
  void build() {}

  @override
  Future<bool> inputsApplied() async => true;
}

class _Network extends Fake implements CoreController {
  @override
  Future<({List<Group> groups, ProxiesData raw})> getProxiesGroupsWithRaw({
    required ProxiesSortType sortType,
    required DelayMap delayMap,
    required Map<String, String> selectedMap,
    required String defaultTestUrl,
  }) async => const (
    groups: [
      Group(
        name: 'private filter',
        type: GroupType.Selector,
        all: [
          Proxy(name: 'private node', type: 'socks5'),
          Proxy(name: 'DIRECT', type: 'Direct'),
        ],
      ),
    ],
    raw: ProxiesData(
      proxies: {
        'private filter': {'now': 'private node'},
      },
      all: ['private filter'],
    ),
  );
}

class _NoFailures extends SubscriptionRefreshFailuresNotifier {
  @override
  Set<int> build() => const {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('$packageName/portal');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late ProviderContainer container;
  late AgentApi api;
  late Json? native;
  late int sampleEpoch;
  late List<String> calls;
  setUp(() {
    system.setAndroidForTesting(true);
    calls = [];
    native = null;
    sampleEpoch = 5;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'status' => native,
        'traffic' => {
          'ok': true,
          'generation': 17,
          'fdEpoch': sampleEpoch,
          'up': 0,
          'down': 123,
        },
        _ => throw StateError('unexpected runtime action'),
      };
    });
    container = ProviderContainer(
      overrides: [
        setupActionProvider.overrideWith(_Setup.new),
        coreHandlerProvider.overrideWithValue(_Network()),
        profilesProvider.overrideWith(() => TestProfiles([])),
        subscriptionRefreshFailuresProvider.overrideWith(_NoFailures.new),
        safeModeProvider.overrideWithValue(false),
      ],
    );
    // Mirror the app's config listener across asynchronous profile reads.
    container.listen(configProvider, (_, _) {});
    container.read(initProvider.notifier).value = true;
    container
        .read(patchClashConfigProvider.notifier)
        .update((s) => s.copyWith(mode: Mode.global));
    final agent = PortalAgent(container.read, () => true);
    api = AgentApi(snapshot: agent.snapshot, approve: (_, _) async => false);
  });
  tearDown(() {
    api.dispose();
    container.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    system.setAndroidForTesting(null);
  });
  Future<Json> get(String path, [Json query = const {}]) => api.handle({
    'expiresAt': DateTime.now()
        .toUtc()
        .add(const Duration(minutes: 1))
        .toIso8601String(),
    'method': 'GET',
    'path': '/v1/$path',
    'scopes': ['observe', 'profiles.read'],
    'deviceId': 'fixture',
    'body': <String, dynamic>{},
    'query': query,
    'revision': '',
    'key': '',
  });
  test('Android reports foreground without tying access to the UI', () async {
    container.read(appVisibleProvider.notifier).value = false;
    expect((await get('capabilities'))['data']['foreground'], isFalse);
    expect((await get('state'))['status'], 200);
  });

  test(
    'Network projects the applied core into opaque filters and servers',
    () async {
      final directory = scratchTempDir('agent-network-');
      addTearDown(() => trashDir(directory));
      await useAppPaths(directory);
      final yaml = File(await appPath.getProfilePath('42'));
      await yaml.parent.create(recursive: true);
      await yaml.writeAsString(
        'proxies:\n  - {name: private node, type: socks5, server: example.invalid, port: 3128}\nrules: [MATCH]\n',
      );
      (container.read(profilesProvider.notifier) as TestProfiles).put(
        Profile.normal(url: 'https://example.invalid/private').copyWith(id: 42),
      );
      container.listen(currentProfileIdProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = 42;
      container.read(portalProfileSlotsProvider.notifier).selectNetwork(42);
      container
          .read(patchClashConfigProvider.notifier)
          .update((s) => s.copyWith(mode: Mode.rule));
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      container.read(runTimeProvider.notifier).value = 1;
      native = {
        'phase': 'Active',
        'owner': 'Mihomo',
        'generation': 27,
        'fdEpoch': 2,
        'engine': true,
        'child': false,
      };
      final state = (await get('state'))['data'];
      expect(state['engine'], 'mihomo');
      final profiles = (await get('profiles'))['data']['items'] as List;
      expect(profiles.single['assignedModes'], ['network']);
      final filters = (await get('filters'))['data']['items'] as List;
      final scope = filters.single['scopeId'];
      final servers = (await get('servers', {'scopeId': scope}))['data'];
      expect((servers['items'] as List).single['protocol'], 'socks5');
      expect(servers['selectedId'], filters.single['selectedId']);
      expect(
        jsonEncode([state, profiles, filters, servers]),
        isNot(contains('private')),
      );
      expect(calls.toSet(), {'status'});
    },
  );

  test(
    'Android reports only observed status, never starts a VPN on reads',
    () async {
      expect((await get('state'))['data']['phase'], 'Unknown');
      native = {
        'phase': 'Off',
        'generation': 0,
        'fdEpoch': 0,
        'engine': false,
        'child': false,
      };
      expect((await get('state'))['data']['phase'], 'Off');
      expect((await get('profiles'))['data']['items'], isEmpty);
      expect((await get('capabilities'))['data']['transport'], 'loopback');
      expect((await get('traffic'))['status'], 503);
      expect(calls, everyElement('status'));
      expect(container.read(setupActionProvider.notifier).runIntent, isNull);
    },
  );
  test(
    'Xray totals and control revision follow the native owner and fd epoch',
    () async {
      container.read(runTimeProvider.notifier).value = 1;
      native = {
        'phase': 'Active',
        'owner': 'Xray',
        'generation': 17,
        'fdEpoch': 5,
        'engine': true,
        'child': true,
        'selectedServer': 'private node',
        'childLine': 'private detail',
        'selectedProfileId': 99999,
      };
      final state = (await get('state'))['data'];
      expect(state['phase'], 'Active');
      expect(state['engine'], 'xray');
      expect(state['generation'], '17');
      expect(state['fdEpoch'], 5);
      expect(jsonEncode(state), isNot(contains('private')));
      final traffic = (await get('traffic'))['data'];
      expect(traffic['upBytes'], '0');
      expect(traffic['downBytes'], '123');
      expect(traffic['generation'], state['generation']);
      expect(traffic['fdEpoch'], state['fdEpoch']);
      sampleEpoch = 6;
      expect((await get('traffic'))['status'], 503);
      native!['fdEpoch'] = 6;
      expect(
        (await get('state'))['data']['controlRevision'],
        isNot(state['controlRevision']),
      );
      native!['owner'] = 'Mihomo';
      expect((await get('state'))['data']['connected'], isNull);
      expect((await get('traffic'))['status'], 503);
      expect(calls.toSet(), {'status', 'traffic'});
    },
  );
}
