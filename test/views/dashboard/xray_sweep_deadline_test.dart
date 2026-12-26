import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/constant.dart' show packageName;
import 'package:fl_clash/common/system.dart' show system;
import 'package:fl_clash/core/xray_subscription.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_profiles.dart';

void main() {
  // The panel fixture selects two reserve members per visible server.
  final panel = parseXraySubscription(
    File('test/fixtures/xray_happ.json').readAsStringSync(),
  ).single;
  final servers = [
    for (var i = 0; i < 27; i++)
      XrayServerConfig(
        name: 'Row$i',
        protocol: panel.protocol,
        config: panel.config,
      ),
  ];
  const channel = MethodChannel('$packageName/portal');
  late ProviderContainer container;
  late List<String> sent;
  late Map<String, int> replies;
  late int durationMs;
  late List<(String, int)> reported;
  late bool failed;
  Completer<void>? firstBatch;
  Completer<void>? picking;

  Future<XraySweepOutcome> startSweep(WidgetTester tester) =>
      testDelayWithChild(
        container.read,
        servers,
        wasRunning: true,
        force: true,
        createStopwatch: tester.binding.clock.stopwatch,
      );

  void mount(WidgetTester tester) {
    firstBatch = null;
    picking = null;
    reported = [];
    failed = false;
    resetSweepQueuesForTesting();
    system.setAndroidForTesting(true);
    addTearDown(() => system.setAndroidForTesting(null));
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        xrayServersProvider.overrideWith((ref) async => servers),
        xrayManualSweepProvider.overrideWithValue(
          (_, {onRequest}) => startSweep(tester),
        ),
        xrayServerSelectionProvider.overrideWithValue((server) async {
          await picking?.future;
          container
              .read(portalSelectionProvider.notifier)
              .pickXray(server.name);
        }),
      ],
    );
    globalState.container = container;
    addTearDown(container.dispose);
    container.listen(currentProfileIdProvider, (_, _) {});
    container.listen(appSettingProvider, (_, _) {});
    container.read(currentProfileIdProvider.notifier).value = 1;
    container
        .read(patchClashConfigProvider.notifier)
        .update((s) => s.copyWith(mode: Mode.global));
    container
        .read(appSettingProvider.notifier)
        .update(
          (s) => s.copyWith(portalPingXrayAlgorithm: PingAlgorithm.beautiful),
        );
    container
        .read(portalChildRowsProvider.notifier)
        .remember(profileId: '1', servers: servers);

    sent = [];
    replies = {};
    durationMs = -1;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'reportXrayTestFailed') failed = true;
      if (call.method == 'reportXrayLatency') {
        reported.add((call.arguments['leaf'], call.arguments['latency']));
      }
      if (call.method == 'measureStop') return {'ok': true};
      if (call.method == 'testNote') durationMs = call.arguments['durationMs'];
      if (call.method != 'measureStart') return null;
      final tags = (jsonDecode(call.arguments['tags']) as List).cast<String>();
      final timeout = call.arguments['timeoutMs'] as int;
      final limit = call.arguments['limit'] as int;
      final first = sent.isEmpty;
      sent.addAll(tags);
      if (first) await firstBatch?.future;
      final answers = {
        for (final tag in tags)
          if (replies[tag] case final int ms when ms <= timeout) tag: ms,
      };
      // Each native worker takes the next tag as soon as it finishes.
      // Silent members use all three Beautiful → Normal → native attempts.
      final workers = List.filled(limit, 0);
      for (final tag in tags) {
        final next = workers.indexOf(workers.reduce(min));
        workers[next] += answers[tag] ?? 3 * timeout;
      }
      await Future<void>.delayed(
        Duration(milliseconds: workers.reduce(max) + 60),
      );
      return {
        'ok': true,
        'rows': jsonEncode({
          'rows': [
            for (final tag in tags) {'tag': tag, 'delay': answers[tag] ?? -2},
          ],
        }),
      };
    });
  }

  Future<XraySweepOutcome> sweep(WidgetTester tester) async {
    final result = startSweep(tester);
    await tester.pump();
    await tester.pump(const Duration(minutes: 3));
    return result;
  }

  testWidgets('one silent member per row still reaches all 27 rows in 120s', (
    tester,
  ) async {
    mount(tester);
    for (var i = 0; i < servers.length; i++) {
      replies['node-$i-1'] = 200;
    }
    final result = await sweep(tester);
    expect(
      result.measured,
      27,
      reason: 'elapsed=${durationMs}ms, ${result.failure}',
    );
    expect(result.failure, isEmpty);
    expect(durationMs, inInclusiveRange(1, 120000));
    expect(
      sent,
      unorderedEquals([
        for (var i = 0; i < servers.length; i++) ...['node-$i-0', 'node-$i-1'],
      ]),
    );
    expect(container.read(tcpDelayProvider), {
      for (final server in servers) server.name: [200],
    });
    expect(container.read(delayBusyProvider), isEmpty);
  });

  testWidgets(
    'two slow worker rounds per batch still give the last row a chance',
    (tester) async {
      mount(tester);
      replies['node-26-1'] = 178;
      container.read(tcpDelayProvider.notifier).record('Row25', 42);
      final result = await sweep(tester);
      expect(
        result.measured,
        1,
        reason: 'elapsed=${durationMs}ms, ${result.failure}',
      );
      expect(durationMs, inInclusiveRange(1, 120000));
      expect(sent, hasLength(54));
      final trails = container.read(tcpDelayProvider);
      expect(trails, hasLength(27));
      expect(trails['Row26'], [178]);
      expect(trails['Row25'], [null, 42]);
      expect(
        container.read(tcpDelayProvider.notifier).isFresh('Row25'),
        isTrue,
      );
      expect(container.read(delayBusyProvider), isEmpty);
    },
  );

  testWidgets(
    'a stalled batch cannot turn a later selected reply into Failed',
    (tester) async {
      mount(tester);
      firstBatch = Completer<void>();
      replies['node-0-0'] = 1;
      replies['node-26-1'] = 178;
      container.read(portalSelectionProvider.notifier).pickXray('Row26');
      final bolt = container.read(xrayBestAfterPingProvider)();
      await tester.pump();
      await tester.pump(const Duration(seconds: 120));
      expect(sent, hasLength(54));
      expect(durationMs, inInclusiveRange(1, 120000));
      await bolt;
      expect(failed, isFalse);
      expect(reported, [('Row26', 178)]);
      expect(container.read(delayRunMessageProvider), isEmpty);
      expect(container.read(tcpDelayProvider)['Row0'], [null]);
      expect(container.read(tcpDelayProvider)['Row26'], [178]);
      firstBatch!.complete();
      await tester.pump(const Duration(seconds: 15));
      expect(container.read(tcpDelayProvider)['Row0'], [null]);
      expect(container.read(portalSelectionProvider).xray, 'Row26');
    },
  );

  for (final cancel in [false, true]) {
    testWidgets('deadline during AUTO restart respects cancellation=$cancel', (
      tester,
    ) async {
      mount(tester);
      picking = Completer<void>();
      replies['node-0-0'] = 100;
      container
          .read(appSettingProvider.notifier)
          .update((s) => s.copyWith(portalXrayAutoSelectEnabled: true));
      final result = startSweep(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(sent, hasLength(6));
      final delay = container.read(tcpDelayProvider.notifier);
      if (cancel) delay.cancelSweep();
      await tester.pump(const Duration(seconds: 100));
      final trails = container.read(tcpDelayProvider);
      expect(trails['Row0'], [100]);
      expect(trails, hasLength(cancel ? 3 : 27));
      if (!cancel) {
        expect(trails['Row26'], [null]);
        expect(delay.isFresh('Row26'), isFalse, reason: 'never dispatched');
        expect(container.read(delayBusyProvider), isEmpty);
      }
      picking!.complete();
      await tester.pump(Duration.zero);
      final outcome = await result;
      expect(outcome.cancelled, cancel);
      expect(outcome.failure, cancel ? 'cancelled' : 'deadline');
      expect(outcome.measured, 1);
      expect(container.read(delayBusyProvider), isEmpty);
      expect(sent, hasLength(6));
    });
  }
}
