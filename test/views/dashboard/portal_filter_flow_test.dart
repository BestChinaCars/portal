import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Core extends Fake implements CoreController {
  final snapshots = <Completer<List<TrackerInfo>>>[];

  @override
  Future<List<TrackerInfo>> getConnections() {
    final request = Completer<List<TrackerInfo>>();
    snapshots.add(request);
    return request.future;
  }
}

TrackerInfo connection(String id, List<String> chains) => TrackerInfo(
  id: id,
  start: DateTime.utc(2026, 12, 26),
  metadata: const Metadata(),
  chains: chains,
  rule: 'MATCH',
  rulePayload: '',
);

void main() {
  final start = DateTime.utc(2026, 12, 26);
  DateTime after(int seconds) => start.add(Duration(seconds: seconds));
  const backlog = 64 * 1024 * 1024;
  final work = connection('a', ['node', 'Work']);
  Map<String, RequestTraffic> total(int bytes) => {
    'a': (upload: bytes, download: 0),
  };

  test('only subscription chain names with byte movement become filters', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(connection('a', ['Server', 'Auto', 'Social']), start);
    ledger.onRequest(connection('b', ['DIRECT']), start);
    ledger.onRequest(connection('c', ['Server', 'Video']), start);
    expect(
      ledger.visible(['Social', 'Work'], after(1)).map((row) => row.name),
      ['DIRECT'],
    );
    ledger.onTraffic({
      'a': (upload: 1024, download: 2048),
      'b': (upload: 512, download: 0),
      'c': (upload: 900, download: 0),
    }, after(1));
    final rows = ledger.visible(['Social', 'Work'], after(1));
    expect(rows.map((row) => row.name), ['DIRECT', 'Social']);
    expect(rows.last.bytesPerSecond, 3072);
    expect(rows.last.active, isTrue);
  });

  test(
    'five-minute activity window expires without new bytes; no fake motion',
    () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['node', 'Work']), start);
      ledger.onTraffic({'a': (upload: 0, download: 4096)}, after(1));
      expect(ledger.visible(['Work'], after(2))[1].active, isTrue);
      expect(ledger.visible(['Work'], after(4))[1].active, isFalse);
      expect(ledger.visible(['Work'], after(4))[1].bytesPerSecond, 0);
      expect(ledger.visible(['Work'], after(302)).map((row) => row.name), [
        'DIRECT',
      ]);
    },
  );

  test(
    'eight slots include reserved DIRECT and at most seven actual filters',
    () {
      final ledger = PortalFilterFlowLedger();
      for (var i = 0; i < 12; i++) {
        ledger.onRequest(connection('$i', ['node', 'Group$i']), start);
        ledger.onTraffic({'$i': (upload: i + 1, download: 0)}, after(1));
      }
      final rows = ledger.visible([
        for (var i = 0; i < 12; i++) 'Group$i',
      ], after(1));
      expect(rows.length, 8);
      expect(rows.first.name, 'DIRECT');
      expect(rows.first.reserved, isTrue);
      expect(rows.skip(1).map((row) => row.name), [
        'Group11',
        'Group10',
        'Group9',
        'Group8',
        'Group7',
        'Group6',
        'Group5',
      ]);
    },
  );

  test(
    'event sink exposes real filter movement and clears it on a profile change',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(connection('a', ['node', 'Panel Filter']), start);
      sink.onTraffic({'a': (upload: 2048, download: 0)}, after(1));
      expect(container.read(portalFlowProvider), greaterThan(0));
      expect(
        sink.visible(['Panel Filter'], after(1)).last.name,
        'Panel Filter',
      );
      sink.clear();
      expect(sink.visible(['Panel Filter'], after(1)).map((row) => row.name), [
        'DIRECT',
      ]);
    },
  );

  test(
    'ignores repeated or decreasing cumulative counters and resets between profiles',
    () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['DIRECT']), start);
      ledger.onTraffic({'a': (upload: 500, download: 0)}, after(1));
      ledger.onTraffic({'a': (upload: 500, download: 0)}, after(2));
      expect(ledger.visible([], after(2)).first.bytesPerSecond, 0);
      ledger.onTraffic({'a': (upload: 100, download: 0)}, after(3));
      expect(ledger.visible([], after(3)).first.bytesPerSecond, 0);
      ledger.clear();
      expect(ledger.visible([], after(3)).first.reserved, isTrue);
    },
  );

  test('a counter returning to its high-water mark cannot replay bytes', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(work, start);
    ledger.onTraffic(total(500), after(1));
    expect(ledger.onTraffic(total(100), after(2)).moved, isFalse);
    expect(ledger.onTraffic(total(500), after(3)).moved, isFalse);
    expect(ledger.visible(['Work'], after(3)).last.active, isFalse);
    expect(ledger.visible(['Work'], after(301)).single.reserved, isTrue);
  });

  test('a stale lower counter cannot establish a fresh sampling time', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(work, start);
    ledger.onTraffic(total(500), after(1));
    ledger.onTraffic(total(100), after(400));
    expect(ledger.onTraffic(total(backlog), after(401)).moved, isFalse);
    ledger.onTraffic(total(backlog + 1024), after(402));
    expect(ledger.visible(['Work'], after(402)).last.bytesPerSecond, 1024);
  });

  test('upload and download keep independent high-water marks', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(work, start);
    ledger.onTraffic({'a': (upload: 500, download: 500)}, after(1));
    ledger.onTraffic({'a': (upload: 100, download: 600)}, after(2));
    expect(ledger.visible(['Work'], after(2)).last.bytesPerSecond, 100);
    ledger.onTraffic({'a': (upload: 501, download: 100)}, after(3));
    expect(ledger.visible(['Work'], after(3)).last.bytesPerSecond, 1);
    ledger.onTraffic({'a': (upload: 501, download: 610)}, after(4));
    expect(ledger.visible(['Work'], after(4)).last.bytesPerSecond, 10);
  });

  test('traffic alone cannot revive a watermark after fifteen minutes', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(work, start);
    ledger.onTraffic(total(1024), after(1));
    final first = ledger.onTraffic(total(backlog), after(901));
    expect(first.moved, isFalse);
    expect(first.missing, {'a'});
    expect(ledger.visible(['Work'], after(901)).single.reserved, isTrue);
    expect(ledger.onTraffic(total(backlog + 1), after(902)).missing, {'a'});
    ledger.seedBaselines([work.copyWith(upload: backlog + 1)], after(902));
    expect(ledger.visible(['Work'], after(902)).single.reserved, isTrue);
    ledger.onTraffic(total(backlog + 1025), after(903));
    expect(ledger.visible(['Work'], after(903)).last.bytesPerSecond, 1024);
  });

  test(
    'a minute of unobserved bytes cannot inflate the rate or renew a row',
    () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(work, start);
      ledger.onTraffic(total(1024), after(1));
      final first = ledger.onTraffic(total(61 * 1024), after(61));
      expect(first.moved, isFalse);
      final row = ledger.visible(['Work'], after(61)).last;
      expect(row.name, 'Work');
      expect(row.bytesPerSecond, 0);
      expect(row.active, isFalse);
      expect(ledger.visible(['Work'], after(301)).single.reserved, isTrue);
    },
  );

  test('the first total after eight idle minutes only restores a baseline', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(work, start);
    ledger.onTraffic(total(1024), after(1));
    ledger.visible(['Work'], after(481));
    final first = ledger.onTraffic(total(backlog), after(482));
    expect(first.moved, isFalse);
    expect(ledger.visible(['Work'], after(482)).single.reserved, isTrue);
    final next = after(483).add(const Duration(milliseconds: 500));
    expect(ledger.onTraffic(total(backlog + 1536), next).moved, isTrue);
    expect(ledger.visible(['Work'], next).last.bytesPerSecond, 1024);
  });

  test(
    'a recent snapshot replaces an old sample time without adding activity',
    () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(work, start);
      ledger.onTraffic(total(1024), after(1));
      ledger.seedBaselines([work.copyWith(upload: backlog)], after(600));
      expect(ledger.visible(['Work'], after(600)).single.reserved, isTrue);
      expect(ledger.onTraffic(total(backlog + 1024), after(601)).moved, isTrue);
      expect(ledger.visible(['Work'], after(601)).last.bytesPerSecond, 1024);
    },
  );

  test('a burst shorter than the sampling floor has no invented rate', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(connection('a', ['node', 'Work']), start);
    ledger.onTraffic({'a': (upload: 4096, download: 0)}, after(1));
    final now = after(1).add(const Duration(milliseconds: 10));
    ledger.onTraffic({'a': (upload: 8192, download: 0)}, now);
    final rows = ledger.visible(['Work'], now);
    expect(rows.last.name, 'Work');
    expect(rows.last.bytesPerSecond, 0);
    expect(rows.last.active, isFalse);
    final next = now.add(const Duration(milliseconds: 500));
    ledger.onTraffic(total(9216), next);
    expect(ledger.visible(['Work'], next).last.bytesPerSecond, 2048);
  });

  test('a re-delivered request event cannot double-count bytes', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(connection('a', ['node', 'Work']), start);
    ledger.onTraffic({'a': (upload: 2048, download: 0)}, after(1));
    // The core may re-send the request with stale default counters.
    ledger.onRequest(connection('a', ['node', 'Work']), after(2));
    ledger.onTraffic({'a': (upload: 3072, download: 0)}, after(3));
    final rows = ledger.visible(['Work'], after(3));
    // Only the 1024 bytes after the watermark count, measured over the real
    // two-second window since the previous traffic sample.
    expect(rows.last.bytesPerSecond, 512);
  });

  test('a snapshot baseline seeds counters without fabricating movement', () {
    final ledger = PortalFilterFlowLedger();
    final seeded = connection('a', ['node', 'Work']).copyWith(upload: 4096);
    ledger.seedBaselines([seeded], after(1));
    expect(ledger.visible(['Work'], after(1)).map((row) => row.name), [
      'DIRECT',
    ]);
    final result = ledger.onTraffic({
      'a': (upload: 5120, download: 0),
    }, after(2));
    expect(result.moved, isTrue);
    expect(ledger.visible(['Work'], after(2)).last.bytesPerSecond, 1024);
  });

  test(
    'bytes for a connection with no known request are reported for a snapshot sync',
    () {
      final ledger = PortalFilterFlowLedger();
      final result = ledger.onTraffic({
        'ghost': (upload: 512, download: 0),
      }, after(1));
      expect(result.moved, isFalse);
      expect(result.missing, {'ghost'});
      expect(ledger.visible(['Work'], after(1)).map((row) => row.name), [
        'DIRECT',
      ]);
    },
  );

  test(
    'a pruned connection returns through a snapshot baseline, never old counters',
    () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['node', 'Work']), start);
      ledger.onTraffic({'a': (upload: 1024, download: 0)}, after(1));
      // Idle past the retention horizon: the ledger drops the flow.
      final lateNow = after(1).add(const Duration(minutes: 11));
      expect(ledger.visible(['Work'], lateNow).map((row) => row.name), [
        'DIRECT',
      ]);
      final first = ledger.onTraffic({
        'a': (upload: 2048, download: 0),
      }, lateNow.add(const Duration(seconds: 1)));
      expect(first.missing, {'a'});
      expect(first.moved, isFalse);
      // The snapshot answers with the connection and its current counters.
      final snapshotted = connection('a', [
        'node',
        'Work',
      ]).copyWith(upload: 2048);
      ledger.seedBaselines([
        snapshotted,
      ], lateNow.add(const Duration(seconds: 1)));
      final second = ledger.onTraffic({
        'a': (upload: 3072, download: 0),
      }, lateNow.add(const Duration(seconds: 2)));
      expect(second.moved, isTrue);
      final rows = ledger.visible([
        'Work',
      ], lateNow.add(const Duration(seconds: 2)));
      expect(rows.map((row) => row.name), ['DIRECT', 'Work']);
      expect(rows.last.bytesPerSecond, 1024);
    },
  );

  test('rejects and non-exit DIRECT labels cannot light up DIRECT', () {
    for (final chains in [
      ['REJECT'],
      ['Reject-DROP'],
      ['REJECT', 'DIRECT'],
      ['node', 'DIRECT'],
      ['DIRECTORY'],
    ]) {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', chains), start);
      ledger.onTraffic(total(1024), after(1));
      final direct = ledger.visible(['Work'], after(1)).single;
      expect(direct.reserved, isTrue, reason: chains.toString());
      expect(direct.active, isFalse);
      expect(direct.bytesPerSecond, 0);
    }
  });

  test('decorated direct exits count as DIRECT movement', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(connection('a', ['DIRECT \u{1F1F7}\u{1F1FA}']), start);
    ledger.onTraffic({'a': (upload: 1024, download: 0)}, after(1));
    final rows = ledger.visible(['Work'], after(1));
    expect(rows.first.name, 'DIRECT');
    expect(rows.first.reserved, isFalse);
  });

  test(
    'a node sharing a filter name loses to the group the connection entered',
    () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['Exit', 'Work']), start);
      ledger.onTraffic({'a': (upload: 1024, download: 0)}, after(1));
      final rows = ledger.visible(['Work', 'Exit'], after(1));
      expect(rows.map((row) => row.name), ['DIRECT', 'Work']);
    },
  );

  test('the sink rebuilds on movement, not on repeated counters', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Work']), start);
    final before = container.read(portalFlowProvider);
    sink.onTraffic({'a': (upload: 500, download: 0)}, after(1));
    expect(container.read(portalFlowProvider), greaterThan(before));
    final afterMove = container.read(portalFlowProvider);
    sink.onTraffic({'a': (upload: 500, download: 0)}, after(2));
    expect(container.read(portalFlowProvider), afterMove);
  });

  test(
    'the sink sync asks a disconnected core for baselines without inventing rows',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sink = container.read(portalFlowProvider.notifier);
      await sink.syncBaselines(start);
      expect(container.read(portalFlowProvider), 0);
      expect(sink.visible(['Work'], start).map((row) => row.name), ['DIRECT']);
    },
  );

  group('foreground snapshots', () {
    late _Core core;
    late ProviderContainer container;
    late PortalFlowNotifier sink;

    setUp(() {
      core = _Core();
      container = ProviderContainer(
        overrides: [coreHandlerProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(work, start);
      sink.onTraffic(total(1024), after(1));
    });

    for (final failure in ['disconnected', 'error', 'empty']) {
      test(
        '$failure cannot throttle recovery or turn backlog into movement',
        () async {
          if (failure == 'disconnected') {
            container.read(coreStatusProvider.notifier).value =
                CoreStatus.disconnected;
          }
          final attempt = sink.syncBaselines(after(400));
          if (failure == 'error') {
            core.snapshots.single.completeError(StateError('offline'));
          }
          if (failure == 'empty') core.snapshots.single.complete([]);
          await attempt;
          container.read(coreStatusProvider.notifier).value =
              CoreStatus.connected;
          final first = sink.onTraffic(total(backlog), after(401));
          final retry = sink.syncBaselines(after(401));
          expect(core.snapshots.length, failure == 'disconnected' ? 1 : 2);
          expect(first.moved, isFalse);
          expect(sink.visible(['Work'], after(401)).single.reserved, isTrue);
          core.snapshots.last.complete([work.copyWith(upload: backlog)]);
          await retry;
          sink.onTraffic(total(backlog + 1024), after(402));
          expect(sink.visible(['Work'], after(402)).last.bytesPerSecond, 1024);
        },
      );
    }

    test(
      'an empty answer allows the next unknown event to retry immediately',
      () async {
        final attempt = sink.syncBaselines(after(900));
        core.snapshots.single.complete([]);
        await attempt;
        final first = sink.onTraffic(total(backlog), after(901));
        expect(core.snapshots, hasLength(2));
        expect(first.missing, {'a'});
        core.snapshots.last.complete([work.copyWith(upload: backlog)]);
        await Future<void>.delayed(Duration.zero);
        sink.onTraffic(total(backlog + 1024), after(902));
        expect(sink.visible(['Work'], after(902)).last.bytesPerSecond, 1024);
      },
    );

    test(
      'a late snapshot cannot overwrite the first fresh pair of events',
      () async {
        final pending = sink.syncBaselines(after(400));
        expect(sink.onTraffic(total(backlog), after(401)).moved, isFalse);
        expect(sink.visible(['Work'], after(401)).single.reserved, isTrue);
        sink.onTraffic(total(backlog + 1024), after(402));
        core.snapshots.single.complete([work.copyWith(upload: backlog - 1)]);
        await pending;
        expect(sink.visible(['Work'], after(402)).last.bytesPerSecond, 1024);
        sink.onTraffic(total(backlog + 3072), after(403));
        expect(sink.visible(['Work'], after(403)).last.bytesPerSecond, 2048);
      },
    );

    for (final (kind, snapshot) in [
      ('stale', work.copyWith(upload: 1024)),
      ('unrelated', connection('b', ['Work'])),
    ]) {
      test(
        'a $kind snapshot cannot revive an expired id or block retry',
        () async {
          final pending = sink.syncBaselines(after(900));
          expect(sink.onTraffic(total(backlog), after(901)).missing, {'a'});
          core.snapshots.single.complete([snapshot]);
          await pending;
          final repeated = sink.onTraffic(total(backlog), after(902));
          expect(repeated.moved, isFalse);
          expect(repeated.missing, {'a'});
          expect(sink.visible(['Work'], after(902)).single.reserved, isTrue);
          expect(core.snapshots, hasLength(2));
          core.snapshots.last.complete([work.copyWith(upload: backlog)]);
          await Future<void>.delayed(Duration.zero);
          sink.onTraffic(total(backlog + 1024), after(903));
          expect(sink.visible(['Work'], after(903)).last.bytesPerSecond, 1024);
        },
      );
    }

    test('a known interruption invalidates even a short sample', () {
      container.read(appVisibleProvider.notifier).value = false;
      container.read(appVisibleProvider.notifier).value = true;
      expect(sink.onTraffic(total(backlog), after(2)).moved, isFalse);
      expect(sink.visible(['Work'], after(2)).last.active, isFalse);
      sink.onTraffic(total(backlog + 1024), after(3));
      expect(sink.visible(['Work'], after(3)).last.bytesPerSecond, 1024);
    });

    test(
      'a previous session cannot seed the next one or block its sync',
      () async {
        final old = sink.syncBaselines(after(1));
        sink.clear();
        final current = sink.syncBaselines(after(2));
        expect(core.snapshots, hasLength(2));
        core.snapshots.last.complete([
          connection('b', ['Work']),
        ]);
        await current;
        core.snapshots.first.complete([work]);
        await old;
        final stale = sink.onTraffic(total(4096), after(3));
        expect(stale.missing, {'a'});
        expect(stale.moved, isFalse);
        sink.onTraffic({'b': (upload: 512, download: 0)}, after(3));
        expect(sink.visible(['Work'], after(3)).last.bytesPerSecond, 512);
      },
    );

    test(
      'concurrent misses share a snapshot and successful syncs are throttled',
      () async {
        final pending = sink.syncBaselines(after(901));
        sink.onTraffic(total(backlog), after(901));
        expect(core.snapshots, hasLength(1));
        core.snapshots.single.complete([work.copyWith(upload: backlog)]);
        await pending;
        await sink.syncBaselines(after(902));
        expect(core.snapshots, hasLength(1));
        sink.onTraffic(total(backlog + 1024), after(902));
        expect(sink.visible(['Work'], after(902)).last.bytesPerSecond, 1024);
      },
    );
  });
}
