import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/constant.dart' show packageName;
import 'package:fl_clash/common/system.dart' show system;
import 'package:fl_clash/core/xray_subscription.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/portal_runtime.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

/// Eight servers so the shared child sweep runs in two native batches
/// (six plus two): every assertion about "before the sweep finishes" rests
/// on the second batch still being in flight.
List<XrayServerConfig> _servers(int count) => [
      for (var i = 0; i < count; i++)
        XrayServerConfig(
          name: 'Node$i',
          protocol: 'socks',
          port: 1080 + i,
          config: {
            'outbounds': [
              {
                'protocol': 'socks',
                'settings': {
                  'servers': [
                    {'address': 'localhost', 'port': 1080 + i},
                  ],
                },
              },
            ],
          },
        ),
    ];

class _RecordingSetup extends SetupAction {
  final documents = <Map<String, dynamic>>[];
  Completer<void>? pending;
  bool failNext = false;

  @override
  Future<PortalRuntimeAnswer> startPortalChild(String document) async {
    documents.add(jsonDecode(document) as Map<String, dynamic>);
    await pending?.future;
    if (failNext) {
      failNext = false;
      return const PortalRuntimeAnswer(
        ok: false,
        reason: 'test node refused',
        status: PortalRuntimeStatus.unknown(),
      );
    }
    return const PortalRuntimeAnswer(
      ok: true,
      status: PortalRuntimeStatus(
        generation: 1,
        phase: 'Active',
        owner: PortalOwner.xray,
      ),
    );
  }
}

/// Fake Android portal channel: the measurement batches answer with the
/// delays [delays] names, the batch named [held] waits for a release, and
/// every latency report the app sends to the shade is recorded.
class _FakePortalChannel {
  _FakePortalChannel(this.tester) {
    const channel = MethodChannel('$packageName/portal');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        switch (call.method) {
          case 'measureStart':
            final tags =
                (jsonDecode(call.arguments['tags'] as String) as List)
                    .cast<String>();
            measureCalls++;
            if (heldBatch >= 0 && measureCalls == heldBatch + 1) {
              heldEntries.add((Completer<Object?>(), tags));
              return heldEntries.last.$1.future;
            }
            return answerFor(tags);
          case 'measureStop':
            stopMeasureCalls++;
            return {'ok': true};
          case 'setXrayCatalog':
            return true;
          case 'reportXrayLatency':
            latencyReports.add((
              call.arguments['leaf'] as String,
              call.arguments['latency'] as int,
            ));
            return null;
          case 'reportXrayTestFailed':
            testFailedReports.add(call.method);
            return null;
          case 'noteManualPing':
          case 'noteTest':
            return null;
          default:
            return null;
        }
      },
    );
  }

  final WidgetTester tester;

  /// Per-tag delays for every batch: the tag `node-i` belongs to `Node$i`.
  final Map<String, int> delays = {};

  /// Which batch index (0-based) is held open until [release] is called.
  int heldBatch = -1;

  final List<(Completer<Object?>, List<String>)> heldEntries = [];
  final List<(String, int)> latencyReports = [];
  final List<String> testFailedReports = [];
  int measureCalls = 0;
  int stopMeasureCalls = 0;

  /// The rows the core would answer for one batch: every tag gets its delay.
  Map<String, Object> answerFor(List<String> tags) => {
        'ok': true,
        'message': '',
        'rows': jsonEncode({
          'rows': [
            for (final tag in tags)
              {'tag': tag, 'delay': delays[tag] ?? -1},
          ],
        }),
      };

  void holdBatch(int index) => heldBatch = index;

  Future<void> release() async {
    for (final (completer, tags) in heldEntries) {
      completer.complete(answerFor(tags));
    }
    heldEntries.clear();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Drains the sweep's detached future chain before the test ends: the
  /// measurement stop is the sweep finally's last await, so once it has been
  /// counted the whole run has completed and the shared sweep queue is free
  /// for the next test. Left undrained, a test ends with the chain frozen
  /// mid-await and every later sweep queues behind a tail that never moves.
  Future<void> drainSweep(
    WidgetTester tester,
    _FakePortalChannel channel, {
    required int stops,
  }) async {
    await pumpUntil(tester, () => channel.stopMeasureCalls >= stops);
    await settle(tester);
  }

  Future<ProviderContainer> mount(
    WidgetTester tester, {
    required bool autoSelect,
    _RecordingSetup? setup,
    int serverCount = 8,
    String? initialPick,
  }) async {
    // Must run inside this test's zone, not in setUp: a Dart future fires its
    // listeners in the zone that created it, and a queue left over from the
    // previous test's dead fake-async zone can never release this test's
    // sweep. Fresh queues, created here, belong to this test.
    resetSweepQueuesForTesting();
    system.setAndroidForTesting(true);
    addTearDown(() => system.setAndroidForTesting(null));
    const profile = Profile(
      id: 1,
      type: ProfileType.url,
      url: 'https://example.invalid/sub',
      autoUpdateDuration: Duration.zero,
    );
    final servers = _servers(serverCount);
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        xrayServersProvider.overrideWith((ref) => Future.value(servers)),
        if (setup != null) setupActionProvider.overrideWith(() => setup),
        xrayObservatoryReaderProvider.overrideWithValue(
          () async => (ok: false, message: '', rows: ''),
        ),
        profilePortalRowsProvider.overrideWith((ref) async => const []),
        profilePortalGroupsProvider.overrideWith((ref) async => const []),
        portalNoteIndexProvider.overrideWith(
          (ref) async => const PortalNoteIndex.empty(),
        ),
        viewSizeProvider.overrideWithBuild((_, _) => const Size(450, 900)),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.listen(currentProfileIdProvider, (_, _) {});
    container.listen(appSettingProvider, (_, _) {});
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(portalPingXrayInterval: 600));
    container.read(currentProfileIdProvider.notifier).value = 1;
    container.read(portalProfileSlotsProvider.notifier).restore((
      networkProfileId: 1,
      simpleProfileId: 1,
      simpleProfileFormat: SimplePortalFormat.xray,
      simpleProfileVariantId: null,
    ));
    container
        .read(patchClashConfigProvider.notifier)
        .update((s) => s.copyWith(mode: Mode.global));
    // The portal is open: a pick restarts the child, so every switch is
    // visible as a startPortalChild call on the recording setup.
    container.read(runTimeProvider.notifier).value = 1;
    if (initialPick != null) {
      // Before the widget tree exists: the startup sweep can measure and
      // attempt a pick within the first pumps, and a restore target must
      // already be stored by then.
      container.read(portalSelectionProvider.notifier).pickXray(initialPick);
    }
    if (autoSelect) {
      container.read(autoPingProvider.notifier).setAutoSelectEnabled(true);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          locale: Locale('en'),
          child: Scaffold(body: PortalServerList(showFilterStrip: false)),
        ),
      ),
    );
    // No pumpAndSettle here: the real sweep marks its rows busy, and the
    // spinners schedule frames for as long as a batch is held open.
    await settle(tester);
    return container;
  }

  testWidgets(
    'AUTO switches to each newly faster node as its batch arrives, '
    'before the sweep ends, and reports that number to the shade',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      final setup = _RecordingSetup();
      final channel = _FakePortalChannel(tester);
      for (var i = 0; i < 8; i++) {
        channel.delays['node-$i'] = 200;
      }
      channel.delays['node-0'] = 100;
      channel.delays['node-2'] = 10;
      channel.delays['node-6'] = 300;
      channel.delays['node-7'] = 5;
      channel.holdBatch(1); // the second six-and-two batch stays in flight

      final container = await mount(tester, autoSelect: true, setup: setup);
      await pumpUntil(tester, () => channel.measureCalls >= 2);
      expect(channel.measureCalls, 2, reason: 'the sweep must be mid-flight');

      // The owner's rule: the first batch already names Node2 as the fastest
      // eligible node, so the switch must already be done — not deferred to
      // the end of the sweep.
      await pumpUntil(tester, () => setup.documents.isNotEmpty);
      expect(setup.documents, hasLength(1));
      expect(container.read(portalSelectionProvider).xray, 'Node2');
      expect(
        channel.latencyReports,
        contains(('Node2', 10)),
        reason: 'the shade shows the same measurement the dashboard trail holds',
      );
      expect(
        container.read(tcpDelayProvider)['Node2']?.first,
        10,
        reason: 'the shade number and the trail are one measurement',
      );

      await channel.release();
      await settle(tester);
      await pumpUntil(tester, () => setup.documents.length >= 2);
      expect(container.read(portalSelectionProvider).xray, 'Node7');
      expect(
        channel.latencyReports,
        contains(('Node7', 5)),
        reason: 'the last batch switches again to the newly faster node',
      );
      // Let the sweep's detached chain finish before the test ends, or the
      // shared sweep queue freezes and blocks the next test's run.
      await drainSweep(tester, channel, stops: 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a refused pick is attempted when its batch lands and is never retried '
    'within the same run',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      final setup = _RecordingSetup()..failNext = true;
      final channel = _FakePortalChannel(tester);
      for (var i = 0; i < 8; i++) {
        channel.delays['node-$i'] = 200;
      }
      channel.delays['node-0'] = 100;
      channel.delays['node-2'] = 10;
      channel.delays['node-6'] = 300;
      channel.delays['node-7'] = 200;
      channel.holdBatch(1);

      final container = await mount(
        tester,
        autoSelect: true,
        setup: setup,
        initialPick: 'Node0',
      );
      await pumpUntil(tester, () => channel.measureCalls >= 2);

      // The pick happens while the sweep is still running, fails, and the
      // previously confirmed node is restored: two starts, no more.
      await pumpUntil(tester, () => setup.documents.length >= 2);
      expect(setup.documents, hasLength(2));
      expect(container.read(portalSelectionProvider).xray, 'Node0');
      expect(
        channel.latencyReports,
        isEmpty,
        reason: 'a refused node never reports a shade number',
      );

      await channel.release();
      await settle(tester);
      // The rest of the sweep and the final AUTO pass must not retry Node2,
      // and no slower candidate may displace the confirmed Node0.
      expect(setup.documents, hasLength(2));
      expect(container.read(portalSelectionProvider).xray, 'Node0');
      await drainSweep(tester, channel, stops: 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'AUTO off measures without switching mid-sweep; the bolt still selects '
    'at the end',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      final setup = _RecordingSetup();
      final channel = _FakePortalChannel(tester);
      for (var i = 0; i < 8; i++) {
        channel.delays['node-$i'] = 200;
      }
      channel.delays['node-0'] = 100;
      channel.delays['node-2'] = 10;
      channel.delays['node-6'] = 300;
      channel.delays['node-7'] = 300;
      channel.holdBatch(1);

      final container = await mount(tester, autoSelect: false, setup: setup);
      await pumpUntil(tester, () => channel.measureCalls >= 2);
      expect(
        setup.documents,
        isEmpty,
        reason: 'without AUTO a running sweep must not switch servers',
      );
      expect(container.read(portalSelectionProvider).xray, isEmpty);
      await channel.release();
      await settle(tester);

      // The bolt measures and selects on demand even with AUTO off. The
      // sweep's own awaits need pumping (a bare await of a channel-bound
      // future deadlocks in the fake async zone), so the bolt future is
      // driven by pumps, not awaited outright.
      final bolt = container.read(xrayBestAfterPingProvider)();
      await pumpUntil(tester, () => setup.documents.isNotEmpty);
      await settle(tester);
      await bolt;
      await drainSweep(tester, channel, stops: 2);
      expect(container.read(portalSelectionProvider).xray, 'Node2');
      expect(channel.latencyReports, contains(('Node2', 10)));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a mode switch mid-sweep cancels the run: no rows, no picks',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      final setup = _RecordingSetup();
      final channel = _FakePortalChannel(tester);
      channel.delays['node-0'] = 100;
      channel.delays['node-2'] = 10;
      channel.holdBatch(0);

      final container = await mount(tester, autoSelect: true, setup: setup);
      await pumpUntil(tester, () => channel.measureCalls >= 1);
      container
          .read(patchClashConfigProvider.notifier)
          .update((s) => s.copyWith(mode: Mode.rule));
      await settle(tester);
      await channel.release();
      await settle(tester);
      expect(setup.documents, isEmpty);
      expect(container.read(portalSelectionProvider).xray, isEmpty);
      expect(container.read(tcpDelayProvider), isEmpty);
      await drainSweep(tester, channel, stops: 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a bolt sweep that measured no valid row reports the shade failure, '
    'never a silent success with a stale number',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      final setup = _RecordingSetup();
      final channel = _FakePortalChannel(tester);
      // Every batch answers, every row is dead: the sweep returns normally
      // with zero measurements, and that must surface as a failure.
      for (var i = 0; i < 8; i++) {
        channel.delays['node-$i'] = -1;
      }

      final container = await mount(tester, autoSelect: false, setup: setup);
      await pumpUntil(tester, () => channel.stopMeasureCalls >= 1);
      expect(
        channel.testFailedReports,
        isEmpty,
        reason: 'the automatic startup sweep never reports to the shade',
      );

      final bolt = container.read(xrayBestAfterPingProvider)();
      await pumpUntil(tester, () => channel.stopMeasureCalls >= 2);
      await settle(tester);
      await bolt;
      await settle(tester);
      expect(channel.testFailedReports, ['reportXrayTestFailed']);
      expect(
        channel.latencyReports,
        isEmpty,
        reason: 'no number was measured, so none may be reported',
      );
      expect(setup.documents, isEmpty);
      await drainSweep(tester, channel, stops: 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an automatic interval sweep reports the selected node fresh reading '
    'to the shade, through the same channel, with no failure line',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      final setup = _RecordingSetup();
      final channel = _FakePortalChannel(tester);
      for (var i = 0; i < 8; i++) {
        channel.delays['node-$i'] = 200;
      }
      channel.delays['node-0'] = 100;

      final container = await mount(
        tester,
        autoSelect: false,
        setup: setup,
        initialPick: 'Node0',
      );
      await pumpUntil(tester, () => channel.stopMeasureCalls >= 1);
      expect(
        channel.latencyReports,
        isEmpty,
        reason: 'the automatic startup sweep reports nothing',
      );

      // The next automatic round measures the same selected node again: its
      // fresh number must reach the shade, AUTO or not.
      channel.delays['node-0'] = 55;
      await tester.pump(const Duration(seconds: 600));
      await pumpUntil(tester, () => channel.stopMeasureCalls >= 2);
      await settle(tester);
      expect(
        channel.latencyReports,
        contains(('Node0', 55)),
        reason: 'the shade shows the same measurement the dashboard trail holds',
      );
      expect(channel.testFailedReports, isEmpty);
      expect(
        container.read(tcpDelayProvider)['Node0']?.first,
        55,
        reason: 'the shade number and the trail are one measurement',
      );
      await drainSweep(tester, channel, stops: 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an automatic interval sweep with a dead selected row reports no number '
    'and no failure',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      final setup = _RecordingSetup();
      final channel = _FakePortalChannel(tester);
      for (var i = 0; i < 8; i++) {
        channel.delays['node-$i'] = -1;
      }

      await mount(
        tester,
        autoSelect: false,
        setup: setup,
        initialPick: 'Node0',
      );
      await pumpUntil(tester, () => channel.stopMeasureCalls >= 1);
      await tester.pump(const Duration(seconds: 600));
      await pumpUntil(tester, () => channel.stopMeasureCalls >= 2);
      await settle(tester);
      expect(
        channel.latencyReports,
        isEmpty,
        reason: 'a dead row has no number; none may be fabricated',
      );
      expect(
        channel.testFailedReports,
        isEmpty,
        reason: 'an automatic sweep is never a shade failure',
      );
      await drainSweep(tester, channel, stops: 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a mode switch cancels the interval report: nothing reaches the shade',
    timeout: const Timeout(Duration(seconds: 60)),
    (tester) async {
      final setup = _RecordingSetup();
      final channel = _FakePortalChannel(tester);
      for (var i = 0; i < 8; i++) {
        channel.delays['node-$i'] = 200;
      }
      channel.delays['node-0'] = 100;

      final container = await mount(
        tester,
        autoSelect: false,
        setup: setup,
        initialPick: 'Node0',
      );
      await pumpUntil(tester, () => channel.stopMeasureCalls >= 1);
      // The interval's first batch is held open while the mode switches: the
      // cancelled run must not write the pre-switch node's number.
      channel.holdBatch(2);
      await tester.pump(const Duration(seconds: 600));
      await pumpUntil(tester, () => channel.measureCalls >= 3);
      container
          .read(patchClashConfigProvider.notifier)
          .update((s) => s.copyWith(mode: Mode.rule));
      await settle(tester);
      await channel.release();
      await settle(tester);
      expect(channel.latencyReports, isEmpty);
      expect(channel.testFailedReports, isEmpty);
      await drainSweep(tester, channel, stops: 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
