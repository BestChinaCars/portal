import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// The selected Corner Rows layout: subscription filters whose chains exit
/// through the Portal connect into the Portal disc, while every chain whose
/// real exit is DIRECT plugs into a small noninteractive network switch
/// labelled «Прямо» next to the Portal's upper right. A named group whose
/// traffic exits DIRECT keeps its own card next to that switch; its bytes
/// are also summed inside the switch's display. The switch's own outgoing
/// cable leaves the circuit upward instead of joining the Portal, so DIRECT
/// bytes are never drawn into the Portal picture.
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

  /// On-demand detail data for one filter card. Null (the default until the
  /// filter-data lane merges) means no connection facts exist yet: the panel
  /// shows the honest no-data state instead of inventing any.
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

  /// True when the card's track plugs into the «Прямо» switch instead of the
  /// Portal disc.
  final bool direct;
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

  static const rowTop = 5.0;
  static const rowPitch = 42.0;
  static const cardHeight = 36.0;
  static const cardGap = 4.0;

  /// The «Прямо» switch box.
  static const hubWidth = 64.0;
  static const hubHeight = 34.0;
  static const hubTop = 8.0;
  static const hubGap = 6.0;

  /// How far the switch's outgoing cable runs above the widget top.
  static const cableExit = 16.0;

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

  /// The switch rides just outside the Portal disc when there is room; on a
  /// narrow circuit it hugs the disc's upper-right rim, clear of both card
  /// columns, and its up-leading cable still reads as its own exit.
  Rect get hubRect {
    final outside = portalCenter.dx + radius + hubGap;
    final left = math.min(outside, rightColumnLeft - hubWidth - hubGap);
    return Rect.fromLTWH(left, hubTop, hubWidth, hubHeight);
  }

  Offset get hubCableFrom => Offset(hubRect.center.dx, hubTop);
  Offset get hubCableTo => Offset(hubRect.center.dx, -cableExit);

  /// The point where a card's track plugs into the switch: the middle of its
  /// right side.
  Offset hubHit() => Offset(hubRect.right, hubRect.center.dy);

  /// The point under the Portal disc where a normal track disappears:
  /// [trackUnder] of the nominal radius toward the card, so the pulsing
  /// gateway covers the line even at its smallest scale.
  Offset portalHit(Offset from) {
    final direction = portalCenter - from;
    final distance = direction.distance;
    if (distance < 1) return portalCenter;
    return portalCenter - direction / distance * (trackUnder * portalRadius);
  }

  /// The DIRECT aggregate row (`name == 'DIRECT'`) feeds the hub display and
  /// never becomes a card. Named rows whose [PortalFilterFlow.target] is
  /// direct keep their own card in the upper-right cluster, plugged into the
  /// hub; ordinary portal rows fill the left column first and overflow into
  /// the lower-right rows below the direct cluster. At most ten named cards.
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
    // row 1) so a portal track cannot cross the hub box on narrow circuits.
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

class _PortalFilterCircuitState extends ConsumerState<PortalFilterCircuit>
    with SingleTickerProviderStateMixin {
  final _phase = ValueNotifier<double>(0);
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

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      _phase.value = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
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
      // No timer runs while the scope gate is closed.
      _refresh = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!(_focusListenable?.value ?? false)) return;
        setState(() {});
      });
      // Reopen on the current clock at once: a row that expired while the
      // gate was closed must leave on the first frame, not one timer tick
      // later.
      if (refreshNow) setState(() {});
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
      _ticker?.stop();
    }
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
      _closeDetails();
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

  @override
  Widget build(BuildContext context) {
    ref.watch(portalFlowProvider);
    final appLocalizations = context.appLocalizations;
    final display = ref.watch(portalDisplayProvider);
    final flows = ref.read(portalFlowProvider.notifier)
        .visible(widget.subscriptionFilters, widget.clock());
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
            _card(slot, colorByIndex, display, appLocalizations),
          Align(alignment: Alignment.topCenter, child: widget.child),
          // The direct lane and the switch's outgoing cable paint above the
          // gateway so the switch never reads as plugged into the Portal.
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _DirectPainter(
                  slots: slots,
                  layout: layout,
                  colorByIndex: colorByIndex,
                  phase: _phase,
                ),
              ),
            ),
          ),
          _hub(layout, colorByIndex, appLocalizations),
          if (panelOpen)
            _panel(openSlot, layout, appLocalizations),
        ]),
      );
    });
  }

  Widget _card(
    PortalCardSlot slot,
    Map<String, int> colorByIndex,
    int display,
    AppLocalizations appLocalizations,
  ) {
    final flow = slot.flow;
    final color = _laneColor(colorByIndex[flow.name] ?? 0);
    final rate = flow.reserved
        ? '—'
        : '${(flow.bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
    return Positioned(
      left: slot.rect.left,
      top: slot.rect.top,
      width: slot.rect.width,
      height: slot.rect.height,
      child: MouseRegion(
        onEnter: (_) => _hoverEnter(flow),
        onExit: (_) => _hoverExit(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: () =>
              ref.read(portalDisplayProvider.notifier).cycle(),
          onLongPress: () => _togglePinned(flow),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: ShapeDecoration(
              color: const Color(0xFF101722),
              shape: RoundedSuperellipseBorder(
                borderRadius: AppRadius.all(7),
                side: BorderSide(
                  color: flow.reserved
                      ? const Color(0xFF58616D)
                      : color.withValues(alpha: 0.65),
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _firstLine(flow, color, display),
                Row(children: [
                  Text(
                    // The agreed route country flag; a neutral dot when the
                    // flows disagree or no chain carried a flag.
                    _routeMark(flow.countryCode),
                    maxLines: 1,
                    style: AppTextStyle.custom(context, size: 10, leading: 13)
                        .copyWith(color: const Color(0xFF88929F)),
                  ),
                  Expanded(
                    child: Text(
                      rate,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: AppTextStyle.custom(context, size: 10, leading: 13)
                          .copyWith(
                        color: flow.active
                            ? color
                            : const Color(0xFF88929F),
                      ),
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The first line follows the persisted three-mode display: 0 icon,
  /// 1 icon + name, 2 name.
  Widget _firstLine(PortalFilterFlow flow, Color color, int display) {
    final name = Text(
      flow.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.caption2.of(context, emphasized: true)
          .copyWith(color: flow.reserved ? const Color(0xFFADB4BD) : Colors.white),
    );
    final icon = IconTheme(
      data: IconThemeData(color: flow.reserved ? const Color(0xFFADB4BD) : color),
      child: const GlyphIcon(AppGlyphs.filter, size: 14),
    );
    Widget line;
    switch (display) {
      case 0:
        line = Row(children: [icon]);
      case 1:
        line = Row(children: [icon, const SizedBox(width: 4), Expanded(child: name)]);
      default:
        line = name;
    }
    return SizedBox(height: 14, child: line);
  }

  Widget _hub(
    PortalCircuitLayout layout,
    Map<String, int> colorByIndex,
    AppLocalizations appLocalizations,
  ) {
    // The DIRECT aggregate row feeds the hub; it is a display, not a card.
    PortalFilterFlow? direct;
    for (final flow in layout.flows) {
      if (flow.name == 'DIRECT' && flow.isDirect) {
        direct = flow;
        break;
      }
    }
    final reserved = direct == null || direct.reserved;
    final color = _laneColor(direct == null ? 0 : (colorByIndex[direct.name] ?? 0));
    final cableColor = reserved ? const Color(0xFF58616D) : color;
    final rate = reserved
        ? '—'
        : '${(direct.bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
    return Positioned(
      left: layout.hubRect.left,
      top: -PortalCircuitLayout.cableExit,
      width: PortalCircuitLayout.hubWidth,
      height: PortalCircuitLayout.cableExit + PortalCircuitLayout.hubHeight,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: PortalCircuitLayout.hubWidth,
              height: PortalCircuitLayout.cableExit,
              child: CustomPaint(painter: _HubCablePainter(color: cableColor)),
            ),
            Container(
              width: PortalCircuitLayout.hubWidth,
              height: PortalCircuitLayout.hubHeight,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              decoration: ShapeDecoration(
                color: const Color(0xFF101722),
                shape: RoundedSuperellipseBorder(
                  borderRadius: AppRadius.all(6),
                  side: BorderSide(
                    color: reserved
                        ? const Color(0xFF58616D)
                        : color.withValues(alpha: 0.65),
                  ),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    appLocalizations.portalDirectHub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.custom(
                      context,
                      size: 10,
                      leading: 13,
                      weight: FontWeight.w600,
                    ).copyWith(color: Colors.white),
                  ),
                  Text(
                    rate,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.custom(context, size: 9, leading: 12)
                        .copyWith(
                      color: direct != null && direct.active
                          ? color
                          : const Color(0xFF88929F),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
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
    return Positioned(
      left: left.clamp(0.0, layout.width - panelWidth),
      top: top,
      width: panelWidth,
      child: MouseRegion(
        onEnter: (_) {
          _hoverRefs++;
          setState(() {});
        },
        onExit: (_) => _hoverExit(),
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

Color _laneColor(int index) => const [
  Color(0xFF00F5A0), Color(0xFFFF687A), Color(0xFFFFAA58),
  Color(0xFFFFD166), Color(0xFF47E4E2), Color(0xFF9CD96D),
  Color(0xFFFF8973), Color(0xFF55D6B0),
][index % 8];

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
      if (slot.direct) continue; // The direct lane paints above the gateway.
      final flow = slot.flow;
      final from = Offset(
        slot.rect.center.dx < portal.dx ? slot.rect.right : slot.rect.left,
        slot.rect.center.dy,
      );
      final to = layout.portalHit(from);
      final color = _laneColor(colorByIndex[flow.name] ?? 0);
      canvas.drawLine(
        from,
        to,
        Paint()
          ..color = color.withValues(alpha: flow.active ? 0.75 : 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round,
      );
      if (!flow.active) continue;
      for (final p in packetOffsets(
        phase: phase.value,
        bytesPerSecond: flow.bytesPerSecond,
        index: colorByIndex[flow.name] ?? 0,
        from: from,
        to: to,
      )) {
        canvas.drawCircle(p, 2.4, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_CircuitPainter old) =>
      old.slots != slots || old.layout != layout;
}

/// The direct switch lane: the DIRECT card plugs into the «Прямо» box instead
/// of the Portal, so it draws above the gateway and can never read as a
/// Portal connection.
class _DirectPainter extends CustomPainter {
  _DirectPainter({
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
    // Every named direct card plugs into the hub; the hub aggregate itself
    // is not a card and paints no lane.
    for (final direct in slots.where((slot) => slot.direct)) {
      final flow = direct.flow;
      final color = _laneColor(colorByIndex[flow.name] ?? 0);
      final from = Offset(direct.rect.left, direct.rect.center.dy);
      final to = layout.hubHit();
      final trackColor = flow.reserved
          ? const Color(0xFF58616D).withValues(alpha: 0.55)
          : color.withValues(alpha: flow.active ? 0.85 : 0.45);
      canvas.drawLine(
        from,
        to,
        Paint()
          ..color = trackColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round,
      );
      if (flow.reserved || !flow.active) continue;
      for (final p in packetOffsets(
        phase: phase.value,
        bytesPerSecond: flow.bytesPerSecond,
        index: colorByIndex[flow.name] ?? 0,
        from: from,
        to: to,
      )) {
        canvas.drawCircle(p, 3.2, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_DirectPainter old) =>
      old.slots != slots || old.layout != layout;
}

/// The switch's outgoing cable: it heads straight up and leaves the circuit
/// through the widget's top edge, fading like a wire running behind the
/// interface.
class _HubCablePainter extends CustomPainter {
  const _HubCablePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    for (var step = 0; step < 3; step++) {
      final bottom = size.height * (3 - step) / 3;
      final top = size.height * (2 - step) / 3;
      canvas.drawLine(
        Offset(x, bottom),
        Offset(x, top),
        Paint()
          ..color = color.withValues(alpha: 0.55 - step * 0.16)
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_HubCablePainter old) => old.color != color;
}
