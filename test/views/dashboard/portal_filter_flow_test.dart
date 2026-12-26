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

  test('one event with both directions yields a combined rate, never double', () {
    final ledger = PortalFilterFlowLedger();
    ledger.onRequest(connection('a', ['node', 'Work']), start);
    ledger.onTraffic({'a': (upload: 4096, download: 2048)}, after(1));
    final row = ledger
        .visible(['Work'], after(1))
        .singleWhere((row) => row.name == 'Work');
    // The combined rate is the honest sum of the split rates. A regression
    // that summed the split rates on top of the per-direction bytes would
    // double-count; this pins the exact contract.
    expect(row.uploadBytesPerSecond, 4096);
    expect(row.downloadBytesPerSecond, 2048);
    expect(
      row.bytesPerSecond,
      row.uploadBytesPerSecond + row.downloadBytesPerSecond,
    );
    expect(row.bytesPerSecond, 6144);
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
    'eleven rows include reserved DIRECT and at most ten subscription filters',
    () {
      final ledger = PortalFilterFlowLedger();
      for (var i = 0; i < 12; i++) {
        ledger.onRequest(connection('$i', ['node', 'Group$i']), start);
        ledger.onTraffic({'$i': (upload: i + 1, download: 0)}, after(1));
      }
      final rows = ledger.visible([
        for (var i = 0; i < 12; i++) 'Group$i',
      ], after(1));
      expect(rows.length, 11);
      expect(rows.first.name, 'DIRECT');
      expect(rows.first.reserved, isTrue);
      expect(rows.first.target, PortalFilterTarget.direct);
      expect(rows.skip(1).map((row) => row.name), [
        'Group11',
        'Group10',
        'Group9',
        'Group8',
        'Group7',
        'Group6',
        'Group5',
        'Group4',
        'Group3',
        'Group2',
      ]);
      expect(
        rows.skip(1).every((row) => row.target == PortalFilterTarget.portal),
        isTrue,
      );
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

  group('0.8.01 routing and tooltip contract', () {
    test('filter rows expose split upload and download rates', () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['node', 'Work']), start);
      ledger.onTraffic({'a': (upload: 1024, download: 2048)}, after(1));
      final row = ledger.visible(['Work'], after(1)).last;
      expect(row.name, 'Work');
      expect(row.target, PortalFilterTarget.portal);
      expect(row.uploadBytesPerSecond, 1024);
      expect(row.downloadBytesPerSecond, 2048);
      expect(row.bytesPerSecond, 3072);
      expect(row.active, isTrue);
    });

    test('subscription rows never absorb DIRECT bytes', () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['DIRECT']), start);
      ledger.onRequest(connection('b', ['node', 'Work']), start);
      ledger.onTraffic({'a': (upload: 4096, download: 0)}, after(1));
      ledger.onTraffic({'b': (upload: 1024, download: 512)}, after(1));
      final rows = ledger.visible(['Work'], after(1));
      expect(rows.first.name, 'DIRECT');
      expect(rows.first.uploadBytesPerSecond, 4096);
      expect(rows.first.downloadBytesPerSecond, 0);
      final work = rows[1];
      expect(work.name, 'Work');
      expect(work.uploadBytesPerSecond, 1024);
      expect(work.downloadBytesPerSecond, 512);
    });

    test('the DIRECT switch carries the aggregate while its connections keep '
        'individual speeds', () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['DIRECT']), start);
      ledger.onRequest(connection('b', ['DIRECT']), start);
      ledger.onTraffic({'a': (upload: 1024, download: 0)}, after(1));
      ledger.onTraffic({'b': (upload: 0, download: 2048)}, after(1));
      final direct = ledger.visible(['Work'], after(1)).first;
      expect(direct.name, 'DIRECT');
      expect(direct.target, PortalFilterTarget.direct);
      expect(direct.isDirect, isTrue);
      expect(direct.uploadBytesPerSecond, 1024);
      expect(direct.downloadBytesPerSecond, 2048);
      expect(direct.bytesPerSecond, 3072);
      ledger.seedBaselines([
        connection('a', ['DIRECT']).copyWith(upload: 1024),
        connection('b', ['DIRECT']).copyWith(download: 2048),
      ], after(1));
      final tooltip = ledger.tooltip('DIRECT', ['Work'], after(1))!;
      expect(tooltip.target, PortalFilterTarget.direct);
      expect(tooltip.openConnections, 2);
      expect(tooltip.connections, hasLength(2));
      final byId = {for (final c in tooltip.connections) c.id: c};
      expect(byId['a']!.uploadBytesPerSecond, 1024);
      expect(byId['a']!.downloadBytesPerSecond, 0);
      expect(byId['b']!.uploadBytesPerSecond, 0);
      expect(byId['b']!.downloadBytesPerSecond, 2048);
    });

    test('route country comes from the actual chain, exit node first', () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['DIRECT']), start);
      ledger.onRequest(connection('b', ['DIRECT \u{1F1F7}\u{1F1FA}']), start);
      ledger.onRequest(connection('c', ['node', 'Work']), start);
      ledger.onRequest(
        connection('d', ['\u{1F1FA}\u{1F1F8} LA-01', 'Work']),
        start,
      );
      ledger.onRequest(
        connection('e', [
          '\u{1F1F7}\u{1F1FA} relay',
          '\u{1F1FA}\u{1F1F8} backup',
          'Work',
        ]),
        start,
      );
      ledger.onTraffic({
        'a': (upload: 100, download: 0),
        'b': (upload: 100, download: 0),
        'c': (upload: 100, download: 0),
        'd': (upload: 100, download: 0),
        'e': (upload: 100, download: 0),
      }, after(1));
      ledger.seedBaselines([
        connection('a', ['DIRECT']).copyWith(upload: 100),
        connection('b', ['DIRECT \u{1F1F7}\u{1F1FA}']).copyWith(upload: 100),
        connection('c', ['node', 'Work']).copyWith(upload: 100),
        connection('d', [
          '\u{1F1FA}\u{1F1F8} LA-01',
          'Work',
        ]).copyWith(upload: 100),
        connection('e', [
          '\u{1F1F7}\u{1F1FA} relay',
          '\u{1F1FA}\u{1F1F8} backup',
          'Work',
        ]).copyWith(upload: 100),
      ], after(1));
      final direct = ledger.tooltip('DIRECT', ['Work'], after(1))!;
      expect(
        {for (final c in direct.connections) c.id: c.countryCode},
        {'a': null, 'b': 'RU'},
      );
      final work = ledger.tooltip('Work', ['Work'], after(1))!;
      expect(
        {for (final c in work.connections) c.id: c.countryCode},
        {'c': null, 'd': 'US', 'e': 'RU'},
      );
      // Mixed countries keep the rows neutral.
      expect(ledger.visible(['Work'], after(1)).first.countryCode, isNull);
      expect(ledger.visible(['Work'], after(1)).last.countryCode, isNull);
    });

    test(
      'a row claims a country only when every moved flow shares one flag',
      () {
        final ledger = PortalFilterFlowLedger();
        ledger.onRequest(
          connection('a', ['\u{1F1FA}\u{1F1F8} LA', 'Work']),
          start,
        );
        ledger.onRequest(
          connection('b', ['\u{1F1FA}\u{1F1F8} NY', 'Work']),
          start,
        );
        ledger.onTraffic({'a': (upload: 100, download: 0)}, after(1));
        ledger.onTraffic({'b': (upload: 200, download: 0)}, after(1));
        expect(ledger.visible(['Work'], after(1)).last.countryCode, 'US');
        ledger.onRequest(connection('c', ['node', 'Work']), start);
        ledger.onTraffic({'c': (upload: 300, download: 0)}, after(2));
        expect(ledger.visible(['Work'], after(2)).last.countryCode, isNull);
      },
    );

    test(
      'the DIRECT switch claims a country only when all its flows agree',
      () {
        final ledger = PortalFilterFlowLedger();
        ledger.onRequest(connection('a', ['DIRECT \u{1F1F7}\u{1F1FA}']), start);
        ledger.onRequest(connection('b', ['DIRECT']), start);
        ledger.onTraffic({'a': (upload: 100, download: 0)}, after(1));
        ledger.onTraffic({'b': (upload: 200, download: 0)}, after(1));
        expect(ledger.visible(['Work'], after(1)).first.countryCode, isNull);
        // A fresh pair of samples after the long gap keeps the RU flow in
        // the five-minute window while the neutral flow ages out of it.
        ledger.onTraffic({'a': (upload: 200, download: 0)}, after(298));
        ledger.onTraffic({'a': (upload: 300, download: 0)}, after(299));
        expect(ledger.visible(['Work'], after(302)).first.countryCode, 'RU');
      },
    );

    test('REJECT chains never reach the DIRECT aggregate or tooltip', () {
      for (final chains in [
        ['REJECT'],
        ['Reject-DROP'],
        ['REJECT', 'DIRECT'],
        ['DIRECTORY'],
      ]) {
        final ledger = PortalFilterFlowLedger();
        ledger.onRequest(connection('a', chains), start);
        ledger.onTraffic(total(1024), after(1));
        final direct = ledger.visible(['Work'], after(1)).first;
        expect(direct.reserved, isTrue, reason: chains.toString());
        expect(direct.active, isFalse, reason: chains.toString());
        expect(direct.target, PortalFilterTarget.direct);
        ledger.seedBaselines([
          connection('a', chains).copyWith(upload: 1024),
        ], after(1));
        final tooltip = ledger.tooltip('DIRECT', ['Work'], after(1))!;
        expect(tooltip.openConnections, 0, reason: chains.toString());
        expect(tooltip.connections, isEmpty, reason: chains.toString());
      }
    });

    test('tooltip counts open connections from the snapshot, not historic '
        'requests', () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['node', 'Work']), start);
      ledger.onRequest(connection('b', ['node', 'Work']), start);
      ledger.onRequest(connection('c', ['node', 'Work']), start);
      ledger.onRequest(connection('d', ['node', 'Work']), start);
      ledger.onTraffic({'a': (upload: 512, download: 0)}, after(1));
      ledger.onTraffic({'b': (upload: 1024, download: 0)}, after(1));
      ledger.seedBaselines([
        connection('a', ['node', 'Work']).copyWith(upload: 512),
        connection('c', ['node', 'Work']),
        connection('e', [
          'node',
          'Work',
        ]).copyWith(metadata: const Metadata(host: 'private.example.com')),
      ], after(1));
      final tooltip = ledger.tooltip('Work', ['Work'], after(1))!;
      expect(tooltip.fromSnapshot, isTrue);
      expect(tooltip.openConnections, 3);
      final byId = {for (final c in tooltip.connections) c.id: c};
      expect(byId.keys.toSet(), {'a', 'c', 'e'});
      expect(byId['a']!.uploadBytesPerSecond, 512);
      expect(byId['a']!.active, isTrue);
      expect(byId['c']!.active, isFalse);
      expect(byId['c']!.uploadBytesPerSecond, 0);
      expect(byId['c']!.downloadBytesPerSecond, 0);
      expect(byId['c']!.countryCode, isNull);
      expect(byId['e']!.host, 'private.example.com');
    });

    test(
      'the tooltip caps its list at six while reporting the exact open count',
      () {
        final ledger = PortalFilterFlowLedger();
        for (var i = 0; i < 8; i++) {
          ledger.onRequest(connection('c$i', ['node', 'Work']), start);
          ledger.onTraffic({
            'c$i': (upload: (i + 1) * 100, download: 0),
          }, after(1));
        }
        ledger.seedBaselines([
          for (var i = 0; i < 8; i++)
            connection('c$i', ['node', 'Work']).copyWith(upload: (i + 1) * 100),
        ], after(1));
        final tooltip = ledger.tooltip('Work', ['Work'], after(1))!;
        expect(tooltip.openConnections, 8);
        expect(tooltip.connections, hasLength(6));
        expect(tooltip.connections.map((c) => c.id), [
          'c7',
          'c6',
          'c5',
          'c4',
          'c3',
          'c2',
        ]);
      },
    );

    test('without a snapshot only live event-feed flows are counted', () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['node', 'Work']), start);
      ledger.onRequest(connection('b', ['node', 'Work']), start);
      ledger.onTraffic({'a': (upload: 512, download: 0)}, after(1));
      final early = ledger.tooltip('Work', ['Work'], after(2))!;
      expect(early.fromSnapshot, isFalse);
      expect(early.openConnections, 1);
      expect(early.connections.single.id, 'a');
      ledger.onTraffic({'b': (upload: 1024, download: 0)}, after(2));
      final both = ledger.tooltip('Work', ['Work'], after(2))!;
      expect(both.openConnections, 2);
      // A flow idle past the live window drops out of the safe count.
      final stale = ledger.tooltip('Work', ['Work'], after(3))!;
      expect(stale.openConnections, 1);
      expect(stale.connections.single.id, 'b');
    });

    test('rows expose the open-connection count from the latest snapshot', () {
      final ledger = PortalFilterFlowLedger();
      ledger.onRequest(connection('a', ['node', 'Work']), start);
      ledger.onTraffic({'a': (upload: 512, download: 0)}, after(1));
      ledger.seedBaselines([
        connection('a', ['node', 'Work']).copyWith(upload: 512),
        connection('b', ['node', 'Work']),
        connection('c', ['DIRECT']),
      ], after(1));
      final rows = ledger.visible(['Work'], after(1));
      expect(rows.first.name, 'DIRECT');
      expect(rows.first.openConnections, 1);
      expect(rows[1].name, 'Work');
      expect(rows[1].openConnections, 2);
      expect(rows[1].target, PortalFilterTarget.portal);
      expect(rows.first.target, PortalFilterTarget.direct);
    });

    test(
      'tooltipFor shares a fresh snapshot and forces one when it ages',
      () async {
        final core = _Core();
        final container = ProviderContainer(
          overrides: [coreHandlerProvider.overrideWithValue(core)],
        );
        addTearDown(container.dispose);
        container.read(coreStatusProvider.notifier).value =
            CoreStatus.connected;
        final sink = container.read(portalFlowProvider.notifier);
        sink.onRequest(connection('a', ['node', 'Work']), start);
        sink.onTraffic({'a': (upload: 512, download: 0)}, after(1));
        final first = sink.tooltipFor('Work', ['Work'], now: after(2));
        expect(core.snapshots, hasLength(1));
        // A concurrent open shares the same in-flight snapshot.
        final concurrent = sink.tooltipFor('Work', ['Work'], now: after(2));
        expect(core.snapshots, hasLength(1));
        core.snapshots.single.complete([
          connection('a', ['node', 'Work']).copyWith(upload: 512),
        ]);
        final results = await Future.wait([first, concurrent]);
        expect(
          results.every((t) => t!.fromSnapshot && t.openConnections == 1),
          isTrue,
        );
        // Inside the reuse window no new core call happens.
        final reused = await sink.tooltipFor('Work', ['Work'], now: after(3));
        expect(reused!.fromSnapshot, isTrue);
        expect(core.snapshots, hasLength(1));
        // Beyond the window the tooltip forces exactly one fresh snapshot,
        // even though the background throttle would still hold it back.
        final fresh = sink.tooltipFor('Work', ['Work'], now: after(6));
        expect(core.snapshots, hasLength(2));
        core.snapshots.last.complete([
          connection('a', ['node', 'Work']).copyWith(upload: 1024),
        ]);
        final refreshed = await fresh;
        expect(refreshed!.fromSnapshot, isTrue);
      },
    );

    test('a tooltip on a disconnected core never calls out and stays on event '
        'facts', () async {
      final core = _Core();
      final container = ProviderContainer(
        overrides: [coreHandlerProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(connection('a', ['node', 'Work']), start);
      sink.onTraffic({'a': (upload: 512, download: 0)}, after(1));
      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;
      final tooltip = await sink.tooltipFor('Work', ['Work'], now: after(2));
      expect(core.snapshots, isEmpty);
      expect(tooltip!.fromSnapshot, isFalse);
      expect(tooltip.openConnections, 1);
      expect(tooltip.connections.single.id, 'a');
    });

    test(
      'a named filter whose chain exits DIRECT keeps its own direct card '
      'and feeds the hub aggregate exactly once', () {
        final ledger = PortalFilterFlowLedger();
        ledger.onRequest(connection('a', ['DIRECT', 'Social']), start);
        ledger.onRequest(connection('b', ['DIRECT']), start);
        ledger.onTraffic({'a': (upload: 1024, download: 512)}, after(1));
        ledger.onTraffic({'b': (upload: 256, download: 0)}, after(1));
        final rows = ledger.visible(['Social'], after(1));
        expect(rows.map((row) => row.name), ['DIRECT', 'Social']);
        // The hub aggregate carries named + anonymous DIRECT bytes, once each.
        final hub = rows.first;
        expect(hub.target, PortalFilterTarget.direct);
        expect(hub.reserved, isFalse);
        expect(hub.uploadBytesPerSecond, 1280);
        expect(hub.downloadBytesPerSecond, 512);
        expect(hub.bytesPerSecond, 1792);
        // The named card keeps its own identity, rates and direct target.
        final social = rows[1];
        expect(social.target, PortalFilterTarget.direct);
        expect(social.isDirect, isTrue);
        expect(social.uploadBytesPerSecond, 1024);
        expect(social.downloadBytesPerSecond, 512);
        expect(social.bytesPerSecond, 1536);
        // No portal row absorbed any of it: no extra global double count.
        expect(
          rows.where((row) => row.target == PortalFilterTarget.portal),
          isEmpty,
        );
      },
    );

    test(
      'mixed direct and portal traffic under one named filter splits '
      'honestly into two rows', () {
        final ledger = PortalFilterFlowLedger();
        ledger.onRequest(connection('a', ['DIRECT', 'Social']), start);
        ledger.onRequest(connection('b', ['node', 'Social']), start);
        ledger.onTraffic({'a': (upload: 1024, download: 0)}, after(1));
        ledger.onTraffic({'b': (upload: 2048, download: 0)}, after(1));
        final rows = ledger.visible(['Social'], after(1));
        expect(rows.map((row) => row.name), ['DIRECT', 'Social', 'Social']);
        final byTarget = {
          for (final row in rows.skip(1)) row.target: row,
        };
        expect(
          byTarget.keys.toSet(),
          {PortalFilterTarget.direct, PortalFilterTarget.portal},
        );
        expect(byTarget[PortalFilterTarget.direct]!.bytesPerSecond, 1024);
        expect(byTarget[PortalFilterTarget.portal]!.bytesPerSecond, 2048);
        // The hub aggregate counts only the direct side, exactly once.
        expect(rows.first.bytesPerSecond, 1024);
      },
    );

    test(
      'named REJECT chains never become direct cards or hub bytes',
      () {
        final ledger = PortalFilterFlowLedger();
        ledger.onRequest(connection('a', ['REJECT', 'Social']), start);
        ledger.onRequest(connection('b', ['DIRECT']), start);
        ledger.onTraffic({'a': (upload: 1024, download: 0)}, after(1));
        final rows = ledger.visible(['Social'], after(1));
        expect(rows.first.reserved, isTrue);
        expect(rows.first.bytesPerSecond, 0);
        expect(
          rows.where(
            (row) =>
                row.target == PortalFilterTarget.direct && row.name != 'DIRECT',
          ),
          isEmpty,
        );
      },
    );

    test(
      'a split named filter opens independent tooltips per target',
      () {
        final ledger = PortalFilterFlowLedger();
        ledger.onRequest(connection('a', ['DIRECT', 'Social']), start);
        ledger.onRequest(connection('b', ['node', 'Social']), start);
        ledger.onRequest(connection('c', ['DIRECT']), start);
        ledger.onTraffic({'a': (upload: 1024, download: 0)}, after(1));
        ledger.onTraffic({'b': (upload: 2048, download: 0)}, after(1));
        ledger.seedBaselines([
          connection('a', ['DIRECT', 'Social']).copyWith(upload: 1024),
          connection('b', ['node', 'Social']).copyWith(upload: 2048),
          connection('c', ['DIRECT']),
        ], after(1));
        final directTip = ledger.tooltip(
          'Social',
          ['Social'],
          after(1),
          target: PortalFilterTarget.direct,
        )!;
        expect(directTip.target, PortalFilterTarget.direct);
        expect(directTip.openConnections, 1);
        expect(directTip.connections.single.id, 'a');
        final portalTip = ledger.tooltip('Social', ['Social'], after(1))!;
        expect(portalTip.target, PortalFilterTarget.portal);
        expect(portalTip.openConnections, 1);
        expect(portalTip.connections.single.id, 'b');
        // The DIRECT aggregate matches every real DIRECT exit, named or not.
        final hubTip = ledger.tooltip('DIRECT', ['Social'], after(1))!;
        expect(hubTip.openConnections, 2);
        expect({for (final c in hubTip.connections) c.id}, {'a', 'c'});
      },
    );

    test(
      'a visibility toggle drops the stale snapshot for the next tooltip',
      () async {
        final core = _Core();
        final container = ProviderContainer(
          overrides: [coreHandlerProvider.overrideWithValue(core)],
        );
        addTearDown(container.dispose);
        container.read(coreStatusProvider.notifier).value =
            CoreStatus.connected;
        final sink = container.read(portalFlowProvider.notifier);
        sink.onRequest(connection('a', ['node', 'Work']), start);
        sink.onTraffic({'a': (upload: 512, download: 0)}, after(1));
        final first = sink.syncBaselines(after(2));
        core.snapshots.single.complete([
          connection('a', ['node', 'Work']).copyWith(upload: 512),
        ]);
        await first;
        final before = await sink.tooltipFor('Work', ['Work'], now: after(2));
        expect(before!.openConnections, 1);
        expect(core.snapshots, hasLength(1));
        container.read(appVisibleProvider.notifier).value = false;
        container.read(appVisibleProvider.notifier).value = true;
        final pending = sink.tooltipFor('Work', ['Work'], now: after(4));
        expect(core.snapshots, hasLength(2));
        core.snapshots.last.complete([
          connection('b', ['node', 'Work']),
        ]);
        final afterToggle = await pending;
        expect(afterToggle!.fromSnapshot, isTrue);
        expect(afterToggle.openConnections, 1);
        expect(afterToggle.connections.single.id, 'b');
      },
    );
  });
}
