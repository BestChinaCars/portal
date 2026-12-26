import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart' as m show Icon, Icons, ImageFiltered;
import 'package:flutter/services.dart';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'portal_planet.dart';
import 'portal_stage.dart';
import 'portal_visual_focus.dart';

/// Classic's breathing disc and Space's illuminated П share a single sky,
/// animation clock, transition timing and visibility gate.
///
/// It is only the visual layer and keeps no state of its own: the caller owns
/// the toggle, the run time and the suspended flag, so the button behaves the
/// same as the plain one it replaces.
///
/// The endless clock runs only while [PortalVisualFocusScope] approves the
/// subtree: foreground/resumed app, visible and focused desktop window, the
/// dashboard active and uncovered, tickers enabled, reduced motion off. All
/// criteria together — one of them failing stops every tick. Traffic
/// intensity only shapes what is painted, it never gates a visible portal.
class PortalGatewayCore extends StatefulWidget {
  const PortalGatewayCore({
    super.key,
    required this.isStart,
    required this.suspended,
    required this.runTime,
    this.size = 168,
    this.spaceHeight,
    this.center,
    this.intensity = 0,
    this.connections = 0,
    this.rateText,
    this.topText,
    this.closedAtMs,
    this.openedAtMs,
    this.nowMs = _systemNowMs,
  });

  final bool isStart;
  final bool suspended;
  final int? runTime;
  final double size;

  /// A rectangular gateway in Space. Classic always uses the square disc.
  final double? spaceHeight;

  /// The connected server's mark, shown inside a lit portal.
  final Widget? center;

  /// Live traffic pressure (0..1) brightens the moving stars in Space.
  final double intensity;

  /// Open connections in the engine right now, and their measured rate.
  final int connections;
  final String? rateText;

  /// The session fact shown at the top of a lit portal without a centre
  /// mark (the transferred bytes). When null the gateway falls back to the
  /// elapsed time it always drew.
  final String? topText;

  /// Wall-clock moment the portal was switched off. The closing animation is computed
  /// from it, so it survives the widget being rebuilt (or recreated) mid-animation.
  final int? closedAtMs;

  /// Wall-clock moment of the press that opens the portal. The sky starts moving on the
  /// press; the engine catches up afterwards.
  final int? openedAtMs;

  /// Wall-clock reader behind the open/close transitions. Overridable in tests;
  /// production uses the system clock. The ignition and the iris are the only
  /// wall-clock consumers: the sky itself runs on the frame clock.
  final int Function() nowMs;

  static int _systemNowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  State<PortalGatewayCore> createState() => _PortalGatewayCoreState();
}

class _PortalGatewayCoreState extends State<PortalGatewayCore> {
  // An endless clock, not a cycle: nothing rewinds, so the sky never cuts back to a
  // beginning. Depth is a function of elapsed seconds.
  final ValueNotifier<double> _clock = ValueNotifier<double>(0);
  // [Ticker.stop] forgets its elapsed time: the next start begins again at zero.
  // Fold each finished run's final reading into [_frozenSeconds] so a paused
  // gate resumes from the phase it stopped on, and keep the current run's raw
  // elapsed in [_runSeconds] so time spent stopped never reaches the clock.
  double _frozenSeconds = 0;
  double _runSeconds = 0;
  Ticker? _ticker;
  ValueListenable<bool>? _focusListenable;
  ValueListenable<PortalVisualState>? _visualListenable;
  PortalVisualState _visualState = PortalVisualState.dimmed;

  @override
  void initState() {
    super.initState();
    // A late field would only be created on first read — that is, in dispose.
    // The ticker is driven explicitly by the scope's gate notifier (stop/start
    // synchronous, phase banked), not muted indirectly by TickerMode: the
    // scope's own TickerMode wrapper is rebuilt a frame later, and a ticker
    // started while that wrapper is still disabled would lose a frame and
    // bunch the first tick at elapsed zero.
    _ticker = Ticker((elapsed) {
      final runSeconds =
          elapsed.inMicroseconds / Duration.microsecondsPerSecond;
      _runSeconds = runSeconds;
      _clock.value = _frozenSeconds + runSeconds;
      // The opening and closing transitions end on the wall clock, not on a
      // frame count. When the last one has finished and the portal is still
      // dark, nothing changes any more: repaint once at its final state and
      // let go of the display-rate clock behind the static black disc.
      if (widget.isStart) return;
      if (_igniting() || _collapse() < 1.0) return;
      _stopClock();
      setState(() {});
    }, debugLabel: 'PortalGatewayCore');
    // The shared gate is read on the first didChangeDependencies, which runs
    // before the first frame: nothing ever ticks without its approval.
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The inherited notifiers drive stop/start and the static paint state
    // synchronously: a hidden app produces no frames, so neither the ticker
    // nor the blur layer may wait for a rebuild to react.
    final listenable = PortalVisualFocusScope.activeListenableOf(context);
    if (!identical(listenable, _focusListenable)) {
      _focusListenable?.removeListener(_syncTicker);
      _focusListenable = listenable;
      _focusListenable?.addListener(_syncTicker);
    }
    final visual = PortalVisualFocusScope.visualStateListenableOf(context);
    if (!identical(visual, _visualListenable)) {
      _visualListenable?.removeListener(_onVisualStateChanged);
      _visualListenable = visual;
      _visualListenable?.addListener(_onVisualStateChanged);
    }
    _visualState = visual?.value ?? PortalVisualState.dimmed;
    _syncTicker();
  }

  /// Repaints only when the paint state changes. Held is a silent freeze of
  /// the last frame: no rebuild, no blur swap, no new visual layer. The one
  /// exception is hidden -> held: hidden had painted nothing at all, so it
  /// must rebuild the still disc instead of leaving the empty placeholder.
  void _onVisualStateChanged() {
    final next = _visualListenable?.value ?? PortalVisualState.dimmed;
    if (next == _visualState) return;
    final previous = _visualState;
    _visualState = next;
    if (!mounted) return;
    if (next == PortalVisualState.held &&
        previous != PortalVisualState.hidden) {
      return;
    }
    setState(() {});
  }

  _SpaceField _space = _SpaceField.generate(math.Random());

  @override
  void didUpdateWidget(PortalGatewayCore oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isStart && !oldWidget.isStart) {
      _space = _SpaceField.generate(math.Random());
      // A new portal opening gets a new constellation, including its planets.
      // Individual subsequent flybys also vary by epoch in the painter.
      // The successful opening has its own tactile confirmation.  It is kept
      // here (at the actual state transition), rather than only on the tap,
      // so a delayed engine start still feels alive.
      HapticFeedback.heavyImpact();
    }
    _syncTicker();
  }

  /// Whether the gate plus the widget's own phase demand a running clock.
  bool _wantsTicks() =>
      (_focusListenable?.value ?? false) &&
      !widget.suspended &&
      (widget.isStart || _igniting() || _collapse() < 1.0);

  /// Runs the endless clock only while there is something to animate: a lit
  /// portal, the opening ignition, or the closing collapse. A dark, idle hole
  /// is a still picture and must not burn a frame every refresh tick. The
  /// shared scope covers app foreground, desktop window visibility and focus,
  /// the active dashboard and reduced motion, so this state keeps no window
  /// or lifecycle bookkeeping of its own.
  void _syncTicker() {
    final ticker = _ticker;
    if (ticker == null) return;
    final wanted = _wantsTicks();
    if (wanted && !ticker.isActive) {
      ticker.start();
    } else if (!wanted && ticker.isActive) {
      _stopClock();
      // The wall clock keeps running while the gate is closed: repaint once
      // so an interrupted ignition or a closing iris lands on its terminal
      // frame instead of freezing mid-transition. An inactive Android app
      // (held) skips even that repaint: its last frame stays untouched.
      if (_visualState != PortalVisualState.held) setState(() {});
    }
  }

  /// Stops the endless clock while banking the phase it reached, so the next
  /// start continues from there instead of restarting the sky at zero.
  void _stopClock() {
    final ticker = _ticker;
    if (ticker == null) return;
    ticker.stop();
    _frozenSeconds += _runSeconds;
    _runSeconds = 0;
  }

  @override
  void dispose() {
    _focusListenable?.removeListener(_syncTicker);
    _visualListenable?.removeListener(_onVisualStateChanged);
    _ticker?.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final doorway = widget.spaceHeight != null;
    final dimensions = Size(widget.size, widget.spaceHeight ?? widget.size);
    final colorScheme = context.colorScheme;
    final portal = colorScheme.primary;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_visualState == PortalVisualState.hidden) {
      // A minimized/hidden window paints nothing at all: no sky, no blur
      // layer, no hidden raster. The state and banked clock phase survive.
      return SizedBox.fromSize(size: dimensions);
    }
    final Widget core;
    if (!widget.isStart) {
      // The requested off state: a red central power glyph inside the dark
      // disc, so it cannot be mistaken for ON.
      core = doorway
          ? const GlyphIcon(AppGlyphs.power, size: 38, color: Color(0xFFFF687A))
          : const m.Icon(
              m.Icons.power_settings_new,
              size: 38,
              color: Color(0xFFFF687A),
            );
    } else if (widget.suspended) {
      // An excluded Wi-Fi network suspends the tunnel: the Wi-Fi off glyph
      // must sit over the portal instead of the route mark.
      core = doorway
          ? const SizedBox.shrink()
          : const GlyphIcon(AppGlyphs.wifiOff, size: 34, fill: 1);
    } else if (doorway) {
      Widget readout(String value, {bool bold = false}) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          value,
          maxLines: 1,
          style: AppTextStyle.caption1
              .of(context)
              .copyWith(
                color: Colors.white,
                fontWeight: bold ? FontWeight.w700 : null,
                shadows: const [
                  Shadow(blurRadius: 4, color: Color(0xff00143d)),
                ],
              ),
        ),
      );
      core = Column(
        children: [
          if (widget.topText != null) readout(widget.topText!, bold: true),
          Expanded(
            child: Center(
              child:
                  widget.center ??
                  (widget.topText == null
                      ? readout(getTimeText(widget.runTime))
                      : const SizedBox.shrink()),
            ),
          ),
          if (widget.rateText != null)
            readout('${widget.connections} · ${widget.rateText}'),
        ],
      );
    } else if (widget.center != null) {
      core = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The session fact stays visible at the top even while the
          // connected group's own art sits in the centre.
          if (widget.topText != null) ...[
            Text(
              widget.topText!,
              style: AppTextStyle.headline
                  .of(context, emphasized: true)
                  .copyWith(
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.96),
                  ),
            ),
            const SizedBox(height: 4),
          ],
          widget.center!,
          if (widget.rateText != null) ...[
            const SizedBox(height: 4),
            Text(
              '${widget.connections} · ${widget.rateText}',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: Colors.white.withValues(alpha: 0.7)),
            ),
          ],
        ],
      );
    } else {
      core = Text(
        widget.topText ?? getTimeText(widget.runTime),
        // The text sits on the dark sky, not on the page: on a light theme the
        // theme's own text colour would be black on black. The session line is
        // a compact caption so long byte totals stay inside the disc.
        style:
            (widget.topText != null
                    ? AppTextStyle.headline
                          .of(context, emphasized: true)
                          .copyWith(fontWeight: FontWeight.w700)
                    : AppTextStyle.title3.of(context))
                .copyWith(color: Colors.white.withValues(alpha: 0.96)),
      );
    }
    final opening = doorway
        ? PortalGlyph(Offset.zero & dimensions).opening
        : null;
    final gateway = AnimatedBuilder(
      animation: _clock,
      builder: (context, child) {
        final t = reduced ? 0.0 : _clock.value;
        final painter = _GatewayPainter(
          doorway: doorway,
          portal: portal,
          turn: t,
          active: widget.isStart || _igniting(),
          intensity: widget.intensity,
          space: _space,
          ignite: _ignite(),
          collapse: _collapse(),
        );
        if (doorway) return CustomPaint(painter: painter, child: child);
        final pulse = reduced ? 1.0 : 0.97 + 0.05 * _pulseWave(t);
        return Transform.scale(
          scale: pulse,
          child: CustomPaint(
            painter: painter,
            child: Center(
              child: IconTheme.merge(
                data: IconThemeData(color: Colors.white.withValues(alpha: 0.9)),
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: portal),
                  child: child!,
                ),
              ),
            ),
          ),
        );
      },
      child: opening == null
          ? core
          : Stack(
              children: [
                Positioned.fromRect(
                  rect: opening.deflate(8),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: opening.height * .08,
                    ),
                    child: Center(child: core),
                  ),
                ),
              ],
            ),
    );
    // A visible but unfocused window must not leave the sky sharply frozen:
    // while the gate is closed in the dimmed state the whole gateway is
    // rendered once through a static blur, so the portal reads as out of
    // focus instead of paused. One cheap raster: the clock is already
    // stopped, so ImageFiltered keeps a single still image and is dropped
    // again the moment focus returns. Held and hidden never blur: an
    // inactive app holds its last frame, a minimized window paints nothing.
    // A tunnel suspended by an excluded Wi-Fi network keeps its portal
    // running behind a blur, with the Wi-Fi off glyph on top (as before).
    final blurred =
        widget.suspended ||
        (_visualState == PortalVisualState.dimmed &&
            (widget.isStart || _igniting() || _collapse() < 1.0));
    final scene = blurred
        ? m.ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 1.6, sigmaY: 1.6),
            child: gateway,
          )
        : gateway;
    return SizedBox.fromSize(
      size: dimensions,
      child: opening != null && widget.isStart && widget.suspended
          ? Stack(
              fit: StackFit.expand,
              children: [
                scene,
                // Keep the reason for suspension legible over the blurred sky.
                Positioned.fromRect(
                  rect: opening,
                  child: const Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0x99160337),
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(9),
                        child: GlyphIcon(
                          AppGlyphs.wifiOff,
                          size: 34,
                          fill: 1,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : scene,
    );
  }

  double _sinceOpenedMs() {
    final openedAt = widget.openedAtMs;
    if (openedAt == null) return double.infinity;
    return (widget.nowMs() - openedAt).toDouble();
  }

  bool _igniting() => _sinceOpenedMs() < 900;

  double _ignite() => (_sinceOpenedMs() / 900).clamp(0.0, 1.0);

  /// 0 → 1 over 1.3 s after the switch-off moment. Wall clock, not widget state: the
  /// button subtree can be rebuilt while this runs and the animation must not jump.
  double _collapse() {
    final closedAt = widget.closedAtMs;
    if (closedAt == null) return 1;
    final elapsed = widget.nowMs() - closedAt;
    return (elapsed / 1300).clamp(0.0, 1.0);
  }

  /// Breathing on the endless clock: one breath per 2.5 seconds.
  double _pulseWave(double seconds) => math.sin(seconds * 0.8).abs();
}

class _GatewayPainter extends CustomPainter {
  const _GatewayPainter({
    required this.doorway,
    required this.portal,
    required this.turn,
    required this.active,
    required this.intensity,
    required this.space,
    required this.ignite,
    required this.collapse,
  });

  final bool doorway;
  final Color portal;
  final double turn;
  final bool active;
  final double intensity;
  final _SpaceField space;

  /// 0 → 1 over the first 0.9 s of an open portal; 1 means "fully open".
  final double ignite;

  /// 0 → 1 over the 1.3 s after the portal closes; 1 means fully closed.
  final double collapse;

  @override
  void paint(Canvas canvas, Size size) {
    if (doorway) {
      _paintDoorway(canvas, size);
      return;
    }
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;

    if (!active) {
      // The idle hole is drawn first and always, so the last frame of the closing iris
      // lands on exactly this picture. Earlier the hole was only painted after the
      // animation ended, and the two looked different: a visible pop.
      _paintHole(canvas, center, radius);
      if (collapse >= 1) return;
    }

    // A porthole into space: flat Material shapes, never the same sky twice.
    // While closing, the same sky is drawn inside an iris that shrinks to nothing, so
    // stopping is an animation rather than a picture swap.
    final closing = !active && collapse < 1;
    final skyR = closing
        ? math.max(1.0, (radius - 1) * (1 - collapse))
        : radius - 1;
    final skyRect = Rect.fromCircle(center: center, radius: skyR);
    _paintSky(canvas, skyRect, radius);
  }

  void _paintDoorway(Canvas canvas, Size size) {
    final glyph = PortalGlyph(Offset.zero & size);
    final aperture = glyph.opening;
    final closing = !active && collapse < 1;
    final power = active ? 1.0 : 1 - collapse;
    final frame = glyph.frame;

    // The white strokes remain solid over the circuit's endpoints. The
    // opening closes symmetrically between them, leaving a dark idle sky.
    canvas.drawPath(
      frame,
      Paint()
        ..color = Color.lerp(const Color(0xFF7144B0), Colors.white, power)!,
    );
    canvas.drawRect(aperture, Paint()..color = const Color(0xff09051c));
    if (active || closing) {
      final window = Rect.fromCenter(
        center: aperture.center,
        width: aperture.width * power,
        height: aperture.height,
      );
      _paintSky(
        canvas,
        aperture,
        aperture.longestSide / 2,
        frame: glyph.bounds,
        window: window,
      );
    }
    canvas.drawRect(
      Rect.fromLTRB(0, size.height - 2, size.width, size.height),
      Paint()
        ..color = Color.lerp(PortalPalette.violet, PortalPalette.cyan, power)!,
    );
  }

  /// Glowing inner edges and a few square reflections on the threshold.
  void _paintThreshold(Canvas canvas, Rect window, double pulse) {
    final glow = PortalPalette.cyan.withValues(alpha: .84 * pulse);
    final clear = PortalPalette.cyan.withValues(alpha: 0);
    final paint = Paint()
      ..shader = LinearGradient(
        colors: [glow, clear, clear, glow],
        stops: const [0, .09, .91, 1],
      ).createShader(window);
    canvas.drawRect(window, paint);
    paint.shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [glow, clear, clear, glow],
      stops: const [0, .065, .76, 1],
    ).createShader(window);
    canvas.drawRect(window, paint);
    paint.shader = null;
    final step = window.width / 22;
    for (var i = 0; i < 83; i++) {
      final x = i % 3 == 0 || i % 5 == 0
          ? i % 22
          : (i.isEven ? i % 3 : 21 - i % 3);
      final y = i % 3 == 0
          ? window.bottom - (i % 5 + 1) * step
          : window.top + _noise(i * 42.8) * window.height;
      paint.color = PortalPalette.cyan.withValues(
        alpha: (.56 + .3 * math.sin(turn * 1.5 + i)) * pulse,
      );
      canvas.drawRect(
        Rect.fromLTWH(window.left + x * step, y, step, step),
        paint,
      );
    }
  }

  void _paintSky(
    Canvas canvas,
    Rect skyRect,
    double radius, {
    Rect? frame,
    Rect? window,
  }) {
    final closing = !active && collapse < 1;
    final center = skyRect.center;
    final skyR = skyRect.longestSide / 2;
    canvas.save();
    if (window != null) {
      canvas.clipRect(window);
    } else {
      canvas.clipPath(Path()..addOval(skyRect));
    }
    final gradient = doorway
        ? const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF0055AF),
              Color(0xFF071762),
              Color(0xFF004DAD),
              Color(0xFF00CFF4),
            ],
            stops: [0, .44, .75, 1],
          )
        : const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF080B18), Color(0xFF0D0A1E), Color(0xFF02030A)],
          );
    final sky = Paint()..shader = gradient.createShader(skyRect);
    canvas.drawRect(skyRect, sky);

    for (final nebula in space.nebulae) {
      // Nebulae drift gently around their base spot on the endless clock,
      // so the colour pools breathe instead of sitting pinned to the sky.
      final drift = PortalSkyGeometry.nebulaSpot(
        x: nebula.x,
        y: nebula.y,
        phase: nebula.phase,
        speed: nebula.speed,
        amplitude: nebula.amplitude,
        turn: turn,
      );
      final spot = Offset(
        center.dx + drift.dx * skyR * 0.8,
        center.dy + drift.dy * skyR * 0.8,
      );
      final paint = Paint()
        ..shader =
            RadialGradient(
              colors: [
                nebula.color.withValues(alpha: 0.22),
                nebula.color.withValues(alpha: 0.0),
              ],
            ).createShader(
              Rect.fromCircle(center: spot, radius: nebula.radius * skyR),
            );
      canvas.drawCircle(spot, nebula.radius * skyR, paint);
    }

    // Everything drifts outward from the centre: depth maps to radius, so the sky
    // flies at the viewer instead of cutting to another frame.  `epoch` gives a
    // traveller a fresh heading on every pass through the porthole.  That makes
    // this an endlessly generated field, not a short movie played in a loop.
    final flow = turn * 0.5;

    // Depth layering: some of the sky passes in front of a planet, some behind it.
    void paintStars(bool front, {bool outside = false}) {
      for (final star in space.stars.where((s) => s.front == front)) {
        if (outside && (!star.escapes || closing)) continue;
        final phase = star.z + flow * star.speed;
        final epoch = phase.floorToDouble();
        final z = phase - epoch;
        final angle =
            star.angle + (_noise(star.seed + epoch * 17.31) - 0.5) * 0.9;
        final dx = math.cos(angle);
        final dy = math.sin(angle);
        // The doorway's outer corners are further away than its opening.
        // Scale the marked trajectories to reach the page in every direction.
        final starR = frame != null && star.escapes && !closing
            ? math.min(
                frame.width / 2 / dx.abs(),
                (dy < 0 ? center.dy : frame.bottom - center.dy) / dy.abs(),
              )
            : skyR;
        final distance = PortalSkyGeometry.starRadius(
          skyRadius: starR,
          depth: z,
          escapes: star.escapes && !closing,
        );
        final offset = Offset(
          center.dx + dx * distance,
          center.dy + dy * distance,
        );
        // Escaping stars keep their light through the rim; only fade near
        // the end of their journey, already far out on the page.
        final edge = math.min(
          1.0,
          (1.0 - z) / (star.escapes && !closing ? 0.035 : 0.08),
        );
        final twinkle = 0.55 + 0.45 * math.sin(turn * 4.5 + angle * 9);
        final light = doorway ? 0.3 + intensity * .15 : 0.15;
        final alpha = ((light + 0.85 * z) * edge * twinkle).clamp(0.0, 1.0);

        // Motion blur: the trail is the distance the star covered in the last
        // instant, so fast near stars streak and slow far ones stay points.
        // Two feathered, shader-free strokes keep the streak cheap: no
        // per-star gradient objects, just stepped alpha on plain paints.
        final beforePhase = star.z + (flow - 0.075) * star.speed;
        final zBefore = beforePhase - beforePhase.floorToDouble();
        if (beforePhase.floorToDouble() == epoch) {
          final previousDistance = PortalSkyGeometry.starRadius(
            skyRadius: starR,
            depth: zBefore,
            escapes: star.escapes && !closing,
          );
          final trail = distance - previousDistance;
          if (trail > 0.6) {
            final tail = Offset(
              center.dx + dx * (distance - trail),
              center.dy + dy * (distance - trail),
            );
            canvas.drawLine(
              tail,
              offset,
              Paint()
                ..strokeWidth = star.size * (1.4 + z * 2.4)
                ..strokeCap = StrokeCap.round
                ..color = Colors.white.withValues(alpha: alpha * 0.10),
            );
            canvas.drawLine(
              tail,
              offset,
              Paint()
                ..strokeWidth = star.size * (0.3 + z * 1.3)
                ..strokeCap = StrokeCap.round
                ..color = Colors.white.withValues(alpha: alpha * 0.55),
            );
          }
        }

        canvas.drawCircle(
          offset,
          star.size * (0.35 + z * 1.7),
          Paint()..color = Colors.white.withValues(alpha: alpha),
        );
      }
    }

    void paintComets(bool front) {
      for (final comet in space.comets.where((c) => c.front == front)) {
        final cometPhase = turn * 0.14 + comet.offset;
        final cometEpoch = PortalSkyGeometry.cometEpoch(
          offset: comet.offset,
          turn: turn,
        );
        final progress = cometPhase - cometEpoch;
        // The whole path — entry spot and travel direction — rotates into a
        // fresh rim sector on every epoch, so a comet never enters through
        // the same edge twice in a row.
        final path = PortalSkyGeometry.cometPath(
          seed: comet.seed,
          epoch: cometEpoch,
          x: comet.x,
          y: comet.y,
          dx: comet.dx,
          dy: comet.dy,
        );
        final head = Offset(
          center.dx + (path.start.dx + path.direction.dx * progress) * radius,
          center.dy + (path.start.dy + path.direction.dy * progress) * radius,
        );
        final tail = Offset(
          head.dx - path.direction.dx * radius * 0.22,
          head.dy - path.direction.dy * radius * 0.22,
        );
        final mid = Offset((tail.dx + head.dx) / 2, (tail.dy + head.dy) / 2);
        final fade = math.sin(progress * math.pi);
        // A shader-free tapered tail: two stepped strokes, no gradient object.
        canvas.drawLine(
          tail,
          mid,
          Paint()
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round
            ..color = comet.color.withValues(alpha: 0.30 * fade),
        );
        canvas.drawLine(
          mid,
          head,
          Paint()
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round
            ..color = comet.color.withValues(alpha: 0.85 * fade),
        );
        canvas.drawCircle(
          head,
          2.4,
          Paint()..color = Colors.white.withValues(alpha: fade),
        );
      }
    }

    paintStars(false);
    paintComets(false);

    // The full constellation, not just the visible subset, fixes each
    // flyby's heading and identity. Another planet leaving cannot move it.
    for (var index = 0; index < space.planets.length; index++) {
      final planet = space.planets[index];
      final flyby = PortalSkyGeometry.planetFlyby(
        planets: space.planets,
        index: index,
        turn: turn,
        skyRadius: skyR,
      );
      if (!flyby.visible) continue;
      drawPortalPlanet(
        canvas,
        center: center + flyby.center,
        radius: flyby.radius,
        color: _SpaceField._palette[flyby.color],
        ring: PortalSkyGeometry.planetHasRing(planet.seed, flyby.epoch),
        rotation: -0.42 + flyby.heading + turn * planet.speed * 0.23,
        craters: 1 + (_noise(planet.seed + flyby.epoch * 3.73) * 3).floor(),
      );
    }

    paintStars(true);

    if (window != null) {
      paintComets(true);
      if (ignite < 1) {
        final flash = PortalPalette.cyan.withValues(alpha: 1 - ignite);
        canvas.drawRect(
          skyRect,
          Paint()..color = flash.withValues(alpha: .36 * (1 - ignite)),
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: center,
            width: skyRect.width * ignite,
            height: skyRect.height,
          ),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = flash,
        );
      }
      _paintThreshold(canvas, window, .9 + .1 * math.sin(turn * 2.4));
      canvas.restore();
    } else {
      if (ignite < 1) {
        // Opening: a shock ring runs out from the core and the sky brightens, so the
        // moment of connection is visible instead of merely being "on".
        final e = ignite;
        canvas.drawCircle(
          center,
          radius * (0.15 + 0.85 * e),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4 * (1 - e) + 0.6
            ..color = portal.withValues(alpha: 0.75 * (1 - e)),
        );
        canvas.drawCircle(
          center,
          radius,
          Paint()..color = portal.withValues(alpha: 0.22 * (1 - e)),
        );
      }

      canvas.restore();

      if (closing) {
        // The iris edge: a bright contracting ring where the sky is being cut off.
        canvas.drawCircle(
          center,
          skyR,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4 * (1 - collapse) + 0.8
            ..color = portal.withValues(alpha: 0.55 + 0.35 * (1 - collapse)),
        );
        canvas.drawCircle(
          center,
          skyR + 6 * collapse,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = portal.withValues(alpha: 0.25 * (1 - collapse)),
        );
      }

      // The porthole frame stays, so the sky still reads as the portal.
      canvas.drawCircle(
        center,
        radius - 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = portal.withValues(alpha: 0.55),
      );
    }
    if (!closing) {
      // Only marked stars leave the sky. The white frame occludes them
      // until they emerge on the page, keeping the three strokes solid.
      final outside = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Rect.fromCircle(center: center, radius: radius * 3));
      if (frame == null) {
        outside.addOval(skyRect);
      } else {
        outside.addRect(frame);
      }
      canvas.save();
      canvas.clipPath(outside);
      paintStars(false, outside: true);
      paintStars(true, outside: true);
      canvas.restore();
    }
  }

  void _paintHole(Canvas canvas, Offset center, double radius) {
    final hole = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFF000000), Color(0xFF06070B), Color(0xFF2A3038)],
        stops: [0.0, 0.72, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, hole);
    // The off state wears a neutral grey outline around the red power glyph,
    // so it can never be mistaken for a lit portal.
    canvas.drawCircle(
      center,
      radius - 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF727A86),
    );
  }

  @override
  bool shouldRepaint(_GatewayPainter oldDelegate) =>
      oldDelegate.turn != turn ||
      oldDelegate.active != active ||
      oldDelegate.portal != portal ||
      oldDelegate.doorway != doorway ||
      (doorway && oldDelegate.intensity != intensity) ||
      oldDelegate.space != space ||
      oldDelegate.ignite != ignite ||
      oldDelegate.collapse != collapse;
}

/// Immutable seed for one planet across all of its flybys.
typedef PortalSkyPlanet = ({double angle, double z, double speed, double seed});
typedef _Star = ({
  double angle,
  double z,
  double speed,
  double size,
  double seed,
  bool front,
  bool escapes,
});
typedef _Comet = ({
  double x,
  double y,
  double dx,
  double dy,
  double offset,
  Color color,
  double seed,
  bool front,
});
typedef _Nebula = ({
  double x,
  double y,
  double radius,
  Color color,
  double phase,
  double speed,
  double amplitude,
});

/// A randomly generated sky for the portal. Stars and planets carry their own depth and
/// speed and travel toward the viewer, so the picture flows instead of cutting to a new
/// frame. Coordinates are in units of the portal radius.
class _SpaceField {
  const _SpaceField({
    required this.stars,
    required this.planets,
    required this.comets,
    required this.nebulae,
  });

  final List<_Star> stars;
  final List<PortalSkyPlanet> planets;
  final List<_Comet> comets;
  final List<_Nebula> nebulae;

  static const _palette = [
    Color(0xFF7C6CF6),
    Color(0xFF54C7E8),
    Color(0xFFE8A25C),
    Color(0xFF9BE8C4),
    Color(0xFFE86C9B),
  ];

  static _SpaceField generate(math.Random random) {
    double unit() => random.nextDouble() * 2 - 1;
    double angle() => random.nextDouble() * math.pi * 2;

    final stars = <_Star>[
      for (var i = 0; i < 112; i++)
        (
          angle: angle(),
          z: random.nextDouble(),
          speed: 0.22 + random.nextDouble() * 1.25,
          size: 0.4 + random.nextDouble() * 1.2,
          seed: random.nextDouble() * 10000,
          front: random.nextDouble() < 0.28,
          // Exactly half escape for every newly generated constellation.
          escapes: i.isEven,
        ),
    ];

    // One planet, sometimes two — half a cycle apart. Never a parade.
    final planetCount = 1 + (random.nextDouble() < 0.5 ? 1 : 0);
    final planets = <PortalSkyPlanet>[
      for (var i = 0; i < planetCount; i++)
        (
          angle: angle(),
          // Staggered so one is always on its way in while another passes by.
          z: i / planetCount + random.nextDouble() * 0.08,
          speed: 0.5 + random.nextDouble() * 0.5,
          seed: random.nextDouble() * 10000,
        ),
    ];

    final comets = <_Comet>[
      for (var i = 0; i < 2; i++)
        (
          x: unit() * 0.9,
          y: unit() * 0.9,
          dx: (random.nextDouble() * 1.2 + 0.5) * (random.nextBool() ? 1 : -1),
          dy: (random.nextDouble() * 1.2 + 0.5) * (random.nextBool() ? 1 : -1),
          offset: random.nextDouble(),
          color: _palette[random.nextInt(_palette.length)],
          seed: random.nextDouble() * 10000,
          front: random.nextBool(),
        ),
    ];

    // Restrained nebulae, not cloud bands: soft colour pools the stars drift
    // through, kept at the same low detail as the rest of the sky. Each one
    // sways slowly around its base spot on its own phase.
    final nebulae = <_Nebula>[
      for (var i = 0; i < 3; i++)
        (
          x: unit() * 0.7,
          y: unit() * 0.7,
          radius: 0.35 + random.nextDouble() * 0.35,
          color: _palette[random.nextInt(_palette.length)],
          phase: random.nextDouble() * math.pi * 2,
          speed: PortalSkyGeometry.nebulaMinSpeed + random.nextDouble() * 0.05,
          amplitude:
              PortalSkyGeometry.nebulaMinAmplitude + random.nextDouble() * 0.05,
        ),
    ];

    return _SpaceField(
      stars: stars,
      planets: planets,
      comets: comets,
      nebulae: nebulae,
    );
  }
}

/// Pure deterministic per-epoch motion contracts for the portal sky.
///
/// Every epoch-varying quantity the painter draws is derived here, so the
/// motion contracts can be tested from a seed without rendering a frame:
///
///  * a comet's whole path rotates by one of [cometSectorCount] rim sectors
///    per epoch, advancing [cometSectorStride] sectors each pass, so it
///    enters through a different edge every epoch and visits every sector
///    over one cycle;
///  * a planet's heading rotates the same way, so consecutive flybys cross
///    the sky in clearly different directions; [resolvePlanetHeading] keeps
///    the pair apart at the start of each flyby without moving either when
///    its neighbour leaves;
///  * a planet's palette colour advances by [planetColorStride] (mod
///    [planetPaletteLength]) and its size by [planetSizeStride] (mod
///    [planetSizeCount]) per flyby, so a planet never repeats its own look
///    on the next pass; [resolvePlanetIdentity] separates the pair at flyby
///    start without changing the survivor when its neighbour leaves;
///  * [nebulaSpot] sways a nebula slowly around its base spot — gentle
///    motion that never leaves the rim.
abstract final class PortalSkyGeometry {
  /// Quadratic perspective used by both the head and its motion-blur tail.
  /// Escaping stars cross the rim around depth 0.79 and keep flying outward.
  static double starRadius({
    required double skyRadius,
    required double depth,
    required bool escapes,
  }) => skyRadius * (escapes ? 1.65 : 0.98) * depth * depth;

  static const cometSectorCount = 8;
  static const cometSectorStride = 3;
  static const planetSectorCount = 8;
  static const planetSectorStride = 3;
  static const planetPaletteLength = 5;
  static const planetColorStride = 2;
  static const planetSizeCount = 4;
  static const planetSizeStride = 1;
  static const nebulaMinSpeed = 0.13; // radians per second
  static const nebulaMinAmplitude = 0.18; // portal-radius units

  /// Geometry for one flyby, relative to the porthole centre. A planet's
  /// heading and appearance resolve against the constellation as it stood
  /// at the start of this planet's own epoch, never against a changing set
  /// of currently visible neighbours. The sky generates at most two planets.
  static ({
    Offset center,
    double radius,
    double heading,
    int color,
    int size,
    int epoch,
    bool visible,
  })
  planetFlyby({
    required List<PortalSkyPlanet> planets,
    required int index,
    required double turn,
    required double skyRadius,
  }) {
    final planet = planets[index];
    const depthRate = 0.135;
    final phase = planet.z + turn * depthRate * planet.speed;
    final epoch = epochOf(phase);
    final depth = phase - epoch;
    final startTurn = (epoch - planet.z) / (depthRate * planet.speed);
    final takenHeadings = <double>[];
    final takenIdentities = <({int color, int size})>[];
    for (final other in planets) {
      if (other.seed >= planet.seed) continue;
      final otherEpoch = epochOf(other.z + startTurn * depthRate * other.speed);
      takenHeadings.add(
        other.angle + planetHeadingRotation(other.seed, otherEpoch),
      );
      takenIdentities.add((
        color: planetColorIndex(other.seed, otherEpoch),
        size: planetSizeIndex(other.seed, otherEpoch),
      ));
    }
    final heading = resolvePlanetHeading(
      heading: planet.angle + planetHeadingRotation(planet.seed, epoch),
      taken: takenHeadings,
    );
    final identity = resolvePlanetIdentity(
      color: planetColorIndex(planet.seed, epoch),
      size: planetSizeIndex(planet.seed, epoch),
      taken: takenIdentities,
    );
    // The full-size disc (including its optional ring) clears the rim before
    // depth wraps. Only the distant entry is eased in; exit never shrinks.
    final distance = skyRadius * 1.5 * depth * depth;
    final radius =
        skyRadius *
        planetBaseRadius(identity.size) *
        (0.35 + depth * 2.1) *
        math.min(1.0, depth / 0.06);
    return (
      center: Offset(
        math.cos(heading) * distance,
        math.sin(heading) * distance,
      ),
      radius: radius,
      heading: heading,
      color: identity.color,
      size: identity.size,
      epoch: epoch,
      visible: radius > 0.01,
    );
  }

  /// 0-based rotating sector for [epoch], advancing [stride] per epoch so
  /// consecutive epochs are far apart and a full cycle visits every sector.
  static int sectorOf(double seed, int epoch, int count, int stride) {
    final start = (_noise(seed) * count).floor();
    return (start + epoch * stride) % count;
  }

  /// The epoch a comet's pass belongs to on the endless clock.
  static int cometEpoch({required double offset, required double turn}) =>
      (turn * 0.14 + offset).floor();

  /// The epoch of a depth phase: an epoch boundary is a pass boundary.
  static int epochOf(double phase) => phase.floor();

  /// The rotation applied to a comet's whole path in [epoch]. The entry
  /// spot and the travel direction rotate together, so the comet enters
  /// through a fresh edge on every pass while its shape never changes.
  static double cometPathRotation(double seed, int epoch) {
    final sector = sectorOf(seed, epoch, cometSectorCount, cometSectorStride);
    final wobble = (_noise(seed + epoch * 11.17) - 0.5) * 0.55;
    return sector * 2 * math.pi / cometSectorCount + wobble;
  }

  /// The rotated path of one comet pass: start spot and travel direction,
  /// in units of the portal radius.
  static ({Offset start, Offset direction}) cometPath({
    required double seed,
    required int epoch,
    required double x,
    required double y,
    required double dx,
    required double dy,
  }) {
    final rotation = cometPathRotation(seed, epoch);
    final s = math.sin(rotation);
    final c = math.cos(rotation);
    return (
      start: Offset(x * c - y * s, x * s + y * c),
      direction: Offset(dx * c - dy * s, dx * s + dy * c),
    );
  }

  /// The rotation applied to a planet's heading in [epoch]: a whole sector
  /// turn plus a small organic wobble, so consecutive flybys cross the sky
  /// in clearly different directions.
  static double planetHeadingRotation(double seed, int epoch) {
    final sector = sectorOf(seed, epoch, planetSectorCount, planetSectorStride);
    final wobble = (_noise(seed + epoch * 5.73) - 0.5) * 0.35;
    return sector * 2 * math.pi / planetSectorCount + wobble;
  }

  /// Palette index (0..[planetPaletteLength]) of a planet flyby. Advancing
  /// by [planetColorStride] per epoch means a planet never repeats its own
  /// colour on the next pass, and every colour returns over a full cycle.
  static int planetColorIndex(double seed, int epoch) =>
      ((_noise(seed + 17.3) * planetPaletteLength).floor() +
          epoch * planetColorStride) %
      planetPaletteLength;

  /// Size step (0..[planetSizeCount]) of a planet flyby. Advancing by
  /// [planetSizeStride] per epoch means a planet never repeats its own size
  /// on the next pass.
  static int planetSizeIndex(double seed, int epoch) =>
      ((_noise(seed + 41.7) * planetSizeCount).floor() +
          epoch * planetSizeStride) %
      planetSizeCount;

  /// The discrete base radius a size step maps to, inside the same range
  /// the sky always used.
  static double planetBaseRadius(int sizeIndex) => 0.05 + sizeIndex * 0.02;

  /// Whether a flyby wears the Saturn ring.
  static bool planetHasRing(double seed, int epoch) =>
      _noise(seed + epoch * 5.67) > 0.52;

  /// Steps a flyby's colour and size forward until they differ from every
  /// identity in [taken]. The caller feeds planets in a fixed order (seed
  /// order), so one frame always resolves the same way: two planets that
  /// would have matched visibly never do.
  static ({int color, int size}) resolvePlanetIdentity({
    required int color,
    required int size,
    required List<({int color, int size})> taken,
  }) {
    var c = color % planetPaletteLength;
    var s = size % planetSizeCount;
    while (taken.any((identity) => identity.color == c)) {
      c = (c + 1) % planetPaletteLength;
    }
    while (taken.any((identity) => identity.size == s)) {
      s = (s + 1) % planetSizeCount;
    }
    return (color: c, size: s);
  }

  /// Nudges [heading] until it is at least a quarter turn away from every
  /// heading in [taken], so two planets never fly near-parallel directions.
  static double resolvePlanetHeading({
    required double heading,
    required List<double> taken,
  }) {
    var resolved = _wrapTwoPi(heading);
    for (final other in taken) {
      if (angularDistance(resolved, other) < math.pi / 2) {
        resolved = _wrapTwoPi(other + math.pi / 2);
      }
    }
    return resolved;
  }

  /// Unsigned angular distance in radians, always within [0, pi].
  static double angularDistance(double a, double b) {
    final delta = (a - b).abs() % (2 * math.pi);
    return delta > math.pi ? 2 * math.pi - delta : delta;
  }

  /// A nebula's gently drifting spot for one moment of the endless clock,
  /// in units of the portal radius: a slow two-axis sway around its base.
  static Offset nebulaSpot({
    required double x,
    required double y,
    required double phase,
    required double speed,
    required double amplitude,
    required double turn,
  }) {
    final drift = turn * speed;
    return Offset(
      x + math.sin(drift + phase) * amplitude,
      y + math.cos(drift * 0.8 + phase) * amplitude,
    );
  }

  static double _wrapTwoPi(double value) {
    final wrapped = value % (2 * math.pi);
    return wrapped < 0 ? wrapped + 2 * math.pi : wrapped;
  }
}

/// Stable, allocation-free noise for the next generated fly-by.
double _noise(double value) {
  final n = math.sin(value * 127.1 + 311.7) * 43758.5453123;
  return n - n.floorToDouble();
}
