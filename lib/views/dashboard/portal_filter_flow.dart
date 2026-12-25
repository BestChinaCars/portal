import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/outbound.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One traffic event's outcome for the caller.
typedef PortalTrafficOutcome = ({bool moved, Set<String> missing});

/// Only names present in the selected subscription may become filter rows.
/// The core's chain is ordered from the exit toward the rule group, so the
/// reversed chain is walked from the rule end and the outermost subscription
/// group wins over any node with a coincidentally equal name.
///
/// Every movement fact comes from a positive cumulative-counter delta. A
/// seeded or re-delivered counter cannot create a row, a rate or activity.
class PortalFilterFlowLedger {
  /// How long a row stays visible without new bytes.
  static const history = Duration(minutes: 5);

  /// How long after its last movement a row still counts as live.
  static const live = Duration(seconds: 2);

  /// Keep the chain longer than [history] so a known flow can resume from
  /// its next observed pair of totals. Older ids need a connection snapshot.
  static const retention = Duration(minutes: 10);

  /// Shorter bursts can establish movement but cannot yield a stable rate.
  static const rateIntervalMin = Duration(milliseconds: 250);

  final Map<String, _Flow> _flows = {};

  void onRequest(TrackerInfo info, DateTime now) {
    _prune(now);
    _baseline(info, now, snapshot: false);
  }

  /// Refresh counters and sample times without renewing activity. Return
  /// false if the caller should allow another snapshot on the next miss.
  bool seedBaselines(List<TrackerInfo> connections, DateTime now) {
    _prune(now);
    var complete = connections.isNotEmpty;
    for (final info in connections) {
      final existing = _flows[info.id];
      if (existing != null &&
          (info.upload < existing.upload ||
              info.download < existing.download)) {
        complete = false;
        continue;
      }
      _baseline(info, now, snapshot: true);
    }
    // A nonempty reply may still omit an id reported during this request.
    return complete &&
        !_flows.values.any(
          (flow) => flow.chains == null && !flow.sampledAt.isBefore(now),
        );
  }

  void _baseline(TrackerInfo info, DateTime now, {required bool snapshot}) {
    final existing = _flows[info.id];
    if (existing == null) {
      _flows[info.id] = _Flow(
        chains: List.of(info.chains),
        upload: info.upload,
        download: info.download,
        sampledAt: now,
      );
      return;
    }
    if (snapshot) {
      if (now.isAfter(existing.sampledAt)) existing.sampledAt = now;
      existing.needsBaseline = false;
    } else if (existing.chains == null) {
      // Only a fresh snapshot can resolve an unannounced id.
      return;
    }
    existing.upload = math.max(existing.upload, info.upload);
    existing.download = math.max(existing.download, info.download);
    if (info.chains.isNotEmpty) existing.chains = List.of(info.chains);
  }

  void _interrupt() {
    for (final flow in _flows.values) {
      flow.needsBaseline = true;
      flow.bytesPerSecond = 0;
    }
  }

  /// The core only reports changed counters. Silence can mean either idle
  /// traffic or a paused watcher. After a gap, the first total for a known
  /// connection is a baseline only. Expired ids need a connection snapshot.
  PortalTrafficOutcome onTraffic(
    Map<String, RequestTraffic> traffic,
    DateTime now,
  ) {
    _prune(now);
    var moved = false;
    final missing = <String>{};
    for (final entry in traffic.entries) {
      final flow = _flows[entry.key];
      if (flow == null || flow.chains == null) {
        if (entry.value.upload > 0 || entry.value.download > 0) {
          missing.add(entry.key);
          // Keep the observed lower bound while waiting for the snapshot.
          // An older reply must never allow these same bytes to be replayed.
          _flows[entry.key] = _Flow(
            chains: null,
            upload: math.max(flow?.upload ?? 0, entry.value.upload),
            download: math.max(flow?.download ?? 0, entry.value.download),
            sampledAt: now,
          );
        }
        continue;
      }
      flow.bytesPerSecond = 0;
      final up = entry.value.upload - flow.upload;
      final down = entry.value.download - flow.download;
      final bytes = math.max(0, up) + math.max(0, down);
      if (bytes == 0 && (up < 0 || down < 0)) continue;
      final elapsed = now.difference(flow.sampledAt);
      final continuous =
          !flow.needsBaseline && !elapsed.isNegative && elapsed <= live;
      flow.upload = math.max(flow.upload, entry.value.upload);
      flow.download = math.max(flow.download, entry.value.download);
      flow.sampledAt = now;
      flow.needsBaseline = false;
      if (!continuous || bytes == 0) continue;
      moved = true;
      flow.lastMoved = now;
      if (elapsed >= rateIntervalMin) {
        flow.bytesPerSecond =
            (bytes * Duration.microsecondsPerSecond / elapsed.inMicroseconds)
                .round();
      }
    }
    return (moved: moved, missing: missing);
  }

  /// DIRECT owns the upper-left reserved slot, leaving at most seven other
  /// subscription filters in the eight-card network layout. Rows hold for
  /// [history] after their last movement; beyond [live] they keep their slot
  /// at zero speed until they expire.
  List<PortalFilterFlow> visible(
    List<String> subscriptionFilters,
    DateTime now,
  ) {
    _prune(now);
    final names = subscriptionFilters.toSet()
      ..removeWhere(isBuiltinOutboundName);
    final byName = <String, _FlowSum>{};
    for (final flow in _flows.values) {
      final moved = flow.lastMoved;
      final chains = flow.chains;
      if (moved == null || chains == null || now.difference(moved) >= history) {
        continue;
      }
      var name = chains.reversed.where(names.contains).firstOrNull;
      if (name == null) {
        final exit = chains.firstOrNull;
        if (exit == null ||
            !isBuiltinOutboundName(exit) ||
            !exit.trimLeft().toUpperCase().startsWith('DIRECT')) {
          continue;
        }
        name = 'DIRECT';
      }
      final sum = byName.putIfAbsent(name, _FlowSum.new);
      if (sum.lastMoved == null || sum.lastMoved!.isBefore(moved)) {
        sum.lastMoved = moved;
      }
      if (!now.isBefore(moved) && now.difference(moved) < live) {
        sum.bytesPerSecond += flow.bytesPerSecond;
      }
    }
    PortalFilterFlow row(String name, {bool reserved = false}) {
      final sum = byName[name];
      return PortalFilterFlow(
        name: name,
        bytesPerSecond: sum?.bytesPerSecond ?? 0,
        active: (sum?.bytesPerSecond ?? 0) > 0,
        reserved: reserved,
      );
    }

    final ranked = names.where(byName.containsKey).toList()
      ..sort((a, b) {
        final speed = byName[b]!.bytesPerSecond.compareTo(
          byName[a]!.bytesPerSecond,
        );
        if (speed != 0) return speed;
        final recent = byName[b]!.lastMoved!.compareTo(byName[a]!.lastMoved!);
        if (recent != 0) return recent;
        return subscriptionFilters
            .indexOf(a)
            .compareTo(subscriptionFilters.indexOf(b));
      });
    return [
      row('DIRECT', reserved: !byName.containsKey('DIRECT')),
      for (final name in ranked.take(7)) row(name),
    ];
  }

  void clear() => _flows.clear();

  void _prune(DateTime now) {
    _flows.removeWhere(
      (_, flow) => now.difference(flow.sampledAt) >= retention,
    );
  }
}

class PortalFlowNotifier extends Notifier<int> {
  final _ledger = PortalFilterFlowLedger();
  DateTime? _lastSync;
  Object? _pendingSync;

  @override
  int build() {
    // The host can suspend the core watcher even for less than a live tick.
    ref.listen(appVisibleProvider, (_, _) => _interrupt());
    ref.listen(coreStatusProvider, (_, status) {
      if (status != CoreStatus.connected) _interrupt();
    });
    return 0;
  }

  void _interrupt() {
    _pendingSync = null;
    _lastSync = null;
    _ledger._interrupt();
    state++;
  }

  void onRequest(TrackerInfo info, DateTime now) {
    _ledger.onRequest(info, now);
  }

  PortalTrafficOutcome onTraffic(
    Map<String, RequestTraffic> traffic,
    DateTime now,
  ) {
    final outcome = _ledger.onTraffic(traffic, now);
    if (outcome.moved) state++;
    if (outcome.missing.isNotEmpty) unawaited(syncBaselines(now));
    return outcome;
  }

  /// Asks the running core for its connections and seeds conservative
  /// baselines, so connections the event feed never announced can be
  /// attributed from their next real delta. Never invents movement. Called
  /// when the filter circuit comes on screen and when traffic arrives for
  /// unknown ids. Only a usable response starts the five-second throttle.
  Future<void> syncBaselines([DateTime? now]) async {
    final at = now ?? DateTime.now();
    final last = _lastSync;
    if (_pendingSync != null ||
        !ref.read(appVisibleProvider) ||
        ref.read(coreStatusProvider) != CoreStatus.connected ||
        (last != null && at.difference(last) < const Duration(seconds: 5))) {
      return;
    }
    final request = _pendingSync = Object();
    try {
      final connections = await ref.read(coreHandlerProvider).getConnections();
      if (!ref.mounted || _pendingSync != request || connections.isEmpty) {
        return;
      }
      if (_ledger.seedBaselines(connections, at)) _lastSync = at;
    } catch (_) {
      // The next missing id or foreground sync can retry immediately.
    } finally {
      if (_pendingSync == request) _pendingSync = null;
    }
  }

  List<PortalFilterFlow> visible(List<String> names, DateTime now) =>
      _ledger.visible(names, now);

  void clear() {
    _pendingSync = null;
    _lastSync = null;
    if (_ledger._flows.isEmpty) return;
    _ledger.clear();
    state++;
  }
}

final portalFlowProvider = NotifierProvider<PortalFlowNotifier, int>(
  PortalFlowNotifier.new,
);

class PortalFilterFlow {
  const PortalFilterFlow({
    required this.name,
    required this.bytesPerSecond,
    required this.active,
    required this.reserved,
  });
  final String name;
  final int bytesPerSecond;
  final bool active;
  final bool reserved;
}

class _Flow {
  _Flow({
    required this.chains,
    required this.upload,
    required this.download,
    required this.sampledAt,
  });
  List<String>? chains;
  int upload;
  int download;
  DateTime sampledAt;
  bool needsBaseline = false;
  DateTime? lastMoved;
  int bytesPerSecond = 0;
}

class _FlowSum {
  DateTime? lastMoved;
  int bytesPerSecond = 0;
}
