import 'dart:ui' as ui;

import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/ui/inherited.dart' show PageActivityScope;
import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:fl_clash/views/dashboard/portal_stage.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final fallback in [false, true]) {
    final renderer = fallback ? 'fallback' : 'shader';
    test('Space v3 $renderer paints standby, rail front and sweep', () async {
      ui.FragmentShader? shader;
      if (!fallback) {
        final program = await ui.FragmentProgram.fromAsset(
          'shaders/portal_space.frag',
        );
        shader = program.fragmentShader();
        addTearDown(shader.dispose);
      }
      Future<Color Function(int, int)> render(double power, {int ms = 0}) =>
          _render(
            power,
            shader: shader,
            time: Duration(milliseconds: ms),
          );

      final off = await render(0);
      expect(off(300, 330).r, greaterThan(off(300, 330).b));
      expect(off(168, 471).r, greaterThan(.9), reason: 'amber strip');
      expect(off(168, 471).b, lessThan(.45));
      if (!fallback) {
        expect(off(203, 330).r, greaterThan(.8), reason: 'protective rim');
        final breath = await render(0, ms: 950);
        expect(breath(207, 330).r, greaterThan(off(207, 330).r));
      }
      final rails = await render(.4);
      expect(rails(160, 445).r, greaterThan(.95));
      expect(rails(160, 150).r, lessThan(.7));
      final sweep = await render(.75);
      expect(sweep(300, 323).g, greaterThan(.8), reason: 'front at y=322.5');
      expect(sweep(300, 240).b, lessThan(.2));
      expect(sweep(300, 440).b, greaterThan(.65));
      final on = await render(1);
      expect(on(300, 140).computeLuminance(), 1);
      expect(on(300, 240).b, greaterThan(.5));
      expect(on(300, 494).g, greaterThan(.9));
    });
  }

  late ProviderContainer container;
  setUp(() {
    container = ProviderContainer();
    addTearDown(container.dispose);
  });

  Widget host({bool on = false, bool reduced = false, bool active = true}) =>
      UncontrolledProviderScope(
        container: container,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: PageActivityScope(
              isActive: active,
              child: PortalVisualFocusScope(
                child: Center(
                  child: PortalGatewayCore(
                    isStart: on,
                    suspended: false,
                    runTime: on ? 1000 : null,
                    spaceHeight: 168,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  final stage = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is PortalStagePainter,
  );
  PortalStagePainter frame(WidgetTester tester) =>
      tester.widget<CustomPaint>(stage).painter! as PortalStagePainter;

  testWidgets('Space v3 reduced motion snaps and disables both clocks', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(host());
    await tester.pump();
    expect(frame(tester).power, 0);
    await tester.pumpWidget(host(on: true));
    await tester.pump(const Duration(milliseconds: 450));
    expect(frame(tester).power, closeTo(.2, .001));
    await tester.pumpWidget(host(on: true, reduced: true));
    expect(frame(tester).power, 1);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(host(reduced: true));
    expect(frame(tester).power, 0);
    final time = frame(tester).time;
    await tester.pump(const Duration(seconds: 5));
    expect(frame(tester).time, time);
    await tester.pumpWidget(host(on: true, reduced: true));
    expect(frame(tester).power, 1);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Space v3 holds its last frame when the app is inactive', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(host(on: true));
    await tester.pump();
    await tester.pumpWidget(host());
    await tester.pump(const Duration(milliseconds: 660));
    final level = frame(tester).power;
    final time = frame(tester).time;
    expect(level, closeTo(.6, .001));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(seconds: 3));
    expect(frame(tester).time, time);
    expect(frame(tester).power, level);
    expect(find.byType(ImageFiltered), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(frame(tester).power, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Space v3 gates standby, transitions and powered frames', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final window = container.read(portalWindowVisualProvider.notifier);
    await tester.pumpWidget(host());
    await tester.pump();
    final initial = frame(tester).time;
    await tester.pump(const Duration(milliseconds: 200));
    expect(frame(tester).time, greaterThan(initial));
    expect(
      tester.binding.transientCallbackCount,
      0,
      reason: 'slow standby breath',
    );
    window.setFocused(false);
    await tester.pump();
    final frozen = frame(tester).time;
    await tester.pump(const Duration(seconds: 2));
    expect(frame(tester).time, frozen);
    expect(tester.binding.transientCallbackCount, 0);
    window.setFocused(true);
    await tester.pump();
    await tester.pumpWidget(host(on: true));
    await tester.pump(const Duration(milliseconds: 900));
    expect(frame(tester).power, closeTo(.4, .001));
    window.setVisible(false);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump();
    expect(stage, findsNothing);
    await tester.pump(const Duration(seconds: 5));
    window.setVisible(true);
    await tester.pump();
    await tester.pump();
    expect(frame(tester).power, 1);
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpWidget(host(on: true, active: false));
    final paused = frame(tester).time;
    await tester.pump(const Duration(seconds: 5));
    expect(frame(tester).time, paused);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Future<Color Function(int, int)> _render(
  double power, {
  required ui.FragmentShader? shader,
  required Duration time,
}) async {
  final recorder = ui.PictureRecorder();
  final clock = ValueNotifier(time);
  addTearDown(clock.dispose);
  PortalStagePainter(
    shader: shader,
    clock: clock,
    power: power,
  ).paint(Canvas(recorder), const Size.square(600));
  final picture = recorder.endRecording();
  final image = await picture.toImage(600, 600);
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  image.dispose();
  picture.dispose();
  return (int x, int y) {
    final i = 4 * (y * 600 + x);
    return Color.fromARGB(
      data.getUint8(i + 3),
      data.getUint8(i),
      data.getUint8(i + 1),
      data.getUint8(i + 2),
    );
  };
}
