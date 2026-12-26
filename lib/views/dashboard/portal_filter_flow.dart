import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/outbound.dart';
import 'package:fl_clash/common/string.dart' show StringExtension;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// One traffic event's outcome for the caller.
typedef PortalTrafficOutcome = ({bool moved, Set<String> missing});

/// Which visual owns a filter row. Subscription groups feed the Portal;
/// a real chain DIRECT exit belongs to the 'Прямо' direct switch. Portal
/// totals must never absorb DIRECT bytes, so consumers filter on [target].
enum PortalFilterTarget { portal, direct }

/// The data layer behind the Corner Rows filter rows and their tooltips.
///
/// Only names present in the selected subscription may become filter rows.
/// The core's chain is ordered from the exit toward the rule group, so the
/// reversed chain is walked from the rule end and the outermost subscription
/// group wins over any node with a coincidentally equal name. The row's
/// routing target comes from the chain's actual exit: chains whose exit is a
/// real DIRECT outbound belong to the 'Прямо' direct switch — a named group
/// keeps its own card there while its bytes are also summed into the switch's
/// aggregate — and every other chain belongs to the Portal. One name whose
/// traffic splits across both exits becomes two honest rows.
///
/// Every movement fact comes from a positive cumulative-counter delta. A
/// seeded or re-delivered counter cannot create a row, a rate or activity.
/// Rates are split into upload and download; route countries come only from
/// a flag emoji the actual chain carries and stay neutral otherwise.
///
/// The latest `getConnections` answer is kept as the authoritative set of
/// open connections so tooltips can count real, currently open connections
/// instead of the historic requests list.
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

  /// How many connections one tooltip lists at most.
  static const tooltipConnectionCap = 6;

  final Map<String, _Flow> _flows = {};
  Map<String, TrackerInfo> _snapshot = {};
  DateTime? _snapshotAt;

  void onRequest(TrackerInfo info, DateTime now) {
    _prune(now);
    _baseline(info, now, snapshot: false);
  }

  /// Refresh counters and sample times without renewing activity. Return
  /// false if the caller should allow another snapshot on the next miss.
  ///
  /// The answer is also stored as the authoritative open-connection set:
  /// an empty answer means zero open connections, not "no data".
  bool seedBaselines(List<TrackerInfo> connections, DateTime now) {
    _prune(now);
    _snapshot = {for (final info in connections) info.id: info};
    _snapshotAt = now;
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
        host: info.metadata.host,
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
    if (info.chains.isNotEmpty) {
      existing.chains = List.of(info.chains);
      existing.countryCode = _countryOf(existing.chains!);
    }
    if (info.metadata.host.isNotEmpty) existing.host = info.metadata.host;
  }

  void _interrupt() {
    // A mode switch or hidden window invalidates the open-connection set:
    // a stale snapshot must never be counted as "still open".
    _snapshot = {};
    _snapshotAt = null;
    for (final flow in _flows.values) {
      flow.needsBaseline = true;
      flow.bytesPerSecond = 0;
      flow.uploadBytesPerSecond = 0;
      flow.downloadBytesPerSecond = 0;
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
      flow.uploadBytesPerSecond = 0;
      flow.downloadBytesPerSecond = 0;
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
        final upRate = up > 0
            ? (up * Duration.microsecondsPerSecond / elapsed.inMicroseconds)
                  .round()
            : 0;
        final downRate = down > 0
            ? (down * Duration.microsecondsPerSecond / elapsed.inMicroseconds)
                  .round()
            : 0;
        flow.uploadBytesPerSecond = upRate;
        flow.downloadBytesPerSecond = downRate;
        flow.bytesPerSecond = upRate + downRate;
      }
    }
    return (moved: moved, missing: missing);
  }

  /// DIRECT's aggregate feeds the single bottom-right card and carries
  /// every byte whose chain really exits DIRECT, whether anonymous or
  /// attributed to a named subscription group. Named DIRECT services become
  /// lines in that card; ordinary rows retain their ten-name data cap. A
  /// named row's [PortalFilterFlow.target] comes from its actual exit: DIRECT
  /// bytes stay inside the aggregate while ordinary bytes enter the Portal.
  /// One name whose traffic splits across both exits has one row per target.
  /// Rows hold for [history] after their last movement; beyond [live] they
  /// keep their slot at zero speed until they expire. Every row carries
  /// split rates, its routing target, the agreed route country (neutral
  /// when flows disagree) and the open connection count from the latest
  /// real snapshot.
  List<PortalFilterFlow> visible(
    List<String> subscriptionFilters,
    DateTime now,
  ) {
    _prune(now);
    final names = subscriptionFilters.toSet()
      ..removeWhere(isBuiltinOutboundName);
    final byKey = <(String, PortalFilterTarget), _FlowSum>{};
    final codes = <(String, PortalFilterTarget), Set<String?>>{};
    final direct = _FlowSum();
    final directCodes = <String?>{};
    void add(_FlowSum sum, Set<String?> codeSet, _Flow flow, DateTime moved) {
      if (sum.lastMoved == null || sum.lastMoved!.isBefore(moved)) {
        sum.lastMoved = moved;
      }
      if (!now.isBefore(moved) && now.difference(moved) < live) {
        sum.uploadBytesPerSecond += flow.uploadBytesPerSecond;
        sum.downloadBytesPerSecond += flow.downloadBytesPerSecond;
        sum.bytesPerSecond += flow.bytesPerSecond;
      }
      codeSet.add(flow.countryCode);
    }

    for (final flow in _flows.values) {
      final moved = flow.lastMoved;
      final chains = flow.chains;
      if (moved == null || chains == null || now.difference(moved) >= history) {
        continue;
      }
      final directExit = _isDirectExit(chains);
      // Every real DIRECT exit joins the aggregate, named or not.
      if (directExit) add(direct, directCodes, flow, moved);
      final name = chains.reversed.where(names.contains).firstOrNull;
      if (name == null) continue;
      final key = (
        name,
        directExit ? PortalFilterTarget.direct : PortalFilterTarget.portal,
      );
      add(
        byKey.putIfAbsent(key, _FlowSum.new),
        codes.putIfAbsent(key, () => <String?>{}),
        flow,
        moved,
      );
    }
    // Open-connection counts come from the latest real snapshot only; a
    // connection the snapshot reports is open even when it is idle.
    final open = <(String, PortalFilterTarget), int>{};
    for (final info in _snapshot.values) {
      final chains = info.chains;
      final directExit = _isDirectExit(chains);
      if (directExit) {
        const key = ('DIRECT', PortalFilterTarget.direct);
        open[key] = (open[key] ?? 0) + 1;
      }
      final name = chains.reversed.where(names.contains).firstOrNull;
      if (name == null) continue;
      final key = (
        name,
        directExit ? PortalFilterTarget.direct : PortalFilterTarget.portal,
      );
      open[key] = (open[key] ?? 0) + 1;
    }
    PortalFilterFlow row(
      String name,
      PortalFilterTarget target, {
      required _FlowSum? sum,
      required Set<String?>? codeSet,
      bool reserved = false,
    }) {
      return PortalFilterFlow(
        name: name,
        bytesPerSecond: sum?.bytesPerSecond ?? 0,
        uploadBytesPerSecond: sum?.uploadBytesPerSecond ?? 0,
        downloadBytesPerSecond: sum?.downloadBytesPerSecond ?? 0,
        active: (sum?.bytesPerSecond ?? 0) > 0,
        reserved: reserved,
        target: target,
        countryCode: codeSet != null && codeSet.length == 1
            ? codeSet.single
            : null,
        openConnections: open[(name, target)] ?? 0,
      );
    }

    final ranked = byKey.keys.toList()
      ..sort((a, b) {
        final speed = byKey[b]!.bytesPerSecond.compareTo(
          byKey[a]!.bytesPerSecond,
        );
        if (speed != 0) return speed;
        final recent = byKey[b]!.lastMoved!.compareTo(byKey[a]!.lastMoved!);
        if (recent != 0) return recent;
        final index = subscriptionFilters
            .indexOf(a.$1)
            .compareTo(subscriptionFilters.indexOf(b.$1));
        if (index != 0) return index;
        return a.$2.index.compareTo(b.$2.index);
      });
    final portalKeys = ranked
        .where((key) => key.$2 == PortalFilterTarget.portal)
        .take(10)
        .toSet();
    return [
      row(
        'DIRECT',
        PortalFilterTarget.direct,
        sum: direct,
        codeSet: directCodes,
        reserved: direct.lastMoved == null,
      ),
      for (final (name, target) in ranked)
        if (target == PortalFilterTarget.direct ||
            portalKeys.contains((name, target)))
          row(
            name,
            target,
            sum: byKey[(name, target)],
            codeSet: codes[(name, target)],
          ),
    ];
  }

  /// The on-demand tooltip contract for one filter row: the split aggregate
  /// the row currently shows, plus up to [tooltipConnectionCap] actually
  /// open connections, fastest first. [subscriptionFilters] must be the
  /// same list the row came from so a node sharing a group name cannot win.
  /// [target] selects which of a split name's cards is asked about (rows
  /// carry it in [PortalFilterFlow.target]); it defaults to portal, and the
  /// DIRECT name always means the direct aggregate.
  ///
  /// Connection counts are safe: they come from the latest real
  /// `getConnections` snapshot, never from the historic requests list.
  /// Without any snapshot the ledger falls back to flows the event feed saw
  /// move inside [live] — those are provably open — and reports it via
  /// [PortalFilterTooltip.fromSnapshot]. Returns null only when [name] is
  /// neither DIRECT nor a selected subscription filter.
  PortalFilterTooltip? tooltip(
    String name,
    List<String> subscriptionFilters,
    DateTime now, {
    PortalFilterTarget? target,
  }) {
    _prune(now);
    final names = subscriptionFilters.toSet()
      ..removeWhere(isBuiltinOutboundName);
    final isDirect = name == 'DIRECT'
        ? true
        : target == PortalFilterTarget.direct;
    if (!isDirect && !names.contains(name)) return null;

    bool matches(List<String>? chains) {
      if (chains == null) return false;
      final directExit = _isDirectExit(chains);
      // The DIRECT name matches every real DIRECT exit, named or not: its
      // aggregate is exactly what the DIRECT card displays.
      if (name == 'DIRECT') return directExit;
      // Same resolution the rows use: the outermost subscription group wins,
      // and the actual exit decides which of the name's cards owns the flow.
      if (chains.reversed.where(names.contains).firstOrNull != name) {
        return false;
      }
      return isDirect ? directExit : !directExit;
    }

    final liveById = <String, _Flow>{};
    for (final entry in _flows.entries) {
      final flow = entry.value;
      final moved = flow.lastMoved;
      if (flow.chains == null ||
          moved == null ||
          now.isBefore(moved) ||
          now.difference(moved) >= live ||
          !matches(flow.chains)) {
        continue;
      }
      liveById[entry.key] = flow;
    }

    final snapshot = _snapshotAt == null ? null : _snapshot;
    if (snapshot != null) {
      var openConnections = 0;
      final connections = <PortalConnectionFlow>[];
      for (final info in snapshot.values) {
        if (!matches(info.chains)) continue;
        openConnections++;
        final flow = liveById[info.id];
        connections.add(
          PortalConnectionFlow(
            id: info.id,
            uploadBytesPerSecond: flow?.uploadBytesPerSecond ?? 0,
            downloadBytesPerSecond: flow?.downloadBytesPerSecond ?? 0,
            active: flow != null,
            host: flow?.host ?? info.metadata.host,
            countryCode: flow?.countryCode ?? _countryOf(info.chains),
          ),
        );
      }
      _sortConnections(connections);
      return _tooltip(
        name: name,
        isDirect: isDirect,
        live: liveById,
        connections: connections.take(tooltipConnectionCap).toList(),
        openConnections: openConnections,
        fromSnapshot: true,
      );
    }
    final connections = [
      for (final entry in liveById.entries)
        PortalConnectionFlow(
          id: entry.key,
          uploadBytesPerSecond: entry.value.uploadBytesPerSecond,
          downloadBytesPerSecond: entry.value.downloadBytesPerSecond,
          active: true,
          host: entry.value.host,
          countryCode: entry.value.countryCode,
        ),
    ];
    _sortConnections(connections);
    return _tooltip(
      name: name,
      isDirect: isDirect,
      live: liveById,
      connections: connections.take(tooltipConnectionCap).toList(),
      openConnections: liveById.length,
      fromSnapshot: false,
    );
  }

  PortalFilterTooltip _tooltip({
    required String name,
    required bool isDirect,
    required Map<String, _Flow> live,
    required List<PortalConnectionFlow> connections,
    required int openConnections,
    required bool fromSnapshot,
  }) {
    var up = 0;
    var down = 0;
    var bytes = 0;
    final codes = <String?>{};
    for (final flow in live.values) {
      up += flow.uploadBytesPerSecond;
      down += flow.downloadBytesPerSecond;
      bytes += flow.bytesPerSecond;
      codes.add(flow.countryCode);
    }
    return PortalFilterTooltip(
      name: name,
      target: isDirect ? PortalFilterTarget.direct : PortalFilterTarget.portal,
      uploadBytesPerSecond: up,
      downloadBytesPerSecond: down,
      bytesPerSecond: bytes,
      active: bytes > 0,
      countryCode: codes.length == 1 ? codes.single : null,
      openConnections: openConnections,
      fromSnapshot: fromSnapshot,
      connections: connections,
    );
  }

  void clear() {
    _flows.clear();
    _snapshot = {};
    _snapshotAt = null;
  }

  void _prune(DateTime now) {
    _flows.removeWhere(
      (_, flow) => now.difference(flow.sampledAt) >= retention,
    );
  }
}

/// A real DIRECT outbound exit: built-in and DIRECT-decorated, never REJECT.
bool _isDirectExit(List<String> chains) {
  final exit = chains.firstOrNull;
  return exit != null &&
      isBuiltinOutboundName(exit) &&
      exit.trimLeft().toUpperCase().startsWith('DIRECT');
}

/// The route country of a chain, walked from the exit toward the rule group.
/// Only a flag emoji the chain itself carries counts — never a guess.
String? _countryOf(List<String>? chains) {
  if (chains == null) return null;
  for (final entry in chains) {
    final code = entry.flagCountryCode;
    if (code != null) return code;
  }
  return null;
}

void _sortConnections(List<PortalConnectionFlow> connections) {
  connections.sort((a, b) {
    final speed = b.bytesPerSecond.compareTo(a.bytesPerSecond);
    if (speed != 0) return speed;
    return a.id.compareTo(b.id);
  });
}

class PortalFlowNotifier extends Notifier<int> {
  final _ledger = PortalFilterFlowLedger();
  DateTime? _lastSync;
  Object? _pendingSync;
  Future<void>? _pendingFuture;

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
    _pendingFuture = null;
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
    await _performSync(at);
  }

  /// The tooltip contract for one filter row. This is the only on-demand
  /// snapshot seam: it reuses an in-flight sync, reuses a successful
  /// snapshot younger than two seconds, and otherwise asks the core once
  /// through the existing `getConnections` path. There is no polling.
  /// When the core is unreachable the event-feed facts are returned as-is.
  Future<PortalFilterTooltip?> tooltipFor(
    String name,
    List<String> subscriptionFilters, {
    PortalFilterTarget? target,
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    final pending = _pendingFuture;
    if (pending != null) {
      await pending;
    } else {
      final last = _lastSync;
      if (last == null || at.difference(last) >= const Duration(seconds: 2)) {
        await _performSync(at);
      }
    }
    return _ledger.tooltip(name, subscriptionFilters, at, target: target);
  }

  Future<void> _performSync(DateTime at) async {
    if (!ref.read(appVisibleProvider) ||
        ref.read(coreStatusProvider) != CoreStatus.connected) {
      return;
    }
    final request = _pendingSync = Object();
    final future = _pendingFuture = _readConnections(request, at);
    try {
      await future;
    } finally {
      if (_pendingSync == request) {
        _pendingSync = null;
        _pendingFuture = null;
      }
    }
  }

  Future<void> _readConnections(Object request, DateTime at) async {
    try {
      final connections = await ref.read(coreHandlerProvider).getConnections();
      if (!ref.mounted || _pendingSync != request) return;
      // An empty answer is a real answer: zero open connections. It still
      // must not throttle a later retry, so only a usable response sets
      // the sync timestamp.
      if (_ledger.seedBaselines(connections, at)) _lastSync = at;
    } catch (_) {
      // The next missing id, foreground sync or tooltip can retry at once.
    }
  }

  List<PortalFilterFlow> visible(List<String> names, DateTime now) =>
      _ledger.visible(names, now);

  void clear() {
    _pendingSync = null;
    _pendingFuture = null;
    _lastSync = null;
    if (_ledger._flows.isEmpty && _ledger._snapshot.isEmpty) return;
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
    required this.uploadBytesPerSecond,
    required this.downloadBytesPerSecond,
    required this.active,
    required this.reserved,
    required this.target,
    required this.openConnections,
    this.countryCode,
  });

  /// The subscription group, or 'DIRECT' for the direct switch slot.
  final String name;

  /// Combined rate, kept for the circuit painter's packet lanes.
  final int bytesPerSecond;
  final int uploadBytesPerSecond;
  final int downloadBytesPerSecond;
  final bool active;
  final bool reserved;

  /// Subscription rows belong to the Portal; DIRECT rows to the 'Прямо'
  /// direct switch. Portal totals must never absorb DIRECT bytes.
  final PortalFilterTarget target;

  /// Open connections from the latest real `getConnections` snapshot; zero
  /// while none has arrived yet.
  final int openConnections;

  /// Two-letter country code when every moved flow's chain agrees on one
  /// flag; null (neutral) otherwise — never guessed.
  final String? countryCode;

  bool get isDirect => target == PortalFilterTarget.direct;
}

/// One actually open connection shown inside a filter tooltip.
class PortalConnectionFlow {
  const PortalConnectionFlow({
    required this.id,
    required this.uploadBytesPerSecond,
    required this.downloadBytesPerSecond,
    required this.active,
    required this.host,
    this.countryCode,
  });

  final String id;
  final int uploadBytesPerSecond;
  final int downloadBytesPerSecond;

  /// True when the event feed saw this connection move inside the live
  /// window; snapshot-only connections appear with zero rates and
  /// [active] false.
  final bool active;

  /// Display-only: this is a private URL and must never be logged.
  final String host;

  /// Route country from the connection's own chain, null when neutral.
  final String? countryCode;

  int get bytesPerSecond => uploadBytesPerSecond + downloadBytesPerSecond;
}

/// The on-demand tooltip contract for one filter row.
class PortalFilterTooltip {
  const PortalFilterTooltip({
    required this.name,
    required this.target,
    required this.uploadBytesPerSecond,
    required this.downloadBytesPerSecond,
    required this.bytesPerSecond,
    required this.active,
    required this.openConnections,
    required this.fromSnapshot,
    required this.connections,
    this.countryCode,
  });

  final String name;
  final PortalFilterTarget target;
  final int uploadBytesPerSecond;
  final int downloadBytesPerSecond;
  final int bytesPerSecond;
  final bool active;

  /// Exact count of open connections for the filter; see [fromSnapshot].
  final int openConnections;

  /// True when [openConnections] and [connections] came from a real
  /// `getConnections` answer. False: event-feed fallback — the count then
  /// only includes flows that moved inside the live window.
  final bool fromSnapshot;

  /// At most [PortalFilterFlowLedger.tooltipConnectionCap] connections,
  /// fastest first.
  final List<PortalConnectionFlow> connections;

  final String? countryCode;
}

class _Flow {
  _Flow({
    required this.chains,
    required this.upload,
    required this.download,
    required this.sampledAt,
    this.host = '',
  }) : countryCode = _countryOf(chains);

  List<String>? chains;
  int upload;
  int download;
  DateTime sampledAt;
  bool needsBaseline = false;
  DateTime? lastMoved;
  int bytesPerSecond = 0;
  int uploadBytesPerSecond = 0;
  int downloadBytesPerSecond = 0;
  String? countryCode;
  String host;
}

class _FlowSum {
  DateTime? lastMoved;
  int uploadBytesPerSecond = 0;
  int downloadBytesPerSecond = 0;
  int bytesPerSecond = 0;
}
