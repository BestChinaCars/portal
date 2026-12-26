import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'portal_visual_focus.dart';

/// Only descendants of the Space hero use its dark palette. Dialogs and other
/// routes keep the app's selected brightness and ordinary controls.
class PortalSpaceScope extends InheritedWidget {
  const PortalSpaceScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PortalSpaceScope>() != null;

  @override
  bool updateShouldNotify(PortalSpaceScope oldWidget) => false;
}

/// The shader's 600 × 600 artboard has a 332 × 368 housing at (134, 127).
/// The housing fills the existing button, even when the circuit narrows it.
class PortalGlyph {
  PortalGlyph(this.bounds)
    : opening = Rect.fromLTRB(
        bounds.left + bounds.width * 67 / 332,
        bounds.top + bounds.height * 71 / 368,
        bounds.right - bounds.width * 67 / 332,
        bounds.bottom,
      );

  final Rect bounds;
  final Rect opening;

  Path get frame => Path()
    ..moveTo(bounds.left, bounds.bottom)
    ..lineTo(bounds.left, bounds.top)
    ..lineTo(bounds.right, bounds.top)
    ..lineTo(bounds.right, bounds.bottom)
    ..lineTo(opening.right, opening.bottom)
    ..lineTo(opening.right, opening.top)
    ..lineTo(opening.left, opening.top)
    ..lineTo(opening.left, opening.bottom)
    ..close();
}

/// Paint the entire scene behind the controls. The stage stays mounted when
/// connection changes insert or remove the circuit around the button.
class PortalStage extends StatefulWidget {
  const PortalStage({
    super.key,
    required this.gateSize,
    required this.powered,
    required this.suspended,
    required this.child,
  });

  final Size gateSize;
  final bool powered;
  final bool suspended;
  final Widget child;

  static double? powerOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PortalPower>()?.value;

  @override
  State<PortalStage> createState() => _PortalStageState();
}

/// Only the readout follows the power ramp. Ambient motion never rebuilds it.
class _PortalPower extends InheritedWidget {
  const _PortalPower(this.value, {required super.child});

  final double value;

  @override
  bool updateShouldNotify(_PortalPower oldWidget) => value != oldWidget.value;
}

class _PortalStageState extends State<PortalStage>
    with PortalVisualGateAware<PortalStage> {
  static const _onDuration = Duration(milliseconds: 2250);
  static const _offDuration = Duration(milliseconds: 1650);
  static const _standbyPeriod = Duration(milliseconds: 100);

  // The painter listens directly. Ambient motion never rebuilds the panel.
  final _clock = ValueNotifier(Duration.zero);
  late final _ticker = Ticker(_tick, debugLabel: 'Portal Space');
  ValueListenable<bool>? _active;
  Timer? _standby;
  ui.FragmentShader? _shader;
  bool _requested = false;
  bool _reducedMotion = false;
  bool _wasVisible = false;

  Duration _epoch = Duration.zero;
  Duration _since = Duration.zero;
  Duration _duration = Duration.zero;
  double _from = 0;
  double get _goal => widget.powered ? 1 : 0;
  late double _power = _goal;

  // Flutter caches the program by asset key. Each stage owns its mutable
  // shader and releases it on disposal. The vector painter covers loading
  // and renderers without runtime shader support.
  Future<void> _load() async {
    _requested = true;
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/portal_space.frag',
      );
      if (!mounted) return;
      _shader = program.fragmentShader();
    } catch (error) {
      debugPrint('Portal Space shader unavailable: $error');
      return;
    }
    if (portalGateOpen) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PortalVisualFocusScope.activeListenableOf(context);
    if (!identical(active, _active)) {
      _active?.removeListener(_sync);
      _active = active;
      _active?.addListener(_sync);
    }
    _reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // A held frame stays untouched. On return show the actual state once,
    // without replaying a transition that happened in the background.
    if (portalGateOpen && !_wasVisible) _power = _goal;
    _wasVisible = portalGateOpen;
    if (!_requested && portalGateOpen && _active != null) unawaited(_load());
    _sync();
  }

  @override
  void didUpdateWidget(PortalStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.powered != oldWidget.powered) {
      // PortalView.Scene.change interpolates linearly from the displayed
      // level, including when a second tap reverses an unfinished sweep.
      _from = _power;
      _since = _clock.value;
      _duration =
          (widget.powered ? _onDuration : _offDuration) *
          math.max(.12, (_goal - _from).abs());
    }
    _sync();
  }

  void _tick(Duration elapsed) {
    _clock.value = _epoch + elapsed;
    if (_power == _goal) return;
    final t = (_clock.value - _since).inMicroseconds / _duration.inMicroseconds;
    setState(() => _power = t >= 1 ? _goal : _from + (_goal - _from) * t);
    if (_power == 0 && !widget.powered) _sync();
  }

  void _sync() {
    // Stop both clocks synchronously, even when there is no next frame.
    final animate =
        (_active?.value ?? false) && !_reducedMotion && !widget.suspended;
    if (!animate && portalGateOpen) _power = _goal;
    final idle = animate && !widget.powered && _power == 0;
    if (!idle) {
      _standby?.cancel();
      _standby = null;
    }
    if (animate && !idle) {
      if (!_ticker.isActive) {
        _epoch = _clock.value;
        _ticker.start();
      }
    } else {
      _ticker.stop();
      if (idle) {
        // Match PortalView's low-frequency standby instead of requesting
        // display-rate frames just to breathe the red protective field.
        _standby ??= Timer.periodic(_standbyPeriod, (_) {
          _clock.value += _standbyPeriod;
        });
      }
    }
  }

  @override
  void dispose() {
    _active?.removeListener(_sync);
    _standby?.cancel();
    _ticker.dispose();
    _clock.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visual = PortalVisualFocusScope.visualStateOf(context);
    final gate = widget.gateSize;
    final blurred =
        widget.suspended ||
        (visual == PortalVisualState.dimmed && !portalGateOpen);
    final scene = CustomPaint(
      painter: PortalStagePainter(
        shader: _shader,
        clock: _clock,
        power: _power,
      ),
    );
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        if (visual != PortalVisualState.hidden)
          Positioned(
            top: -gate.height * 127 / 368,
            width: gate.width * 600 / 332,
            height: gate.height * 600 / 368,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: blurred
                    ? ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 1.6,
                          sigmaY: 1.6,
                        ),
                        child: scene,
                      )
                    : scene,
              ),
            ),
          ),
        _PortalPower(_power, child: widget.child),
      ],
    );
  }
}

class PortalStagePainter extends CustomPainter {
  PortalStagePainter({
    required this.shader,
    required this.clock,
    required this.power,
  }) : super(repaint: clock);

  final ui.FragmentShader? shader;
  final ValueListenable<Duration> clock;
  final double power;

  double get time =>
      clock.value.inMicroseconds / Duration.microsecondsPerSecond;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final effect = shader;
    if (effect != null) {
      effect
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, time)
        ..setFloat(3, power);
      canvas.drawRect(Offset.zero & size, Paint()..shader = effect);
      return;
    }
    canvas.save();
    canvas.scale(size.width / 600, size.height / 600);
    _paintFallback(canvas);
    canvas.restore();
  }

  @override
  bool shouldRepaint(PortalStagePainter oldDelegate) =>
      oldDelegate.shader != shader ||
      oldDelegate.clock != clock ||
      oldDelegate.power != power;

  // The fallback follows the same housing, red fade, travelling light and
  // bottom-up blue field, including during a reversal.
  void _paintFallback(Canvas canvas) {
    double ramp(double low, double high) {
      final t = ((power - low) / (high - low)).clamp(0.0, 1.0);
      return t * t * (3 - 2 * t);
    }

    final glyph = PortalGlyph(const Rect.fromLTRB(134, 127, 466, 495));
    final frame = glyph.frame;
    final opening = glyph.opening;
    final gate = ramp(.54, .96);
    final red = 1 - ramp(.24, .62);
    final front = 605 * ramp(.16, .76) - 65;
    final sweep = 495 - 345 * gate;
    final breath = .86 + .14 * math.sin(time * 1.65);
    final paint = Paint();
    final glow = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 19);
    canvas.drawPath(
      frame,
      glow
        ..color = Color.lerp(
          const Color(0x885964B7),
          const Color(0xFF8500FF),
          power,
        )!,
    );
    final rim = Color.fromRGBO(255, 24, 39, red * breath);
    canvas.drawRect(
      const Rect.fromLTRB(170, 495, 430, 526),
      glow..color = Color.lerp(rim, const Color(0xFF00BEFF), gate)!,
    );
    canvas.drawRect(opening, paint..color = const Color(0xFF160422));
    canvas.save();
    canvas.clipRect(opening);
    canvas.drawRect(
      opening,
      paint..color = rim.withValues(alpha: .14 * red * breath),
    );
    canvas.drawRect(
      opening,
      glow
        ..style = PaintingStyle.stroke
        ..strokeWidth = 22
        ..color = rim,
    );
    canvas.drawRect(
      opening.deflate(2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = rim,
    );
    if (gate > 0) {
      final field = Rect.fromLTRB(201, sweep, 399, 495);
      canvas.clipRect(field);
      canvas.drawRect(
        opening,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF04248F), Color(0xFF0085D4), Color(0xFF00F8FF)],
            stops: [0, .89, 1],
          ).createShader(opening),
      );
      final cyan = Paint()
        ..color = const Color(0xFF37FAFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5;
      canvas.drawCircle(const Offset(260, 246), 16, cyan);
      canvas.drawCircle(const Offset(374, 326), 55, cyan);
      canvas.drawLine(field.topLeft, field.topRight, cyan);
      for (var i = 0; i < 36; i++) {
        final age = (time * .45 + i * .17) % 1;
        canvas.drawRect(
          Rect.fromLTWH(201.0 + i * 43 % 193, 495 - age * 160, 5, 5),
          paint..color = Color.fromRGBO(0, 255, 255, 1 - age),
        );
      }
    }
    canvas.restore();
    canvas.drawPath(frame, paint..color = const Color(0xFF92939A));
    canvas.drawPath(
      frame,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = const Color(0xFF5C5962),
    );
    canvas.save();
    canvas.clipPath(frame);
    for (final x in [167.5, 432.5]) {
      canvas.drawRect(
        Rect.fromCenter(center: Offset(x, 471), width: 30, height: 6),
        paint..color = const Color(0xFFFFAA42),
      );
      final lit = Path()
        ..moveTo(x, 495)
        ..lineTo(x, math.max(162, 495 - front))
        ..relativeLineTo((x < 300 ? 1 : -1) * math.max(0, front - 333), 0);
      if (front > 0) {
        canvas.drawPath(
          lit,
          paint
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.miter
            ..strokeWidth = 74
            ..color = const Color(0xFFFFFFFF),
        );
        paint.style = PaintingStyle.fill;
      }
    }
    canvas.restore();
  }
}
