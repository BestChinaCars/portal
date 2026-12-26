import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_route_country.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The selected Corner Rows layout: subscription filters whose chains exit
/// through the Portal connect into the Portal disc along PCB-style tracks
/// that leave the card horizontally, bend smoothly and arrive under the
/// pulsing disc; every chain whose real exit is DIRECT plugs into the
/// «Прямо» hub in the header through the serial bus the header overlay
/// paints (portal_direct_bus.dart), so DIRECT bytes are never drawn into
/// the Portal picture.
///
/// Corner Rows consumes the same [PortalVisualFocusScope] as the gateway:
/// foreground/resumed app, focused visible desktop window, active uncovered
/// dashboard, tickers enabled and reduced motion off. The scope's listenable
/// drives [\_syncMotion] — the one seam that starts/stops the 1s expiry timer
/// and the packet ticker — so both consumers pause and resume on exactly the
/// same condition. The ledger (`PortalFlowNotifier`) keeps recording events
/// while hidden; only drawing, expiry refresh and packet motion stop.
class PortalFilterCircuit extends ConsumerStatefulWidget {
  const PortalFilterCircuit({
    super.key,
    required this.subscriptionFilters,
    required this.child,
    this.clock = DateTime.now,
    this.detailsLoader,
  });

  final List<String> subscriptionFilters;
  final Widget child;

  /// Test seam: the wall clock the rows age against.
  final DateTime Function() clock;

  /// On-demand detail data for one filter card. Null means no connection
  /// facts exist yet: the panel shows the honest no-data state instead of
  /// inventing any.
  final Future<PortalFilterDetails?> Function(PortalFilterFlow flow)?
      detailsLoader;

  @override
  ConsumerState<PortalFilterCircuit> createState() => _PortalFilterCircuitState();
}

/// One card's placement inside the circuit.
class PortalCardSlot {
  const PortalCardSlot({
    required this.flow,
    required this.rect,
    required this.direct,
  });

  final PortalFilterFlow flow;
  final Rect rect;

  /// True when the card's stub plugs into the «Прямо» bus instead of the
  /// Portal disc.
  final bool direct;
}

/// Router-style I/O lamps for one card: green when download bytes/s is positive,
/// red when upload bytes/s is positive, both dark when that direction is idle.
class PortalCardLamps {
  const PortalCardLamps({required this.download, required this.upload});

  final bool download;
  final bool upload;
}

PortalCardLamps portalCardLamps(PortalFilterFlow flow) => PortalCardLamps(
  download: !flow.reserved && flow.downloadBytesPerSecond > 0,
  upload: !flow.reserved && flow.uploadBytesPerSecond > 0,
);

/// The two lamps' centres inside a card. Ordinary cards sit at their track
/// exit (the edge facing the Portal disc); DIRECT cards hang from the top edge
/// to the header hub, so their lamps sit on the bottom horizontal edge near
/// the centre, clear of the bus stub's anchor.
class PortalCardLampPositions {
  const PortalCardLampPositions({
    required this.download,
    required this.upload,
  });

  final Offset download;
  final Offset upload;
}

const portalLampDownloadColor = Color(0xFF00F5A0);
const portalLampUploadColor = Color(0xFFFF4B6E);
const portalLampBezelColor = Color(0xFF0B111A);
const portalLampOffColor = Color(0xFF2A3442);
const portalLampRadius = 1.7;
const portalLampBezelRadius = 2.5;
const portalLampCenterInset = 3.5;
const portalLampPairOffset = 5.0;

PortalCardLampPositions portalCardLampPositions({
  required Size cardSize,
  required bool direct,
  required bool exitRight,
}) {
  if (direct) {
    final y = cardSize.height - portalLampCenterInset;
    return PortalCardLampPositions(
      download: Offset(cardSize.width / 2 - portalLampPairOffset, y),
      upload: Offset(cardSize.width / 2 + portalLampPairOffset, y),
    );
  }
  final x = exitRight
      ? cardSize.width - portalLampCenterInset
      : portalLampCenterInset;
  final centerY = cardSize.height / 2;
  return PortalCardLampPositions(
    download: Offset(x, centerY - portalLampPairOffset),
    upload: Offset(x, centerY + portalLampPairOffset),
  );
}

/// The detail panel's connection contract. [PortalConnectionDetails.host] is
/// display-only: it is a private URL and must never be logged anywhere.
class PortalFilterDetails {
  const PortalFilterDetails({
    required this.name,
    required this.uploadBytesPerSecond,
    required this.downloadBytesPerSecond,
    required this.openConnections,
    required this.fromSnapshot,
    required this.connections,
  });

  final String name;
  final int uploadBytesPerSecond;
  final int downloadBytesPerSecond;
  final int openConnections;

  /// False when the count came from a stale event feed: the panel then says
  /// no data exists yet instead of claiming zero connections.
  final bool fromSnapshot;

  /// At most six currently open connections, fastest first.
  final List<PortalConnectionDetails> connections;
}

class PortalConnectionDetails {
  const PortalConnectionDetails({
    required this.uploadBytesPerSecond,
    required this.downloadBytesPerSecond,
    required this.active,
    required this.host,
  });

  final int uploadBytesPerSecond;
  final int downloadBytesPerSecond;
  final bool active;
  final String host;
}

/// Immutable geometry for one circuit build. Pure and testable: the painter
/// and the card widgets read the same numbers, so a slot, a track and a hit
/// point can never disagree.
class PortalCircuitLayout {
  PortalCircuitLayout({
    required this.width,
    required List<PortalFilterFlow> flows,
    this.portalCenterY = portalCenterYDefault,
    this.radius = portalRadius,
  }) : flows = List.of(flows);

  /// The circuit's own height: six card rows per column.
  static const height = 254.0;

  /// Where the gateway child's disc centre sits when aligned top-centre.
  static const portalCenterYDefault = 84.0;

  /// The gateway square is 168 px; the painted disc fills it.
  static const portalRadius = 84.0;

  /// The gateway's breathing floor (portal_gateway.dart pulse 0.97..1.02).
  /// Tracks extend far enough under the disc to stay covered at this scale.
  static const minPulse = 0.97;

  /// Track endpoint distance from the portal centre, as a fraction of the
  /// nominal radius: below [minPulse], so the line never peeks out.
  static const trackUnder = 0.94;

  /// Horizontal PCB lead before a portal track bends, and how far the final
  /// control point extends past the entry so the curve arrives radially.
  static const pcbRun = 16.0;
  static const pcbLead = 14.0;

  static const rowTop = 5.0;
  static const rowPitch = 42.0;
  static const cardHeight = 36.0;
  static const cardGap = 4.0;

  /// Normal filters on the left column; the right column holds the direct
  /// cluster on row 0 and ordinary overflow below it.
  static const leftRows = 6;

  final double width;
  final List<PortalFilterFlow> flows;
  final double portalCenterY;
  final double radius;

  double get cardWidth => ((width - 196) / 2).clamp(72.0, 146.0);
  double get leftColumnLeft => cardGap;
  double get rightColumnLeft => width - cardWidth - cardGap;
  Offset get portalCenter => Offset(width / 2, portalCenterY);

  /// The point under the Portal disc where a normal track disappears:
  /// [trackUnder] of the nominal radius toward the card, so the pulsing
  /// gateway covers the line even at its smallest scale.
  Offset portalHit(Offset from) {
    final direction = portalCenter - from;
    final distance = direction.distance;
    if (distance < 1) return portalCenter;
    return portalCenter - direction / distance * (trackUnder * portalRadius);
  }

  /// The PCB-style track for one portal-bound card, as four cubic control
  /// points: the card edge, the end of a horizontal lead, a point beyond
  /// the entry on the radial line, and the entry itself. The track leaves
  /// the card horizontally, bends smoothly and arrives with a radial final
  /// tangent, so the minimum-pulse disc always covers its tip.
  List<Offset> portalTrack(Offset from) {
    final to = portalHit(from);
    final delta = to - from;
    if (delta.distance < 1) return [from, to];
    final out = delta.dx >= 0 ? 1.0 : -1.0;
    final run = math.min(pcbRun, delta.dx.abs() * 0.45);
    final p1 = from + Offset(out * run, 0);
    // The lead point sits beyond the entry, away from the centre, so the
    // curve arrives at the tip moving toward the centre: the last stretch
    // runs along the radial line and stays under the pulsing disc.
    final outward = to - portalCenter;
    final p2 = to + outward / outward.distance * pcbLead;
    return [from, p1, p2, to];
  }

  /// The DIRECT aggregate row (`name == 'DIRECT'`) feeds the header hub and
  /// never becomes a card. Named rows whose [PortalFilterFlow.target] is
  /// direct keep their own card in the upper-right cluster; ordinary portal
  /// rows fill the left column first and overflow into the lower-right rows
  /// below the direct cluster. At most ten named cards.
  List<PortalCardSlot> get slots {
    final result = <PortalCardSlot>[];
    final directs = <PortalFilterFlow>[];
    final normals = <PortalFilterFlow>[];
    for (final flow in flows) {
      if (flow.name == 'DIRECT') continue; // Hub aggregate, not a card.
      if (flow.isDirect) {
        directs.add(flow);
      } else {
        normals.add(flow);
      }
    }
    // Defensive cap: never more than ten named cards on screen. The rows
    // arrive ranked, so the tail of each list is the lowest-ranked part.
    if (directs.length + normals.length > 10) {
      final extra = directs.length + normals.length - 10;
      final normalDrop = math.min(normals.length, extra);
      normals.removeRange(normals.length - normalDrop, normals.length);
      final directDrop = extra - normalDrop;
      if (directDrop > 0) {
        directs.removeRange(directs.length - directDrop, directs.length);
      }
    }
    PortalCardSlot slot(
      PortalFilterFlow flow,
      double left,
      double top,
      bool direct,
    ) =>
        PortalCardSlot(
          flow: flow,
          rect: Rect.fromLTWH(left, top, cardWidth, cardHeight),
          direct: direct,
        );
    // The right column holds six rows: the direct cluster takes its top.
    final directRows = math.min(directs.length, leftRows);
    for (var row = 0; row < directRows; row++) {
      result.add(
        slot(directs[row], rightColumnLeft, rowTop + row * rowPitch, true),
      );
    }
    // Ordinary overflow must start below the direct cluster (never above
    // row 1) so a portal track cannot cross the direct bus on narrow
    // circuits.
    final overflowStart = directRows < 1 ? 1 : directRows;
    var index = 0;
    for (var row = 0; row < leftRows && index < normals.length; row++, index++) {
      result.add(slot(
        normals[index],
        leftColumnLeft,
        rowTop + row * rowPitch,
        false,
      ));
    }
    for (var row = overflowStart;
        row < leftRows && index < normals.length;
        row++, index++) {
      result.add(slot(
        normals[index],
        rightColumnLeft,
        rowTop + row * rowPitch,
        false,
      ));
    }
    return result;
  }
}

/// The two sample points a live lane draws at [phase] seconds, moving from
/// [from] toward [to]. Empty when the rate is not positive: packets never
/// move on a stale track.
List<Offset> packetOffsets({
  required double phase,
  required int bytesPerSecond,
  required int index,
  required Offset from,
  required Offset to,
}) {
  if (bytesPerSecond <= 0) return const [];
  final distance = (to - from).distance;
  if (distance < 1) return const [];
  return [
    for (var packet = 0; packet < 2; packet++)
      Offset.lerp(
        from,
        to,
        (phase * (0.6 + bytesPerSecond.clamp(0, 65536) / 65536) +
                packet * 0.5 +
                index * 0.13) %
            1,
      )!,
  ];
}

/// Two packet positions along a polyline path, uniform in path length,
/// advancing with [phase] exactly like the straight-lane sampler. Empty
/// when the rate is not positive: packets never move on a stale path.
List<Offset> pathPackets({
  required double phase,
  required int bytesPerSecond,
  required int index,
  required List<Offset> points,
}) {
  if (bytesPerSecond <= 0 || points.length < 2) return const [];
  final lengths = <double>[0];
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    total += (points[i] - points[i - 1]).distance;
    lengths.add(total);
  }
  if (total < 1) return const [];
  final speed = 0.6 + bytesPerSecond.clamp(0, 65536) / 65536;
  Offset at(double t) {
    final d = (t % 1) * total;
    var i = 0;
    while (i < lengths.length - 2 && lengths[i + 1] < d) {
      i++;
    }
    final segment = lengths[i + 1] - lengths[i];
    final fraction = segment <= 0 ? 0.0 : (d - lengths[i]) / segment;
    return Offset.lerp(points[i], points[i + 1], fraction)!;
  }

  return [
    at(phase * speed + index * 0.13),
    at(phase * speed + index * 0.13 + 0.5),
  ];
}

/// Flattens a cubic Bezier (four control points) into a polyline of
/// [steps] + 1 points for path sampling.
List<Offset> cubicPolyline(List<Offset> controls, {int steps = 12}) {
  if (controls.length != 4) return List.of(controls);
  final p0 = controls[0];
  final p1 = controls[1];
  final p2 = controls[2];
  final p3 = controls[3];
  return [
    for (var i = 0; i <= steps; i++) _cubicAt(p0, p1, p2, p3, i / steps),
  ];
}

Offset _cubicAt(Offset p0, Offset p1, Offset p2, Offset p3, double t) {
  final u = 1 - t;
  return Offset(
    u * u * u * p0.dx + 3 * u * u * t * p1.dx + 3 * u * t * t * p2.dx + t * t * t * p3.dx,
    u * u * u * p0.dy + 3 * u * u * t * p1.dy + 3 * u * t * t * p2.dy + t * t * t * p3.dy,
  );
}

/// The wall clock the corner rows age against; overridable in tests so the
/// hub, the circuit and the bus overlay share one controllable clock.
final portalFilterClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// The one-second view refresh: the circuit's existing gate-driven timer
/// bumps this on every tick, so the header hub and the bus overlay expire
/// stale rates and stop their packet tickers on the same cadence without
/// a periodic timer of their own.
class PortalRowsRefreshNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final portalRowsRefreshProvider = NotifierProvider<PortalRowsRefreshNotifier, int>(
  PortalRowsRefreshNotifier.new,
);

class _PortalFilterCircuitState extends ConsumerState<PortalFilterCircuit>
    with SingleTickerProviderStateMixin {
  final _phase = ValueNotifier<double>(0);
  // [Ticker.stop] forgets its elapsed time: the next start begins again at
  // zero. Fold each finished run's final reading into [_frozenSeconds] so a
  // paused gate resumes from the phase it stopped on, and keep the current
  // run's raw elapsed in [_runSeconds] so time spent stopped never reaches
  // the phase.
  double _frozenSeconds = 0;
  double _runSeconds = 0;
  Ticker? _ticker;
  Timer? _refresh;
  bool _packetsActive = false;
  ValueListenable<bool>? _focusListenable;

  /// Which card's detail panel is open, by row name and routing target: one
  /// name can own two cards when its traffic splits across DIRECT and the
  /// Portal, and the model rebuilds flow objects every pass, so identity
  /// would close the panel on the first one-second refresh.
  (String, PortalFilterTarget)? _detailName;
  PortalFilterDetails? _details;
  bool _detailsPending = false;
  bool _pinned = false;
  int _hoverRefs = 0;
  Object? _detailRequest;
  final _surfaceKey = GlobalKey();

  /// The last scene rendered while the shared visual gate was open. A closed
  /// gate reuses this snapshot so background ledger updates (traffic) do not
  /// rebuild or repaint the hidden circuit; reopening reads the providers anew.
  List<PortalFilterFlow> _cachedFlows = const [];
  String? _cachedFocus;
  bool _hasCachedScene = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      final runSeconds = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
      _runSeconds = runSeconds;
      _phase.value = _frozenSeconds + runSeconds;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The scope's notifier is the one gate: a hidden app produces no frames,
    // so the timer and ticker follow it synchronously instead of waiting for
    // a rebuild. `isActiveOf` registers the inherited dependency that keeps
    // this widget in step with route/ticker/page changes.
    PortalVisualFocusScope.isActiveOf(context);
    final listenable = PortalVisualFocusScope.activeListenableOf(context);
    if (!identical(listenable, _focusListenable)) {
      _focusListenable?.removeListener(_syncMotion);
      _focusListenable = listenable;
      _focusListenable?.addListener(_syncMotion);
    }
    _syncMotion(refreshNow: false);
  }

  /// The one seam keyed off the shared scope: timer lifecycle and ticker
  /// start/stop move together with the scope's gate.
  void _syncMotion({bool refreshNow = true}) {
    if (!mounted) return;
    final active = _focusListenable?.value ?? false;
    if (active && _refresh == null) {
      // The one-second view update expires old rows and clears stale speeds.
      // No timer runs while the scope gate is closed. The same tick bumps
      // the shared refresh so the header hub and the bus overlay expire on
      // this one cadence instead of running timers of their own.
      _refresh = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!(_focusListenable?.value ?? false)) return;
        ref.read(portalRowsRefreshProvider.notifier).bump();
        setState(() {});
      });
      // Reopen on the current clock at once: a row that expired while the
      // gate was closed must leave on the first frame, not one timer tick
      // later. The shared bump is deferred past the build: this seam also
      // runs from didChangeDependencies.
      if (refreshNow) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) ref.read(portalRowsRefreshProvider.notifier).bump();
        });
        setState(() {});
      }
      // A focused dashboard is also the moment to re-baseline connections the
      // core announced while the event feed was inactive; seeding never
      // invents movement and the notifier throttles the snapshot itself.
      unawaited(ref.read(portalFlowProvider.notifier).syncBaselines());
    } else if (!active) {
      _refresh?.cancel();
      _refresh = null;
    }
    if (active && _packetsActive) {
      if (_ticker?.isActive == false) _ticker?.start();
    } else {
      _stopPackets();
    }
  }

  /// Stops the packet clock while banking the phase it reached, so the next
  /// start continues from there instead of restarting the packets at zero.
  void _stopPackets() {
    final ticker = _ticker;
    if (ticker == null) return;
    ticker.stop();
    _frozenSeconds += _runSeconds;
    _runSeconds = 0;
  }

  @override
  void dispose() {
    _focusListenable?.removeListener(_syncMotion);
    _refresh?.cancel();
    _ticker?.dispose();
    _phase.dispose();
    super.dispose();
  }

  void _openDetails(PortalFilterFlow flow, {required bool pinned}) {
    final request = _detailRequest = Object();
    final loader = widget.detailsLoader;
    setState(() {
      _detailName = (flow.name, flow.target);
      _pinned = pinned;
      _details = null;
      _detailsPending = loader != null;
    });
    if (loader == null) return;
    unawaited(loader(flow).then((result) {
      if (!mounted || _detailRequest != request) return;
      setState(() {
        _details = result;
        _detailsPending = false;
      });
    }).catchError((Object _) {
      if (!mounted || _detailRequest != request) return;
      setState(() {
        _details = null;
        _detailsPending = false;
      });
    }));
  }

  void _closeDetails() {
    _detailRequest = Object();
    setState(() {
      _detailName = null;
      _details = null;
      _detailsPending = false;
      _pinned = false;
    });
  }

  void _hoverEnter(PortalFilterFlow flow) {
    _hoverRefs++;
    if (_detailName == null) {
      _openDetails(flow, pinned: false);
    } else if (_detailName != (flow.name, flow.target) && !_pinned) {
      _openDetails(flow, pinned: false);
    } else {
      setState(() {});
    }
  }

  void _hoverExit() {
    _hoverRefs = _hoverRefs > 0 ? _hoverRefs - 1 : 0;
    if (_hoverRefs == 0 && !_pinned) {
      // MouseTracker reports exits before enters on the same pointer move.
      // Let the bridge's enter claim the hover before dismissing the panel.
      scheduleMicrotask(() {
        if (mounted && _hoverRefs == 0 && !_pinned && _detailName != null) {
          _closeDetails();
        }
      });
    } else {
      setState(() {});
    }
  }

  void _togglePinned(PortalFilterFlow flow) {
    if (_detailName == (flow.name, flow.target) && _pinned) {
      _closeDetails();
    } else {
      _openDetails(flow, pinned: true);
    }
  }

  /// A pointer down outside the open panel dismisses it. The anchor card is
  /// left for the card's own gesture (tap closes, long-press toggles), so a
  /// repeated long-press still toggles instead of reopening after this
  /// pointer-down closed the panel. Nothing is consumed: the tap reaches the
  /// widget underneath.
  void _handlePanelTapOutside(PointerDownEvent event, PortalCardSlot slot) {
    if (!mounted) return;
    final box = _surfaceKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      final local = box.globalToLocal(event.position);
      if (slot.rect.contains(local)) return;
    }
    if (_detailName == (slot.flow.name, slot.flow.target)) {
      _closeDetails();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the animation-eligibility dependency registered; the visibility
    // check below decides whether provider data is followed.
    PortalVisualFocusScope.isActiveOf(context);
    final visible = PortalVisualFocusScope.dataVisibleOf(context);
    final appLocalizations = context.appLocalizations;
    final String? focus;
    final List<PortalFilterFlow> flows;
    if (visible) {
      // Focus changes and traffic events may rebuild the visible circuit even
      // when reduced motion keeps its ticker and timer stopped. While the
      // screen is hidden or inactive neither provider is watched, so the
      // ledger keeps recording in the background without waking this layer.
      focus = ref.watch(portalFilterFocusProvider);
      ref.watch(portalFlowProvider);
      flows = ref
          .read(portalFlowProvider.notifier)
          .visible(widget.subscriptionFilters, widget.clock());
      _cachedFlows = flows;
      _cachedFocus = focus;
      _hasCachedScene = true;
    } else if (!_hasCachedScene) {
      // A screen mounted under reduced motion still shows the honest static
      // state once; it is read without subscribing, so later traffic cannot
      // wake this inactive layer either.
      focus = ref.read(portalFilterFocusProvider);
      flows = ref
          .read(portalFlowProvider.notifier)
          .visible(widget.subscriptionFilters, widget.clock());
      _cachedFlows = flows;
      _cachedFocus = focus;
      _hasCachedScene = true;
    } else {
      focus = _cachedFocus;
      flows = _cachedFlows;
    }
    final moving = flows.any((flow) => flow.active);
    if (moving != _packetsActive) {
      _packetsActive = moving;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncMotion();
      });
    }
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final layout = PortalCircuitLayout(width: width, flows: flows);
      final slots = layout.slots;
      // A row that expired takes its open panel with it.
      if (_detailName != null &&
          !slots.any(
            (slot) =>
                (slot.flow.name, slot.flow.target) == _detailName,
          )) {
        _detailName = null;
        _details = null;
        _detailsPending = false;
        _pinned = false;
        _detailRequest = Object();
      }
      final colorByIndex = <String, int>{
        for (final (index, flow) in flows.indexed) flow.name: index,
      };
      final openSlot = _detailName == null
          ? null
          : slots
                .where((slot) => (slot.flow.name, slot.flow.target) == _detailName)
                .firstOrNull;
      final panelOpen = openSlot != null && (_hoverRefs > 0 || _pinned);
      return SizedBox(
        key: _surfaceKey,
        height: PortalCircuitLayout.height,
        width: width,
        child: Stack(clipBehavior: Clip.none, children: [
          // Normal filter tracks run under the gateway: the pulsing disc
          // covers their ends, and the extension hides them at the smallest
          // pulse scale too.
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _CircuitPainter(
                  slots: slots,
                  layout: layout,
                  colorByIndex: colorByIndex,
                  phase: _phase,
                ),
              ),
            ),
          ),
          for (final slot in slots)
            _card(slot, colorByIndex, appLocalizations, focus, layout),
          Align(alignment: Alignment.topCenter, child: widget.child),
          if (panelOpen)
            _panel(openSlot, layout, appLocalizations),
        ]),
      );
    });
  }

  Widget _card(
    PortalCardSlot slot,
    Map<String, int> colorByIndex,
    AppLocalizations appLocalizations,
    String? focus,
    PortalCircuitLayout layout,
  ) {
    final flow = slot.flow;
    final color = laneColor(colorByIndex[flow.name] ?? 0);
    final focused = focus == flow.name;
    final highlighted = focused && flow.active;
    final rate = _rateText(flow, appLocalizations, split: focused);
    final exitsRight = slot.rect.center.dx < layout.portalCenter.dx;
    final lamps = portalCardLamps(flow);
    final lampPositions = portalCardLampPositions(
      cardSize: Size(slot.rect.width, slot.rect.height),
      direct: slot.direct,
      exitRight: exitsRight,
    );
    return Positioned(
      left: slot.rect.left,
      top: slot.rect.top,
      width: slot.rect.width,
      height: slot.rect.height,
      child: ExcludeFocus(
        excluding: system.isTV,
        child: MouseRegion(
          onEnter: system.isTV ? null : (_) => _hoverEnter(flow),
          onExit: system.isTV ? null : (_) => _hoverExit(),
          child: TapRegion(
            groupId: portalFilterFocusTapGroup,
            behavior: HitTestBehavior.opaque,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // The card is an interactive region, not blank space: a plain
              // tap keeps the strip's visual filter focus (closing its own
              // open panel, if any) instead of letting the page's blank-tap
              // handler clear the highlight.
              onTap: system.isTV
                  ? null
                  : () {
                      final detail = _detailName;
                      if (detail == (flow.name, flow.target)) {
                        _closeDetails();
                      }
                    },
              // The corner cards own no display cycling: that hidden trick
              // belongs to the strip's own chips (portalDisplayProvider).
              onLongPress: system.isTV ? null : () => _togglePinned(flow),
              child: CustomPaint(
                foregroundPainter: _CardForegroundPainter(
                  color: color,
                  highlighted: highlighted,
                  lamps: lamps,
                  lampPositions: lampPositions,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: ShapeDecoration(
                    color: highlighted
                        ? Color.lerp(const Color(0xFF101722), color, 0.12)
                        : const Color(0xFF101722),
                    shape: RoundedSuperellipseBorder(
                      borderRadius: AppRadius.all(7),
                      side: BorderSide(
                        color: flow.reserved
                            ? const Color(0xFF58616D)
                            : highlighted
                            ? color
                            : color.withValues(alpha: 0.65),
                        // Constant layout border: the thicker focused contour
                        // is painted in the foreground so the content never
                        // shrinks or overflows.
                        width: 1.0,
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 14,
                        child: Text(
                          flow.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption2
                              .of(context, emphasized: true)
                              .copyWith(
                                color: flow.reserved
                                    ? const Color(0xFFADB4BD)
                                    : Colors.white,
                              ),
                        ),
                      ),
                      _secondLine(flow, rate, color, appLocalizations),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The second line: the route's flag and real country name on the left,
  /// the combined (or split, while focused) rate on the right, over an
  /// opaque speed plate that hides a long country name behind it without
  /// ever clipping the speed itself.
  Widget _secondLine(
    PortalFilterFlow flow,
    String rate,
    Color color,
    AppLocalizations appLocalizations,
  ) {
    final country = _countryLine(flow);
    return SizedBox(
      height: 13,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              country,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.custom(context, size: 10, leading: 13)
                  .copyWith(color: const Color(0xFF88929F)),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                // Opaque: the card's own colour, so the country text runs
                // behind it and the speed stays fully legible.
                color: const Color(0xFF101722),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                rate,
                maxLines: 1,
                style: AppTextStyle.custom(context, size: 10, leading: 13)
                    .copyWith(
                  color: flow.active ? color : const Color(0xFF88929F),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _countryLine(PortalFilterFlow flow) {
    final mark = _routeMark(flow.countryCode);
    final russian = Localizations.localeOf(context).languageCode == 'ru';
    final label = routeCountryLabel(flow.countryCode, russian: russian);
    if (label.isEmpty) return mark;
    return '$mark $label';
  }

  /// The combined rate, or the honest split the owner asked for while the
  /// card is selected by the strip's visual focus.
  String _rateText(
    PortalFilterFlow flow,
    AppLocalizations appLocalizations, {
    required bool split,
  }) {
    if (flow.reserved) return '—';
    if (split) {
      String kb(int bytes) => (bytes / 1024).toStringAsFixed(1);
      return '↑ ${kb(flow.uploadBytesPerSecond)}'
          ' · ↓ ${kb(flow.downloadBytesPerSecond)} KB/s';
    }
    return '${(flow.bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }

  Widget _panel(
    PortalCardSlot slot,
    PortalCircuitLayout layout,
    AppLocalizations appLocalizations,
  ) {
    const panelWidth = 216.0;
    final anchor = slot.rect;
    final onLeft = anchor.center.dx < layout.portalCenter.dx;
    final left = onLeft ? anchor.right + 6 : anchor.left - panelWidth - 6;
    final top = anchor.top.clamp(0.0, PortalCircuitLayout.height - 210.0);
    final flow = slot.flow;
    final details = _details;
    final rate = flow.reserved
        ? '—'
        : '${(flow.bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
    final panelLeft = left.clamp(0.0, layout.width - panelWidth);
    return Positioned(
      // The mouse region bridges the six visual pixels between card and
      // panel. Its padding is not a tap target; only the panel surface is.
      left: onLeft ? panelLeft - 6 : panelLeft,
      top: top,
      width: panelWidth + 6,
      child: MouseRegion(
        hitTestBehavior: HitTestBehavior.opaque,
        onEnter: (_) {
          _hoverRefs++;
          setState(() {});
        },
        onExit: (_) => _hoverExit(),
        child: Padding(
          padding: EdgeInsets.only(left: onLeft ? 6 : 0, right: onLeft ? 0 : 6),
          child: TapRegion(
            groupId: portalFilterFocusTapGroup,
            behavior: HitTestBehavior.opaque,
            child: TapRegion(
              behavior: HitTestBehavior.opaque,
              onTapOutside: (event) => _handlePanelTapOutside(event, slot),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // The panel is its own interactive surface: a tap on it must
                // not clear the strip focus via the page's blank-tap handler.
                onTap: () {},
                child: Container(
          padding: const EdgeInsets.all(8),
          decoration: ShapeDecoration(
            color: const Color(0xFF141C28),
            shape: RoundedSuperellipseBorder(
              borderRadius: AppRadius.all(8),
              side: const BorderSide(color: Color(0xFF58616D)),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                flow.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1.of(context, emphasized: true)
                    .copyWith(color: Colors.white),
              ),
              Text(
                rate,
                maxLines: 1,
                style: AppTextStyle.custom(context, size: 10, leading: 13)
                    .copyWith(color: const Color(0xFF88929F)),
              ),
              const SizedBox(height: 4),
              if (details == null && !_detailsPending)
                Text(
                  appLocalizations.portalNoConnectionData,
                  maxLines: 2,
                  style: AppTextStyle.caption2.of(context)
                      .copyWith(color: const Color(0xFFADB4BD)),
                )
              else if (details == null)
                const SizedBox.shrink()
              else if (!details.fromSnapshot)
                Text(
                  appLocalizations.portalNoConnectionData,
                  maxLines: 2,
                  style: AppTextStyle.caption2.of(context)
                      .copyWith(color: const Color(0xFFADB4BD)),
                )
              else if (details.connections.isEmpty)
                Text(
                  appLocalizations.portalNoCurrentConnections,
                  maxLines: 2,
                  style: AppTextStyle.caption2.of(context)
                      .copyWith(color: const Color(0xFFADB4BD)),
                )
              else ...[
                for (final connection in details.connections)
                  _connectionRow(connection),
                if (details.openConnections > details.connections.length)
                  Text(
                    appLocalizations.portalConnectionsMore(
                      details.openConnections - details.connections.length,
                    ),
                    maxLines: 1,
                    style: AppTextStyle.custom(context, size: 10, leading: 13)
                        .copyWith(color: const Color(0xFF88929F)),
                  ),
              ],
            ],
          ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _connectionRow(PortalConnectionDetails connection) {
    String rate(int bytes) => (bytes / 1024).toStringAsFixed(1);
    final rowStyle = AppTextStyle.custom(context, size: 10, leading: 13);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Expanded(
          child: Text(
            // Display-only host: a private URL shown, never logged.
            connection.host,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: rowStyle.copyWith(
              color: connection.active
                  ? Colors.white
                  : const Color(0xFFADB4BD),
            ),
          ),
        ),
        Text(
          '↑ ${rate(connection.uploadBytesPerSecond)}'
          ' · ↓ ${rate(connection.downloadBytesPerSecond)} KB/s',
          maxLines: 1,
          style: rowStyle.copyWith(color: const Color(0xFF47E4E2)),
        ),
      ]),
    );
  }
}

/// The route mark that leads the card's second line: the agreed country flag,
/// or a neutral dot when the route is unknown.
String _routeMark(String? countryCode) {
  final code = countryCode?.trim().toUpperCase();
  if (code == null || code.length < 2) return '·';
  const base = 0x1F1E6;
  final first = code.codeUnitAt(0) - 0x41;
  final second = code.codeUnitAt(1) - 0x41;
  if (first < 0 || first > 25 || second < 0 || second > 25) return '·';
  return String.fromCharCodes([base + first, base + second]);
}

/// The lane palette, shared by the circuit and the header bus overlay.
Color laneColor(int index) => const [
  Color(0xFF00F5A0), Color(0xFFFF687A), Color(0xFFFFAA58),
  Color(0xFFFFD166), Color(0xFF47E4E2), Color(0xFF9CD96D),
  Color(0xFFFF8973), Color(0xFF55D6B0),
][index % 8];

/// Paints the focused card's thick outer contour and the two router-style I/O
/// lamps without touching layout: the content keeps its exact bounds and
/// never overflows, while a focused moving card gets a clearly heavier rim.
class _CardForegroundPainter extends CustomPainter {
  const _CardForegroundPainter({
    required this.color,
    required this.highlighted,
    required this.lamps,
    required this.lampPositions,
  });

  final Color color;
  final bool highlighted;
  final PortalCardLamps lamps;
  final PortalCardLampPositions lampPositions;

  @override
  void paint(Canvas canvas, Size size) {
    if (highlighted) {
      // Centered on the edge, inflated by one pixel: a broad visible contour
      // (3.2 px plus the card's own 1 px border) that extends outside the
      // card, so no content is squeezed or clipped.
      final shape = RoundedSuperellipseBorder(
        borderRadius: AppRadius.all(7),
        side: BorderSide(
          color: color,
          width: 3.2,
          strokeAlign: BorderSide.strokeAlignCenter,
        ),
      );
      shape.paint(
        canvas,
        (Offset.zero & size).inflate(1.0),
        textDirection: TextDirection.ltr,
      );
    }
    void lamp(Offset center, bool on, Color lit) {
      canvas.drawCircle(
        center,
        portalLampBezelRadius,
        Paint()..color = portalLampBezelColor,
      );
      canvas.drawCircle(
        center,
        portalLampRadius,
        Paint()..color = on ? lit : portalLampOffColor,
      );
    }

    lamp(
      lampPositions.download,
      lamps.download,
      portalLampDownloadColor,
    );
    lamp(lampPositions.upload, lamps.upload, portalLampUploadColor);
  }

  @override
  bool shouldRepaint(_CardForegroundPainter old) =>
      old.color != color ||
      old.highlighted != highlighted ||
      old.lamps.download != lamps.download ||
      old.lamps.upload != lamps.upload ||
      old.lampPositions.download != lampPositions.download ||
      old.lampPositions.upload != lampPositions.upload;
}

class _CircuitPainter extends CustomPainter {
  _CircuitPainter({
    required this.slots,
    required this.layout,
    required this.colorByIndex,
    required this.phase,
  }) : super(repaint: phase);

  final List<PortalCardSlot> slots;
  final PortalCircuitLayout layout;
  final Map<String, int> colorByIndex;
  final ValueNotifier<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    final portal = layout.portalCenter;
    for (final slot in slots) {
      if (slot.direct) continue; // The direct lane paints in the header bus.
      final flow = slot.flow;
      final from = Offset(
        slot.rect.center.dx < portal.dx ? slot.rect.right : slot.rect.left,
        slot.rect.center.dy,
      );
      final color = laneColor(colorByIndex[flow.name] ?? 0);
      // PCB style: horizontal lead, one smooth bend, radial arrival under
      // the pulsing disc. Packets travel the exact same curve.
      final track = layout.portalTrack(from);
      final path = Path()
        ..moveTo(track[0].dx, track[0].dy)
        ..cubicTo(
          track[1].dx, track[1].dy,
          track[2].dx, track[2].dy,
          track[3].dx, track[3].dy,
        );
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: flow.active ? 0.75 : 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      if (!flow.active) continue;
      for (final p in pathPackets(
        phase: phase.value,
        bytesPerSecond: flow.bytesPerSecond,
        index: colorByIndex[flow.name] ?? 0,
        points: cubicPolyline(track),
      )) {
        canvas.drawCircle(p, 2.4, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_CircuitPainter old) =>
      old.slots != slots || old.layout != layout;
}
