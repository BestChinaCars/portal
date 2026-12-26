import 'dart:io';
import 'dart:ui' as ui;

import '../../helpers/scratch_temp.dart';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart' show routedOutbound;
import 'package:fl_clash/core/portal_feed.dart' show FeedStrikes;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/theme_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/ip_quality.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/dashboard.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/dashboard/portal_direct_bus.dart';
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:fl_clash/views/dashboard/portal_stage.dart';
import 'package:fl_clash/views/theme.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/app_paths.dart';
import '../../helpers/glyph_finders.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

/// Pixel proof on the real hero layout: the ordinary card's wire runs
/// horizontally from its side centre to the viewport edge, the DIRECT
/// aggregate card's wire drops down then runs right to the viewport edge,
/// and nothing rises toward the header row. PNGs land in build/ui-proof/.
class _RecordingSetupAction extends SetupAction {
  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) {
    ref.read(runTimeProvider.notifier).value = running ? 1 : null;
    return Future.value(true);
  }
}

class _Ips extends OutboundIpProbe {
  @override
  void refresh(Iterable<String> targets) {}

  @override
  RoutedProbeState<String, IpInfo> build() => const RoutedProbeState({
    routedOutbound: ProbeEntry(
      phase: ProbePhase.fresh,
      value: IpInfo(ip: '203.0.113.9', countryCode: 'GB'),
    ),
  });

  @override
  void watch(String target) {}

  @override
  void unwatch(String target) {}
}

Group _group(String name) => Group(
  type: GroupType.Selector,
  name: name,
  hidden: false,
  now: '🇫🇮 Finland',
  all: const [
    Proxy(name: '🇪🇺 Auto-select', type: 'vless'),
    Proxy(name: '🇪🇪 Estonia', type: 'vless'),
    Proxy(name: '🇫🇮 Finland', type: 'vless'),
    Proxy(name: '🇩🇪 Germany', type: 'vless'),
    Proxy(name: '🇳🇱 Netherlands', type: 'vless'),
    Proxy(name: '🇵🇱 Poland', type: 'vless'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Use real glyphs in the review images. Ahem renders text as blocks.
    final font = Platform.environment['PORTAL_PROOF_FONT'];
    final loader = FontLoader('Roboto')
      ..addFont(
        font == null
            ? rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf')
            : File(
                font,
              ).readAsBytes().then((data) => ByteData.sublistView(data)),
      );
    await loader.load();
    final flags = FontLoader('Twemoji')
      ..addFont(rootBundle.load('assets/fonts/Twemoji.Mozilla.ttf'));
    await flags.load();
    final home = scratchTempDir('bus-proof');
    addTearDown(() => trashDir(home));
    await useAppPaths(home);
  });

  Future<ui.Image> capturePng(
    WidgetTester tester,
    RenderRepaintBoundary boundary,
    double ratio,
    String name,
  ) async {
    final image = (await tester.runAsync(() async {
      final captured = await boundary.toImage(pixelRatio: ratio);
      final bytes = await captured.toByteData(format: ui.ImageByteFormat.png);
      final dir = Directory('build/ui-proof')..createSync(recursive: true);
      File(
        '${dir.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      return captured;
    }))!;
    addTearDown(image.dispose);
    return image;
  }

  testWidgets('Space can be selected and left from Russian theme settings', (
    tester,
  ) async {
    const size = Size(432, 910.5);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        viewSizeProvider.overrideWithBuild((_, _) => size),
        themeSettingProvider.overrideWithBuild(
          (_, _) => defaultThemeProps.copyWith(
            themeMode: ThemeMode.dark,
            style: ThemeStyle.enhanced,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, ref, _) => TestApp(
            locale: const Locale('ru'),
            themeMode: ThemeMode.dark,
            darkTheme: watchAppTheme(ref, Brightness.dark),
            child: const RepaintBoundary(
              key: ValueKey('theme-proof'),
              child: ThemeView(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final classic = container.read(themeSettingProvider);
    ColorScheme chrome() =>
        Theme.of(tester.element(find.text('Режим темы'))).colorScheme;
    final originalColors = chrome();
    await Scrollable.ensureVisible(
      tester.element(find.text('Portal Space')),
      alignment: .42,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Portal Space'));
    await tester.pumpAndSettle();
    expect(
      container.read(themeSettingProvider),
      classic.copyWith(style: ThemeStyle.space),
    );
    expect(chrome().surface, const Color(0xff160337));
    expect(find.text('FLClashX'), findsOneWidget);
    expect(find.text('Portal Classic'), findsOneWidget);
    await capturePng(
      tester,
      tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('theme-proof')),
      ),
      2,
      'space-settings-432',
    );
    await tester.tap(find.text('Portal Classic'));
    await tester.pumpAndSettle();
    expect(container.read(themeSettingProvider), classic);
    expect(chrome(), originalColors);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final style in [ThemeStyle.enhanced, ThemeStyle.space]) {
    final space = style == ThemeStyle.space;
    testWidgets(
      '$style ordinary wires reach the viewport edge and the DIRECT wire drops down then right',
      (tester) async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        addTearDown(() {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        });
        for (final size in [
          if (space) const Size(432, 910.5),
          const Size(450, 900),
          const Size(1280, 800),
        ]) {
          const profile = Profile(
            id: 1,
            type: ProfileType.url,
            url: 'https://sub.example.com/abc',
            label: 'P1',
            autoUpdateDuration: Duration.zero,
            providerHeaders: {},
          );
          final now = DateTime.now();
          final container = ProviderContainer(
            overrides: [
              portalFilterClockProvider.overrideWithValue(() => now),
              initProvider.overrideWithBuild((_, _) => true),
              panelLogoPathProvider.overrideWith((_, _) async => null),
              profilesProvider.overrideWith(() => TestProfiles([profile])),
              outboundIpProbeProvider.overrideWith(_Ips.new),
              ipQualityProvider.overrideWith(
                (_, ip) async => IpQuality(
                  ip: ip,
                  source: IpQualitySource.ipInfo,
                  type: IpType.residential,
                  organization: 'Example',
                  asn: 64500,
                ),
              ),
              setupActionProvider.overrideWith(_RecordingSetupAction.new),
              excludeSSIDsProvider.overrideWithValue(const ['Demo Wi-Fi']),
              viewSizeProvider.overrideWithBuild((_, _) => size),
              portalAvailabilityProvider.overrideWith(
                (ref) => (
                  engine: (
                    available: true,
                    strikes: const FeedStrikes(),
                    reason: '',
                  ),
                  xray: (
                    available: true,
                    strikes: const FeedStrikes(),
                    reason: '',
                  ),
                ),
              ),
            ],
          );
          addTearDown(container.dispose);
          globalState.container = container;
          container
              .read(themeSettingProvider.notifier)
              .update((props) => props.copyWith(style: style));
          container.listen(currentProfileIdProvider, (_, _) {});
          container.read(currentProfileIdProvider.notifier).value = profile.id;
          container.listen(groupsProvider, (_, _) {});
          container.read(groupsProvider.notifier).value = indexGroupMembers([
            _group('Media'),
            _group('Chat'),
          ]);
          container.read(runTimeProvider.notifier).value = 1;
          container
              .read(patchClashConfigProvider.notifier)
              .update((state) => state.copyWith(mode: Mode.rule));
          final sink = container.read(portalFlowProvider.notifier);
          sink.onRequest(
            TrackerInfo(
              id: 'direct-a',
              start: now,
              metadata: const Metadata(),
              chains: const ['DIRECT', 'Media'],
              rule: 'MATCH',
              rulePayload: '',
            ),
            now.subtract(const Duration(seconds: 1)),
          );
          sink.onRequest(
            TrackerInfo(
              id: 'portal-b',
              start: now,
              metadata: const Metadata(),
              chains: const ['🇫🇮 Finland', 'Chat'],
              rule: 'MATCH',
              rulePayload: '',
            ),
            now.subtract(const Duration(seconds: 1)),
          );
          sink.onTraffic({
            'direct-a': (upload: 4096, download: 2048),
            'portal-b': (upload: 1024, download: 0),
          }, now);

          final ratio = size.width == 432 ? 2.0 : 1.0;
          tester.view.physicalSize = size * ratio;
          tester.view.devicePixelRatio = ratio;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const TestApp(
                locale: Locale('en'),
                child: Scaffold(
                  body: RepaintBoundary(
                    key: ValueKey('portal-proof'),
                    child: SizedBox.expand(
                      child: PortalVisualFocusScope(child: DashboardView()),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pump(const Duration(milliseconds: 500));

          final busPaint = find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint &&
                widget.painter is PortalDirectBusPainter,
          );
          expect(busPaint, findsOneWidget);
          final geometry =
              (tester.widget<CustomPaint>(busPaint).painter!
                      as PortalDirectBusPainter)
                  .geometry;
          // One ordinary card (Chat) on the left and the DIRECT aggregate card
          // on the right: named DIRECT services are rows inside the aggregate
          // and own no wires.
          expect(geometry.leftLanes, hasLength(1));
          expect(geometry.rightLanes, hasLength(1));
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('portal-proof')),
          );

          Future<ui.Image> capture(String state) => capturePng(
            tester,
            boundary,
            ratio,
            "${space ? 'space' : 'hero'}-$state-${size.width.round()}",
          );

          final image = await capture('bus');
          expect(image.width, size.width * ratio);
          expect(image.height, size.height * ratio);
          final raw = (await tester.runAsync(
            () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
          ))!;
          final scale = image.width / size.width;
          final gate = tester.getRect(find.byType(PortalGatewayCore));
          Color pixel(double x, double y) {
            final px = ((gate.left + gate.width * x) * scale).floor();
            final py = ((gate.top + gate.height * y) * scale).floor();
            final i = (py * image.width + px) * 4;
            return Color.fromARGB(
              255,
              raw.getUint8(i),
              raw.getUint8(i + 1),
              raw.getUint8(i + 2),
            );
          }

          expect(geometry.space, space);
          if (space) {
            expect(find.text('VLESS'), findsNWidgets(6));
            final circuit = find.byType(PortalFilterCircuit);
            final footer = find.descendant(
              of: circuit,
              matching: find.text('Direct'),
            );
            final service = find.descendant(
              of: circuit,
              matching: find.text('Media'),
            );
            final total = find.descendant(
              of: circuit,
              matching: find.text('6.0 KB/s'),
            );
            expect(
              tester.getCenter(footer).dy,
              greaterThan(tester.getCenter(service).dy),
            );
            expect(
              tester.getCenter(total).dy,
              closeTo(tester.getCenter(footer).dy, 1),
            );
            final session = tester.widget<Text>(
              find.descendant(
                of: find.byType(PortalGatewayCore),
                matching: find.textContaining('↓'),
              ),
            );
            expect(session.style!.fontWeight, FontWeight.w700);
            // The white lintel and both legs enclose a blue opening, including
            // its bottom corners. A circular mask would cut those pixels out.
            for (final (x, y) in const [
              (0.08, 0.08),
              (0.5, 0.08),
              (0.92, 0.08),
              (0.08, 0.91),
              (0.92, 0.91),
            ]) {
              expect(
                pixel(x, y).computeLuminance(),
                greaterThan(0.82),
                reason: 'П at $x, $y',
              );
            }
            for (final x in [0.26, 0.74]) {
              final sky = pixel(x, 0.94);
              expect(sky.b, greaterThan(sky.r + 0.2));
            }
            final floor = pixel(0.5, 0.995);
            expect(floor.g, greaterThan(0.8));
            expect(floor.b, greaterThan(0.9));
          }

          bool laneInkNear(double x, double y) {
            final xp = (x * scale).round();
            final yp = (y * scale).round();
            for (var xx = xp - 2; xx <= xp + 2; xx++) {
              for (var yy = yp - 2; yy <= yp + 2; yy++) {
                if (xx < 0 ||
                    yy < 0 ||
                    xx >= image.width ||
                    yy >= image.height) {
                  continue;
                }
                final offset = (yy * image.width + xx) * 4;
                final colors = [
                  raw.getUint8(offset),
                  raw.getUint8(offset + 1),
                  raw.getUint8(offset + 2),
                ];
                if (space
                    ? colors[0] > 120 || colors[1] > 120
                    : colors.reduce((a, b) => a > b ? a : b) -
                              colors.reduce((a, b) => a < b ? a : b) >=
                          45) {
                  return true;
                }
              }
            }
            return false;
          }

          // The ordinary Chat wire: one horizontal run from the card's left side
          // centre to the viewport's own left edge.
          final ordinary = geometry.leftLanes.single;
          expect(ordinary.slot.direct, isFalse);
          expect(ordinary.path, hasLength(2));
          expect(ordinary.path.first, ordinary.cardCenter);
          expect(ordinary.path.last.dy, ordinary.cardCenter.dy);
          expect(ordinary.path.last.dx, 0);
          expect(
            laneInkNear(1, ordinary.cardCenter.dy),
            isTrue,
            reason:
                'width ${size.width}: ordinary wire must reach the left edge',
          );
          expect(
            laneInkNear(ordinary.cardCenter.dx, ordinary.cardCenter.dy),
            isTrue,
            reason:
                'width ${size.width}: ordinary wire meets its card side-centre',
          );

          // The DIRECT aggregate wire: down from the card's bottom edge, then
          // right to the viewport's right edge.
          final direct = geometry.rightLanes.single;
          expect(direct.slot.direct, isTrue);
          expect(direct.path, hasLength(3));
          expect(direct.path[1].dx, direct.path.first.dx);
          expect(direct.path[1].dy, greaterThan(direct.path.first.dy));
          expect(direct.path[2].dy, direct.path[1].dy);
          expect(direct.path[2].dx, closeTo(size.width, 0.01));
          expect(
            laneInkNear(direct.path[1].dx, direct.path[1].dy),
            isTrue,
            reason: 'width ${size.width}: DIRECT knee must be inked',
          );
          expect(
            laneInkNear(size.width - 1, direct.path[2].dy),
            isTrue,
            reason:
                'width ${size.width}: DIRECT wire must reach the right edge',
          );

          // No header chains and no upward sprouts: every drawn bus point stays
          // at or below the circuit's top edge.
          for (final lane in [...geometry.leftLanes, ...geometry.rightLanes]) {
            expect(
              lane.path.every((p) => p.dy >= geometry.circuitTop),
              isTrue,
              reason: 'width ${size.width}: ${lane.slot.flow.name} rose upward',
            );
          }

          if (ratio == 2) {
            Future<ByteData> frame() async => (await tester.runAsync(() async {
              final snapshot = await boundary.toImage(pixelRatio: ratio);
              try {
                return await snapshot.toByteData(
                  format: ui.ImageByteFormat.rawRgba,
                );
              } finally {
                snapshot.dispose();
              }
            }))!;

            // The sky must actually advance while the three white strokes
            // remain solid. Work on regions to allow for random flybys.
            await tester.pump(const Duration(milliseconds: 350));
            final later = await frame();
            int changes(Rect area) {
              var changed = 0;
              final pixels = Rect.fromPoints(
                area.topLeft * ratio,
                area.bottomRight * ratio,
              );
              for (
                var y = pixels.top.ceil();
                y < pixels.bottom.floor();
                y += 4
              ) {
                for (
                  var x = pixels.left.ceil();
                  x < pixels.right.floor();
                  x += 4
                ) {
                  final offset = (y * image.width + x) * 4;
                  if (raw.getUint32(offset) != later.getUint32(offset)) {
                    changed++;
                  }
                }
              }
              return changed;
            }

            final opening = PortalGlyph(gate).opening;
            expect(changes(opening.deflate(18)), greaterThan(40));
            for (final stroke in [
              Rect.fromLTRB(gate.left, gate.top, gate.right, opening.top),
              Rect.fromLTRB(gate.left, opening.top, opening.left, gate.bottom),
              Rect.fromLTRB(
                opening.right,
                opening.top,
                gate.right,
                gate.bottom,
              ),
            ]) {
              expect(changes(stroke.deflate(4)), 0);
            }
            // Capture outside the shared gate: even the static glow, floor
            // and status panels must disappear when the window is hidden.
            final window = container.read(portalWindowVisualProvider.notifier);
            window.setVisible(false);
            await tester.pump();
            await tester.pump();
            final hidden = await frame();
            expect(
              hidden.buffer.asUint8List().any((byte) => byte != 0),
              isFalse,
            );
            window.setVisible(true);
            await tester.pump();
            await tester.pump();

            // Enter and leave an excluded SSID without clearing the run.
            container.read(currentSSIDProvider.notifier).value = 'Demo Wi-Fi';
            await tester.pump();
            await tester.pump();
            expect(find.byGlyph(AppGlyphs.wifiOff), findsOneWidget);
            expect(find.text('Suspended…'), findsNWidgets(2));
            expect(container.read(isStartProvider), isTrue);
            await capture('suspended');
            container.read(currentSSIDProvider.notifier).value = 'Home';
            await tester.pump();
            await tester.pump();
            expect(find.byGlyph(AppGlyphs.wifiOff), findsNothing);
            expect(find.text('Connected'), findsNWidgets(2));
            expect(container.read(isStartProvider), isTrue);

            // Simulate the runtime going idle outside the dashboard. No fake
            // traffic should remain on the screen once the portal is off.
            container.read(runTimeProvider.notifier).value = null;
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 600));
            await tester.pump();
            expect(find.text('Open portal'), findsOneWidget);
            expect(find.text('Disconnected'), findsNWidgets(2));
            expect(busPaint, findsNothing);
            expect(tester.getRect(find.byType(PortalGatewayCore)), gate);
            await capture('off');
          }
          await tester.pumpWidget(const SizedBox.shrink());
          container.dispose();
          await tester.pump(const Duration(milliseconds: 1));
        }
      },
    );
  }
}
