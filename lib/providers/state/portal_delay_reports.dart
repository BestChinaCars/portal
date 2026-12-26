part of '../state.dart';

/// One report the engine made about a row's number.
///
/// [seq] numbers the report, not the number: two checks that both answer 214 are two
/// measurements, and a reader that only saw the value could not tell them apart.
typedef PortalDelayReport = ({int seq, Delay delay});

/// A late record can fill an older slot without changing the latest delay.
typedef PortalDelayUpdate = ({int seq, Delay delay, List<int?>? reordered});

/// The engine's delay reports, as the engine makes them.
///
/// `core/delay_watch.go` reads mihomo's own history and sends one `delay` event per new record —
/// the engine's own URLTEST of a group, and the record this app's tests wrote. The app's delay
/// map answers "what is this row's number", but it dedupes by value and publishes a live view of
/// a map it mutates in place, so it cannot say "the engine just measured this again". This sink
/// keeps the event itself, with a number of its own per report.
///
/// It publishes only the newest observed report per name, and keeps a bounded per-name history
/// of the last [delayTrailLength] accepted reports beside it. A provider created after the
/// reports already happened replays that history instead of inventing earlier readings — and the
/// two live apart, so a reader of the live map never depends on a history that outlived its scope.
final portalDelayReportsProvider =
    NotifierProvider<
      PortalDelayReportsNotifier,
      Map<String, PortalDelayUpdate>
    >(PortalDelayReportsNotifier.new);

final portalDelayEpochProvider =
    NotifierProvider<PortalDelayEpochNotifier, int>(
      PortalDelayEpochNotifier.new,
    );

class PortalDelayEpochNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void advance() => state++;
}

class PortalDelayReportsNotifier
    extends Notifier<Map<String, PortalDelayUpdate>> {
  int _seq = 0;
  int? _profileId;
  int _generation = 0;
  String? _scope;

  /// The last [delayTrailLength] accepted reports per name, oldest first.
  ///
  /// [state] answers "what is this row's number" and holds one report per name. A trail that
  /// starts after several reports already happened needs the three it replaced too, so they are
  /// kept here, bounded to [delayTrailLength] per name. One history record is one measurement:
  /// the same recordId reported again does not take a second slot, and a different record with
  /// the same number is a second measurement. Cleared with the rest of the sink's memory on a
  /// profile or mode change. Reapplying the same profile keeps its readings.
  final Map<String, List<PortalDelayReport>> _history = {};

  @override
  Map<String, PortalDelayUpdate> build() {
    _profileId = ref.read(currentProfileIdProvider);
    ref.listen(currentProfileIdProvider, (previous, next) {
      if (previous != next) clear();
    });
    ref.listen(patchClashConfigProvider.select((s) => s.mode), (
      previous,
      next,
    ) {
      if (previous != next) clear();
    });
    return const {};
  }

  /// The last [delayTrailLength] reports per name, oldest first, for a trail that is built after
  /// the reports already happened. Unmodifiable: callers replay it, they do not own it.
  Map<String, List<PortalDelayReport>> historySnapshot() => {
    for (final entry in _history.entries)
      entry.key: List.unmodifiable(entry.value),
  };

  /// One `delay` event from the core.
  String activate(int? profileId) {
    if (profileId != ref.read(currentProfileIdProvider)) {
      return 'stale-${DateTime.now().microsecondsSinceEpoch}-${++_seq}';
    }
    _profileId = profileId;
    _scope = '${DateTime.now().microsecondsSinceEpoch}-${++_seq}';
    _generation = 0;
    state = const {};
    ref.read(portalDelayEpochProvider.notifier).advance();
    return _scope!;
  }

  bool matchesScope(Delay delay) =>
      _scope != null &&
      delay.profileId == ref.read(currentProfileIdProvider) &&
      delay.historyScope == _scope;

  String? activeScopeFor(int? profileId) =>
      _profileId == profileId ? _scope : null;

  bool hasActiveScopeFor(int? profileId) => activeScopeFor(profileId) != null;

  bool report(Delay delay) {
    if (ref.read(patchClashConfigProvider).mode == Mode.global) return false;
    final current = ref.read(currentProfileIdProvider);
    if (_profileId != current) {
      _profileId = current;
      _scope = null;
      _generation = 0;
      _history.clear();
      state = const {};
    }
    if (_scope == null ||
        delay.profileId != current ||
        delay.historyScope != _scope) {
      return false;
    }
    if (delay.generation != null && delay.generation! < _generation) {
      return false;
    }
    if (delay.generation != null) _generation = delay.generation!;
    final report = (seq: ++_seq, delay: delay);
    // Remember the report before notifying. A consumer created by this very notification
    // reads the history snapshot in its build and then registers its listener, so a report
    // remembered after the notification would be missed by the listener it just created.
    // The row RPC and the watcher both enter here. An echo must also
    // leave the live map alone, or it pushes a second slot on screen.
    final history = _remember(delay.name, report);
    if (history == null) return false;
    final newest = history.last.seq == report.seq;
    state = {
      ...state,
      delay.name: (
        seq: report.seq,
        delay: history.last.delay,
        reordered: newest
            ? null
            : history.reversed.map((r) => delayReading(r.delay.value)).toList(),
      ),
    };
    // Only the newest measurement can update the scalar delay map.
    return newest;
  }

  // core/delay.go stamps each physical record as URL@UnixNano. Legacy IDs
  // without that suffix keep arrival order.
  int? _recordTime(String? id) {
    if (id == null) return null;
    final at = id.lastIndexOf('@');
    return at < 0 ? null : int.tryParse(id.substring(at + 1));
  }

  List<PortalDelayReport>? _remember(String name, PortalDelayReport report) {
    final list = _history[name] ?? <PortalDelayReport>[];
    // One history record is one measurement: the same recordId reported again (the engine
    // re-reading mihomo's history) must not take a second slot. A record the core did not stamp
    // has no recordId to match, so each such event is kept as it arrives.
    final recordId = report.delay.recordId;
    if (recordId != null &&
        list.any((item) => item.delay.recordId == recordId)) {
      return null;
    }
    // A row RPC can arrive before a watcher batch containing an earlier
    // provider check. Insert that check behind the RPC, within this apply.
    var index = list.length;
    final time = _recordTime(recordId);
    while (time != null && index > 0) {
      final previous = list[index - 1].delay;
      if (previous.historyScope != report.delay.historyScope ||
          previous.generation != report.delay.generation ||
          (_recordTime(previous.recordId) ?? time) <= time) {
        break;
      }
      index--;
    }
    if (index == 0 && list.length == delayTrailLength) return null;
    final next = [...list]..insert(index, report);
    if (next.length > delayTrailLength) next.removeAt(0);
    _history[name] = next;
    return next;
  }

  void clear() {
    _profileId = ref.read(currentProfileIdProvider);
    _scope = null;
    _history.clear();
    state = const {};
  }
}

final portalRpcDelayReportsProvider =
    NotifierProvider<
      PortalRpcDelayReportsNotifier,
      Map<String, PortalDelayReport>
    >(PortalRpcDelayReportsNotifier.new);

class PortalRpcDelayReportsNotifier
    extends Notifier<Map<String, PortalDelayReport>> {
  int _seq = 0;
  @override
  Map<String, PortalDelayReport> build() => const {};
  void report(Delay delay) {
    state = {...state, delay.name: (seq: ++_seq, delay: delay)};
  }

  void clear() => state = const {};
}
