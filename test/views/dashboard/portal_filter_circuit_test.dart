import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fl_clash/common/system.dart' show system;
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show debugOnProfilePaint;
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
  start: DateTime.utc(2026),
  metadata: const Metadata(),
  chains: chains,
  rule: 'MATCH',
  rulePayload: '',
);

Widget host(
  ProviderContainer container,
  Widget child, {
  GlobalKey<NavigatorState>? navigatorKey,
  String locale = 'en',
  bool reduceMotion = false,
}) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    navigatorKey: navigatorKey,
    localizationsDelegates: const [AppLocalizations.delegate],
    supportedLocales: AppLocalizations.delegate.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: Localizations.override(
            context: context,
            locale: Locale(locale),
            child: reduceMotion
                ? MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(disableAnimations: true),
                    child: PortalVisualFocusScope(child: child),
                  )
                : PortalVisualFocusScope(child: child),
          ),
        ),
      ),
    ),
  ),
);

bool _rgbNear(
  ByteData raw,
  int width,
  int x,
  int y,
  Color color, {
  int tolerance = 38,
}) {
  final offset = (y * width + x) * 4;
  final r = raw.getUint8(offset);
  final g = raw.getUint8(offset + 1);
  final b = raw.getUint8(offset + 2);
  return (r - color.r * 255).abs() <= tolerance &&
      (g - color.g * 255).abs() <= tolerance &&
      (b - color.b * 255).abs() <= tolerance;
}

bool _lanePinkPixel(ByteData raw, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  final r = raw.getUint8(offset);
  final g = raw.getUint8(offset + 1);
  final b = raw.getUint8(offset + 2);
  return r > 140 && r - g > 45 && r - b > 40;
}

/// Reads the circuit's packet clock directly from its painter's phase
/// notifier instead of inferring it from pixels.
double _circuitPhase(WidgetTester tester) {
  final paints = tester.widgetList<CustomPaint>(
    find.descendant(
      of: find.byType(PortalFilterCircuit),
      matching: find.byType(CustomPaint),
    ),
  );
  for (final paint in paints) {
    final painter = paint.painter;
    if (painter != null &&
        painter.runtimeType.toString() == '_CircuitPainter') {
      final phase = (painter as dynamic).phase as ValueListenable<double>;
      return phase.value;
    }
  }
  fail('circuit painter not found');
}

/// Captures the repaint boundary at [key] and returns its logical top-left
/// and pixel scale (1.0 at the test device pixel ratio).
Future<(ui.Image, Offset, double)> _captureBoundary(
  WidgetTester tester,
  GlobalKey key,
) async {
  final rect = tester.getRect(find.byKey(key));
  final image = (await tester.runAsync(
    () => captureImage(key.currentContext! as Element),
  ))!;
  return (image, rect.topLeft, image.width / rect.width);
}

PortalFilterDetails details({
  String name = 'Panel Work',
  int up = 2048,
  int down = 4096,
  int openConnections = 5,
  bool fromSnapshot = true,
  List<PortalConnectionDetails>? connections,
}) => PortalFilterDetails(
  name: name,
  uploadBytesPerSecond: up,
  downloadBytesPerSecond: down,
  openConnections: openConnections,
  fromSnapshot: fromSnapshot,
  connections:
      connections ??
      [
        for (var i = 1; i <= 5; i++)
          PortalConnectionDetails(
            uploadBytesPerSecond: 1024 * i,
            downloadBytesPerSecond: 2048 * i,
            active: true,
            host: 'example-$i.org',
          ),
      ],
);

void main() {
  testWidgets(
    'corner rows show only subscription filter names with real movement',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        connection('b', ['node', 'Video']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({
        'a': (upload: 4096, download: 0),
        'b': (upload: 2048, download: 0),
      }, now);
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      expect(find.text('DIRECT'), findsNothing);
      expect(find.text('Panel Work'), findsOneWidget);
      expect(find.text('Video'), findsNothing);
      expect(find.textContaining('KB/s'), findsOneWidget);
      final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
      final work = tester.getRect(find.text('Panel Work'));
      // Normal filters sit on the left; the reserved DIRECT aggregate card
      // holds the bottom-right corner.
      expect(work.center.dx, lessThan(circuitRect.center.dx));
      expect(find.text('Direct'), findsOneWidget);
      final direct = tester.getRect(find.text('Direct'));
      expect(direct.center.dx, greaterThan(circuitRect.center.dx));
      expect(direct.center.dy, greaterThan(circuitRect.center.dy));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a stale row holds its slot for five minutes with zero speed and leaves',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      var now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              clock: () => now,
              child: const SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      expect(find.text('Panel Work'), findsOneWidget);
      expect(find.text('4.0 KB/s'), findsOneWidget);
      // Four minutes fifty-nine seconds later: the row is still there, at zero.
      now = now.add(const Duration(minutes: 4, seconds: 59));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Panel Work'), findsOneWidget);
      expect(find.text('0.0 KB/s'), findsOneWidget);
      // Past five minutes: the row leaves; DIRECT keeps its reserved card.
      now = now.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Panel Work'), findsNothing);
      expect(find.text('Direct'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('narrow screens keep every slot on screen', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    final names = [for (var i = 1; i <= 7; i++) 'Filter$i'];
    for (var i = 0; i < names.length; i++) {
      sink.onRequest(
        connection('$i', ['node', names[i]]),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'$i': (upload: 1024 * (i + 1), download: 0)}, now);
    }
    await tester.pumpWidget(
      host(
        container,
        SizedBox(
          width: 320,
          child: PortalFilterCircuit(
            subscriptionFilters: names,
            child: const SizedBox(width: 168, height: 204),
          ),
        ),
      ),
    );
    final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
    for (final name in names) {
      final rect = tester.getRect(find.text(name));
      expect(rect.left, greaterThanOrEqualTo(circuitRect.left));
      expect(rect.right, lessThanOrEqualTo(circuitRect.right));
    }
    // The reserved DIRECT aggregate card fits the bottom-right corner too.
    expect(find.text('Direct'), findsOneWidget);
    final direct = tester.getRect(find.text('Direct'));
    expect(direct.left, greaterThanOrEqualTo(circuitRect.left));
    expect(direct.right, lessThanOrEqualTo(circuitRect.right));
    expect(direct.bottom, lessThanOrEqualTo(circuitRect.bottom));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'wide screens cap the cards and keep the centre lane free for the button',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      final names = [for (var i = 1; i <= 7; i++) 'Filter$i'];
      for (var i = 0; i < names.length; i++) {
        sink.onRequest(
          connection('$i', ['node', names[i]]),
          now.subtract(const Duration(seconds: 1)),
        );
        sink.onTraffic({'$i': (upload: 1024 * (i + 1), download: 0)}, now);
      }
      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 1200,
            child: PortalFilterCircuit(
              subscriptionFilters: names,
              child: const SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
      expect(circuitRect.width, 1200);
      final card = tester.getRect(find.text('Filter7'));
      expect(card.width, lessThanOrEqualTo(146));
      expect(card.left, lessThan(circuitRect.center.dx));
      final rightCard = tester.getRect(find.text('Filter1'));
      expect(rightCard.left, greaterThan(circuitRect.center.dx));
      // The right column stacks overflow above the DIRECT aggregate card.
      expect(find.text('Direct'), findsOneWidget);
      final directRect = tester.getRect(find.text('Direct'));
      expect(directRect.left, greaterThan(circuitRect.center.dx));
      expect(directRect.top, greaterThan(rightCard.top));
      expect(directRect.bottom, lessThanOrEqualTo(circuitRect.bottom));
      final centre = tester.getRect(
        find.byWidgetPredicate((w) => w is SizedBox && w.width == 168),
      );
      expect(centre.center.dx, closeTo(circuitRect.center.dx, 1));
      expect(card.right, lessThan(centre.left));
      expect(rightCard.left, greaterThan(centre.right));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a chain exiting DIRECT folds into the bottom-right aggregate card as a service row',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['DIRECT', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        connection('b', ['node', 'Chat']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({
        'a': (upload: 4096, download: 0),
        'b': (upload: 2048, download: 0),
      }, now);
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work', 'Chat'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      // One DIRECT aggregate card in the bottom-right corner: Panel Work is a
      // per-service row inside it, Chat keeps an ordinary left card.
      final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
      expect(find.text('Direct'), findsOneWidget);
      final direct = find
          .ancestor(of: find.text('Direct'), matching: find.byType(Container))
          .first;
      final directRect = tester.getRect(direct);
      expect(directRect.center.dx, greaterThan(circuitRect.center.dx));
      expect(directRect.center.dy, greaterThan(circuitRect.center.dy));
      expect(
        find.descendant(of: direct, matching: find.text('Panel Work')),
        findsOneWidget,
      );
      final chat = tester.getRect(find.text('Chat'));
      expect(chat.center.dx, lessThan(circuitRect.center.dx));
      // The card shows the aggregate rate (which matches the only service's
      // rate); Chat shows its own rate.
      expect(
        find.descendant(of: direct, matching: find.text('4.0 KB/s')),
        findsOneWidget,
      );
      final caption = tester.getRect(find.text('Direct'));
      final total = tester.getRect(
        find.descendant(of: direct, matching: find.text('4.0 KB/s')),
      );
      final service = tester.getRect(
        find.descendant(of: direct, matching: find.text('Panel Work')),
      );
      expect(caption.top, greaterThan(service.bottom));
      expect(total.center.dy, closeTo(caption.center.dy, 2));
      expect(total.left, greaterThan(caption.right));
      expect(caption.bottom, lessThanOrEqualTo(directRect.bottom));
      expect(find.text('2.0 KB/s'), findsOneWidget);
      // The raw DIRECT name is never rendered.
      expect(find.text('DIRECT'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the DIRECT aggregate card opens the real tooltip contract on long press',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final core = _Core();
      final container = ProviderContainer(
        overrides: [coreHandlerProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);
      container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['DIRECT', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        connection('b', ['node', 'Chat']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({
        'a': (upload: 4096, download: 0),
        'b': (upload: 2048, download: 0),
      }, now);
      // The same mapping hero.dart wires: flow + target -> tooltip -> details.
      Future<PortalFilterDetails?> load(PortalFilterFlow flow) async {
        final tooltip = await sink.tooltipFor(flow.name, [
          'Panel Work',
          'Chat',
        ], target: flow.target);
        if (tooltip == null) return null;
        return PortalFilterDetails(
          name: tooltip.name,
          uploadBytesPerSecond: tooltip.uploadBytesPerSecond,
          downloadBytesPerSecond: tooltip.downloadBytesPerSecond,
          openConnections: tooltip.openConnections,
          fromSnapshot: tooltip.fromSnapshot,
          connections: [
            for (final connection in tooltip.connections)
              PortalConnectionDetails(
                uploadBytesPerSecond: connection.uploadBytesPerSecond,
                downloadBytesPerSecond: connection.downloadBytesPerSecond,
                active: connection.active,
                host: connection.host,
              ),
          ],
        );
      }

      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work', 'Chat'],
              detailsLoader: load,
              child: const SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      // Focus opened one baseline sync; answer it with the real open set.
      expect(core.snapshots, hasLength(1));
      core.snapshots.single.complete([
        connection('a', ['DIRECT', 'Panel Work']).copyWith(
          upload: 4096,
          metadata: const Metadata(host: 'private.example.com'),
        ),
        connection('c', ['node', 'Chat']),
      ]);
      await tester.pump();
      // The bottom-right DIRECT aggregate card opens the DIRECT tooltip: the
      // loader asks for the aggregate name with the direct target.
      await tester.longPress(find.text('Direct'));
      await tester.pump();
      await tester.pump();
      // The fresh tooltip reuses the recent snapshot without a second call.
      expect(core.snapshots, hasLength(1));
      // Only the DIRECT-side connection lands on the aggregate card's panel.
      expect(find.text('private.example.com'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'all named DIRECT services remain rows when the card reaches the viewport limit',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      final names = [for (var i = 0; i < 12; i++) 'Service$i'];
      for (final (index, name) in names.indexed) {
        sink.onRequest(
          connection('$index', ['DIRECT', name]),
          now.subtract(const Duration(seconds: 1)),
        );
        sink.onTraffic({'$index': (upload: 0, download: 1024)}, now);
      }
      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 320,
            child: PortalFilterCircuit(
              subscriptionFilters: names,
              clock: () => now,
              child: const SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      final rows = container
          .read(portalFlowProvider.notifier)
          .visible(names, now);
      expect(rows.where((flow) => flow.isDirect), hasLength(13));
      for (final name in names) {
        expect(find.text(name), findsOneWidget);
      }
      final direct = find
          .ancestor(of: find.text('Direct'), matching: find.byType(Container))
          .first;
      expect(
        tester.getRect(direct).height,
        lessThanOrEqualTo(PortalCircuitLayout.height),
      );
      expect(
        find.descendant(of: direct, matching: find.text('12.0 KB/s')),
        findsOneWidget,
      );
      expect(find.text('1.0 KB/s'), findsNothing);
      final caption = tester.getRect(find.text('Direct'));
      expect(caption.bottom, lessThanOrEqualTo(tester.getRect(direct).bottom));
      expect(caption.top, greaterThan(tester.getRect(direct).center.dy));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'corner cards stay name-only and ignore the strip display cycling',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      // The corner card is always name only: no filter glyph, whatever the
      // strip's own display mode says.
      expect(find.text('Panel Work'), findsOneWidget);
      expect(find.byType(GlyphIcon), findsNothing);
      container.read(portalDisplayProvider.notifier).cycle();
      await tester.pump();
      expect(find.byType(GlyphIcon), findsNothing);
      expect(find.text('Panel Work'), findsOneWidget);
      // A double tap on the card must not cycle the persisted display: that
      // hidden trick belongs to the strip's chips alone.
      await tester.tap(find.text('Panel Work'));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.text('Panel Work'));
      await tester.pump(const Duration(milliseconds: 400));
      // Still mode 2 from the strip-side cycle above: the card tap changed
      // nothing.
      expect(container.read(portalDisplayProvider), 2);
      expect(container.read(appSettingProvider).portalDisplay, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a long press opens the detail panel with current connections and toggles closed',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: const SizedBox(width: 168, height: 204),
              detailsLoader: (flow) async => details(),
            ),
          ),
        ),
      );
      await tester.longPress(find.text('Panel Work').first);
      await tester.pump();
      await tester.pump();
      // Five connection rows with per-connection up/down rates, plus the count
      // of the connections that did not fit.
      expect(find.text('example-1.org'), findsOneWidget);
      expect(find.text('example-5.org'), findsOneWidget);
      expect(find.textContaining('↑'), findsNWidgets(5));
      expect(find.textContaining('↓'), findsNWidgets(5));
      expect(find.textContaining('more'), findsNothing);
      await tester.longPress(find.text('Panel Work').first);
      await tester.pump();
      expect(find.text('example-1.org'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('the detail panel reports the remaining connection count', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      connection('a', ['node', 'Panel Work']),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(
      host(
        container,
        SizedBox(
          width: 420,
          child: PortalFilterCircuit(
            subscriptionFilters: ['Panel Work'],
            child: const SizedBox(width: 168, height: 204),
            detailsLoader: (flow) async => details(openConnections: 8),
          ),
        ),
      ),
    );
    await tester.longPress(find.text('Panel Work'));
    await tester.pump();
    await tester.pump();
    expect(find.text('3 more'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('hover opens the detail panel and leaving the card closes it', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      connection('a', ['node', 'Panel Work']),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(
      host(
        container,
        SizedBox(
          width: 420,
          child: PortalFilterCircuit(
            subscriptionFilters: ['Panel Work'],
            child: const SizedBox(width: 168, height: 204),
            detailsLoader: (flow) async => details(
              connections: [
                const PortalConnectionDetails(
                  uploadBytesPerSecond: 1024,
                  downloadBytesPerSecond: 2048,
                  active: true,
                  host: 'hover-example.org',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.text('Panel Work')));
    await tester.pump();
    await tester.pump();
    expect(find.text('hover-example.org'), findsOneWidget);
    await gesture.moveTo(const Offset(1, 1));
    await tester.pump();
    expect(find.text('hover-example.org'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'mouse crosses the card-panel gap and reaches six live connection rows',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: const ['Panel Work'],
              child: const SizedBox(width: 168, height: 204),
              detailsLoader: (_) async => details(
                openConnections: 6,
                connections: [
                  for (var i = 1; i <= 6; i++)
                    PortalConnectionDetails(
                      uploadBytesPerSecond: i * 1024,
                      downloadBytesPerSecond: i * 2048,
                      active: true,
                      host: 'live-$i.example.org',
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await tester.pump();
      final card = tester.getRect(
        find
            .ancestor(
              of: find.text('Panel Work'),
              matching: find.byType(Container),
            )
            .first,
      );
      await mouse.moveTo(card.center);
      await tester.pump();
      await tester.pump();
      expect(find.text('live-6.example.org'), findsOneWidget);
      final panel = tester.getRect(
        find
            .ancestor(
              of: find.text('live-1.example.org'),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(panel.left - card.right, closeTo(6, 0.1));
      for (final dx in [
        card.right - 1,
        card.right + 1,
        card.right + 3,
        panel.left + 2,
      ]) {
        await mouse.moveTo(Offset(dx, card.center.dy));
        await tester.pump();
        expect(
          find.text('live-6.example.org'),
          findsOneWidget,
          reason: 'panel must survive the pointer crossing at x=$dx',
        );
      }
      await mouse.moveTo(tester.getCenter(find.text('live-6.example.org')));
      await tester.pump();
      expect(find.textContaining('↑'), findsNWidgets(6));
      expect(find.textContaining('↓'), findsNWidgets(6));
      await tester.tap(find.text('live-6.example.org'));
      await tester.pump();
      expect(find.text('live-6.example.org'), findsOneWidget);
      await mouse.moveTo(const Offset(1, 1));
      await tester.pump();
      expect(find.text('live-6.example.org'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the DIRECT aggregate card mouse reaches the panel across its left-side gap',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['DIRECT', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: const ['Panel Work'],
              child: const SizedBox(width: 168, height: 204),
              detailsLoader: (_) async => details(),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await tester.pump();
      // The aggregate card is the DIRECT card; its panel opens on its left.
      final card = tester.getRect(
        find
            .ancestor(of: find.text('Direct'), matching: find.byType(Container))
            .first,
      );
      await mouse.moveTo(card.center);
      await tester.pump();
      await tester.pump();
      final panel = tester.getRect(
        find
            .ancestor(
              of: find.text('example-1.org'),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(card.left - panel.right, closeTo(6, 0.1));
      for (final dx in [
        card.left + 1,
        card.left - 1,
        card.left - 3,
        panel.right - 2,
      ]) {
        await mouse.moveTo(Offset(dx, card.center.dy));
        await tester.pump();
        expect(
          find.text('example-5.org'),
          findsOneWidget,
          reason: 'DIRECT panel must survive the pointer crossing at x=$dx',
        );
      }
      await mouse.moveTo(tester.getCenter(find.text('example-5.org')));
      await tester.pump();
      expect(find.textContaining('↑'), findsNWidgets(5));
      expect(find.textContaining('↓'), findsNWidgets(5));
      await mouse.moveTo(const Offset(1, 1));
      await tester.pump();
      expect(find.text('example-5.org'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a missing detail source shows the honest no-connection-data state',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      await tester.longPress(find.text('Panel Work'));
      await tester.pump();
      await tester.pump();
      expect(find.text('No connection data yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a real snapshot with zero connections says so instead of inventing rows',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: const SizedBox(width: 168, height: 204),
              detailsLoader: (flow) async => details(
                openConnections: 0,
                fromSnapshot: true,
                connections: const [],
              ),
            ),
          ),
        ),
      );
      await tester.longPress(find.text('Panel Work'));
      await tester.pump();
      await tester.pump();
      expect(find.text('No current connections'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('filter cards carry no redundant name tooltips', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      connection('a', ['node', 'Panel Work']),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(
      host(
        container,
        const SizedBox(
          width: 420,
          child: PortalFilterCircuit(
            subscriptionFilters: ['Panel Work'],
            child: SizedBox(width: 168, height: 204),
          ),
        ),
      ),
    );
    expect(find.byType(Tooltip), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a card shows its speed on the right and a neutral route mark on the left',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      final rate = tester.getRect(find.text('4.0 KB/s'));
      final cardBox = tester.getRect(
        find
            .ancestor(
              of: find.text('Panel Work'),
              matching: find.byType(Container),
            )
            .first,
      );
      // The speed plate sits at the card's right edge, inside its padding, and
      // is never clipped; the neutral route mark leads.
      expect(rate.right, closeTo(cardBox.right - 9, 1));
      expect(rate.right, lessThanOrEqualTo(cardBox.right));
      expect(find.text('·'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('the strip focus shows split rates and frames idle cards', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      connection('a', ['node', 'Panel Work']),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'a': (upload: 4096, download: 1024)}, now);
    await tester.pumpWidget(
      host(
        container,
        SizedBox(
          width: 420,
          child: PortalFilterCircuit(
            subscriptionFilters: ['Panel Work'],
            clock: () => now,
            child: const SizedBox(width: 168, height: 204),
          ),
        ),
      ),
    );
    Container card() => tester.widget<Container>(
      find
          .ancestor(
            of: find.text('Panel Work'),
            matching: find.byType(Container),
          )
          .first,
    );
    Color border() {
      final decoration = card().decoration as ShapeDecoration;
      return (decoration.shape as RoundedSuperellipseBorder).side.color;
    }

    // Unfocused: the combined rate, a dimmed border.
    expect(find.text('5.0 KB/s'), findsOneWidget);
    expect(border(), laneColor(1).withValues(alpha: 0.65));

    // Focused while the wire moves: split up/down rates and a full-colour
    // highlight.
    container.read(portalFilterFocusProvider.notifier).select('Panel Work');
    await tester.pump();
    expect(find.text('↑ 4.0 · ↓ 1.0 KB/s'), findsOneWidget);
    expect(find.text('5.0 KB/s'), findsNothing);
    expect(border(), laneColor(1));

    // Three seconds later the row is stale: split rates show zero, but
    // the focused filter keeps its full-colour frame without movement.
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('↑ 0.0 · ↓ 0.0 KB/s'), findsOneWidget);
    expect(border(), laneColor(1));

    // A focus without a matching visible card changes nothing.
    container.read(portalFilterFocusProvider.notifier).select('Missing');
    await tester.pump();
    expect(find.textContaining('↑'), findsNothing);

    // Clearing the focus returns the combined rate.
    container.read(portalFilterFocusProvider.notifier).clear();
    await tester.pump();
    expect(find.text('0.0 KB/s'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'cards use the live selected node, not mixed connection countries',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final now = DateTime.now();
      final groups = [
        const Group(type: GroupType.Selector, name: 'Work', now: 'Auto'),
        const Group(type: GroupType.Selector, name: 'Auto', now: '🇰🇷 Seoul'),
        const Group(
          type: GroupType.Selector,
          name: 'Chat',
          now: '🇫🇮 Helsinki',
        ),
        const Group(
          type: GroupType.Selector,
          name: 'Bypass Work',
          now: 'DIRECT',
        ),
        const Group(
          type: GroupType.Selector,
          name: 'Overflow',
          now: '🇭🇰 Hong Kong',
        ),
      ];
      final container = ProviderContainer();
      container.read(groupsProvider.notifier).value = groups;
      addTearDown(container.dispose);
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['🇺🇸 old', 'Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        connection('b', ['🇷🇺 older', 'Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        connection('c', ['🇺🇸 old', 'Chat']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        connection('d', ['DIRECT', 'Bypass Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      for (var i = 1; i <= 4; i++) {
        sink.onRequest(
          connection('n$i', ['node', 'Normal $i']),
          now.subtract(const Duration(seconds: 1)),
        );
      }
      sink.onRequest(
        connection('overflow', ['node', 'Overflow']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({
        'a': (upload: 4096, download: 0),
        'b': (upload: 4096, download: 0),
        'c': (upload: 4096, download: 0),
        'd': (upload: 4096, download: 0),
        for (var i = 1; i <= 4; i++) 'n$i': (upload: 4096, download: 0),
        'overflow': (upload: 4096, download: 0),
      }, now);
      Widget circuit() => host(
        container,
        SizedBox(
          width: 420,
          child: PortalFilterCircuit(
            subscriptionFilters: const [
              'Work',
              'Chat',
              'Bypass Work',
              'Normal 1',
              'Normal 2',
              'Normal 3',
              'Normal 4',
              'Overflow',
            ],
            clock: () => now,
            child: const SizedBox(width: 168, height: 204),
          ),
        ),
      );
      await tester.pumpWidget(circuit());
      expect(find.text('🇰🇷 South Korea'), findsOneWidget);
      expect(find.text('🇫🇮 Finland'), findsOneWidget);
      expect(find.text('🇭🇰 Hong Kong'), findsOneWidget);
      final circuitCenter = tester
          .getRect(find.byType(PortalFilterCircuit))
          .center
          .dx;
      expect(
        tester.getRect(find.text('Overflow')).center.dx,
        greaterThan(circuitCenter),
      );
      expect(find.text('🇺🇸 United States'), findsNothing);
      expect(find.text('🇷🇺 Russia'), findsNothing);
      // Bypass Work exits DIRECT: it folds into the bottom-right aggregate card
      // as a per-service row; unflagged proxies stay neutral.
      expect(find.text('Direct'), findsOneWidget);
      final directCard = find
          .ancestor(of: find.text('Direct'), matching: find.byType(Container))
          .first;
      expect(
        find.descendant(of: directCard, matching: find.text('Bypass Work')),
        findsOneWidget,
      );
      expect(find.text('·'), findsNWidgets(4));
      // Route changes must update the card even when no new request moves.
      container.read(groupsProvider.notifier).value = [
        groups[0],
        groups[1].copyWith(now: '🇯🇵 Tokyo'),
        groups[2],
        groups[3],
        groups[4],
      ];
      await tester.pump();
      expect(find.text('🇯🇵 Japan'), findsOneWidget);
      expect(find.text('🇰🇷 South Korea'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'a live DIRECT selection shows the localized label, not a dot or flag',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(groupsProvider.notifier).value = const [
        Group(type: GroupType.Selector, name: 'Panel Work', now: 'Auto'),
        Group(type: GroupType.Selector, name: 'Auto', now: 'DIRECT 🇷🇺'),
      ];
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      // The historical proxy exit puts this card on the left; only Group.now is DIRECT.
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      // Panel Work's live selection is DIRECT; the reserved DIRECT aggregate
      // card also carries the localized label, so it appears twice.
      expect(find.text('Direct'), findsNWidgets(2));
      expect(find.text('·'), findsNothing);
      expect(find.textContaining('🇷🇺'), findsNothing);
      // A REJECT exit is not DIRECT; it remains a neutral route. Only the
      // aggregate card keeps the DIRECT label.
      container.read(groupsProvider.notifier).value = const [
        Group(type: GroupType.Selector, name: 'Panel Work', now: 'REJECT'),
      ];
      await tester.pump();
      expect(find.text('Direct'), findsOneWidget);
      expect(find.text('·'), findsOneWidget);
      container.read(groupsProvider.notifier).value = const [
        Group(type: GroupType.Selector, name: 'Panel Work', now: 'DIRECT'),
      ];
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
          locale: 'ru',
        ),
      );
      expect(find.text('Прямо'), findsNWidgets(2));
      expect(find.text('·'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'the second line leads with the flag and the real route country name',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // The card reads the current selector, not this connection's chain.
      container.read(groupsProvider.notifier).value = [
        const Group(
          type: GroupType.Selector,
          name: 'Panel Work',
          now: '🇭🇰 Hong Kong',
        ),
      ];
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['🇭🇰 Hong Kong', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      expect(find.text('🇭🇰 Hong Kong'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an unknown route country shows the honest code, never an invented name',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(groupsProvider.notifier).value = [
        const Group(
          type: GroupType.Selector,
          name: 'Panel Work',
          now: '🇨🇺 Havana',
        ),
      ];
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      // Cuba is a real flag but not in the label map: the code itself shows.
      sink.onRequest(
        connection('a', ['🇨🇺 Havana', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      await tester.pumpWidget(
        host(
          container,
          const SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work'],
              child: SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      expect(find.text('🇨🇺 CU'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a long country label runs behind the opaque speed plate', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(groupsProvider.notifier).value = [
      const Group(
        type: GroupType.Selector,
        name: 'Panel Work',
        now: '🇦🇪 Dubai',
      ),
    ];
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      connection('a', ['🇦🇪 Dubai', 'Panel Work']),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(
      host(
        container,
        const SizedBox(
          width: 420,
          child: PortalFilterCircuit(
            subscriptionFilters: ['Panel Work'],
            child: SizedBox(width: 168, height: 204),
          ),
        ),
      ),
    );
    final card = find
        .ancestor(of: find.text('Panel Work'), matching: find.byType(Container))
        .first;
    final stack = tester.widget<Stack>(
      find.descendant(of: card, matching: find.byType(Stack)).first,
    );
    // The country text leads (first child); the opaque plate is painted last,
    // over it, so a long name hides behind it while the speed stays on top.
    expect(stack.children, hasLength(2));
    expect((stack.children.last as Align).alignment, Alignment.centerRight);
    final plate = tester.widget<Container>(
      find
          .descendant(
            of: find.byWidget(stack.children.last),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(plate.padding, isNotNull);
    // The speed itself is fully inside the card: never clipped.
    final rate = tester.getRect(find.text('4.0 KB/s'));
    final cardBox = tester.getRect(card);
    expect(rate.left, greaterThanOrEqualTo(cardBox.left));
    expect(rate.right, lessThanOrEqualTo(cardBox.right));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('on TV the corner cards are not focusable and stay inert', (
    tester,
  ) async {
    system.setTVForTesting(true);
    addTearDown(() => system.setTVForTesting(false));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      connection('a', ['node', 'Panel Work']),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(
      host(
        container,
        const SizedBox(
          width: 420,
          child: PortalFilterCircuit(
            subscriptionFilters: ['Panel Work'],
            child: SizedBox(width: 168, height: 204),
          ),
        ),
      ),
    );
    // A long press opens no detail panel on TV.
    await tester.longPress(find.text('Panel Work'));
    await tester.pump();
    await tester.pump();
    expect(find.text('No connection data yet'), findsNothing);
    await tester.tap(find.text('Panel Work'));
    await tester.pump();
    expect(container.read(portalFilterFocusProvider), isNull);
    // The cards are excluded from D-pad focus traversal.
    expect(
      find.ancestor(
        of: find.text('Panel Work'),
        matching: find.byWidgetPredicate(
          (widget) => widget is ExcludeFocus && widget.excluding,
        ),
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'packet samples only exist for positive rates and advance along the lane',
    () {
      const from = Offset(10, 100);
      const to = Offset(110, 100);
      expect(
        packetOffsets(
          phase: 0.0,
          bytesPerSecond: 0,
          index: 0,
          from: from,
          to: to,
        ),
        isEmpty,
      );
      final first = packetOffsets(
        phase: 0.0,
        bytesPerSecond: 4096,
        index: 0,
        from: from,
        to: to,
      );
      final later = packetOffsets(
        phase: 0.25,
        bytesPerSecond: 4096,
        index: 0,
        from: from,
        to: to,
      );
      expect(first, hasLength(2));
      expect(later, hasLength(2));
      for (final offset in [...first, ...later]) {
        expect(offset.dy, from.dy);
        expect(offset.dx, inInclusiveRange(from.dx, to.dx));
      }
      expect(first[0].dx, isNot(later[0].dx));
    },
  );

  testWidgets('the refresh timer stops when the dashboard leaves the screen', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var periodicCreated = 0;
    var periodicFired = 0;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await runZoned(
      () async {
        final now = DateTime.now();
        final sink = container.read(portalFlowProvider.notifier);
        sink.onRequest(
          connection('a', ['node', 'Panel Work']),
          now.subtract(const Duration(seconds: 1)),
        );
        sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
        await tester.pumpWidget(
          host(
            container,
            const SizedBox(
              width: 420,
              child: PortalFilterCircuit(
                subscriptionFilters: ['Panel Work'],
                child: SizedBox(width: 168, height: 204),
              ),
            ),
          ),
        );
        expect(periodicCreated, greaterThanOrEqualTo(1));
        await tester.pump(const Duration(seconds: 2));
        final firedWhileVisible = periodicFired;
        expect(firedWhileVisible, greaterThanOrEqualTo(1));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        final firedAtPause = periodicFired;
        await tester.pump(const Duration(seconds: 3));
        expect(periodicFired, firedAtPause);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(const Duration(seconds: 2));
        expect(periodicFired, greaterThan(firedAtPause));
      },
      zoneSpecification: ZoneSpecification(
        createPeriodicTimer:
            (zone, parent, zoneSpecification, duration, callback) {
              periodicCreated++;
              return parent.createPeriodicTimer(zone, duration, (timer) {
                periodicFired++;
                callback(timer);
              });
            },
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('one shared gate keeps circuit timer and portal ticker alive on desktop blur', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var periodicCreated = 0;
    var periodicFired = 0;
    try {
      await runZoned(
        () async {
          final now = DateTime.now();
          final sink = container.read(portalFlowProvider.notifier);
          sink.onRequest(
            connection('a', ['node', 'Panel Work']),
            now.subtract(const Duration(seconds: 1)),
          );
          sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
          await tester.pumpWidget(
            host(
              container,
              const SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PortalGatewayCore(
                      isStart: true,
                      suspended: false,
                      runTime: 0,
                    ),
                    SizedBox(
                      height: PortalCircuitLayout.height,
                      child: PortalFilterCircuit(
                        subscriptionFilters: ['Panel Work'],
                        child: SizedBox(width: 168, height: 204),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          // The scope is the only native window state consumer: gateway and
          // circuit share its notifier instead of registering their own.
          expect(periodicCreated, 1);
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          await tester.pump(const Duration(seconds: 2));
          final firedWhileFocused = periodicFired;
          expect(firedWhileFocused, greaterThanOrEqualTo(1));

          // Blur and desktop `inactive` leave both clocks running while the
          // native window remains visible.
          container.read(portalWindowVisualProvider.notifier).setFocused(false);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          await tester.pump();
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          final createdBeforeBlur = periodicCreated;
          await tester.pump(const Duration(seconds: 3));
          expect(periodicFired, greaterThan(firedWhileFocused));
          expect(periodicCreated, createdBeforeBlur);

          // Focus returns: neither clock needs a restart.
          container.read(portalWindowVisualProvider.notifier).setFocused(true);
          await tester.pump();
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          expect(periodicCreated, createdBeforeBlur);
          await tester.pump(const Duration(seconds: 2));
          expect(periodicFired, greaterThan(firedWhileFocused));
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer:
              (zone, parent, zoneSpecification, duration, callback) {
                periodicCreated++;
                return parent.createPeriodicTimer(zone, duration, (timer) {
                  periodicFired++;
                  callback(timer);
                });
              },
        ),
      );
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('an expired row refreshes immediately when the gate reopens', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      connection('a', ['node', 'Panel Work']),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    try {
      await tester.pumpWidget(
        host(
          container,
          SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: ['Panel Work', 'Chat'],
              clock: () => now,
              child: const SizedBox(width: 168, height: 204),
            ),
          ),
        ),
      );
      expect(find.text('Panel Work'), findsOneWidget);
      expect(find.text('Chat'), findsNothing);
      expect(find.text('4.0 KB/s'), findsOneWidget);

      // Pause hides the dashboard: the timer must stop, so time passing must
      // not rebuild the rows.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      now = now.add(const Duration(minutes: 6));
      // Core bookkeeping continues while hidden: a new filter event lands in
      // the ledger even though no widget starts drawing or refreshing.
      sink.onRequest(connection('b', ['node', 'Chat']), now);
      sink.onTraffic({'b': (upload: 1024, download: 0)}, now);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Panel Work'), findsOneWidget);
      expect(find.text('Chat'), findsNothing);

      // Resume: refreshed state lands on the very first frame, not after the
      // next one-second timer tick.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('Panel Work'), findsNothing);
      expect(find.text('Chat'), findsOneWidget);
      // The 1024-byte burst lands at the same instant it was requested: a
      // sub-250 ms interval establishes activity at zero displayed speed.
      expect(find.text('0.0 KB/s'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    }
  });

  testWidgets('a covering route pauses the circuit timer and resumes on pop', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final navigatorKey = GlobalKey<NavigatorState>();
    var periodicCreated = 0;
    var periodicFired = 0;
    try {
      await runZoned(
        () async {
          final now = DateTime.now();
          final sink = container.read(portalFlowProvider.notifier);
          sink.onRequest(
            connection('a', ['node', 'Panel Work']),
            now.subtract(const Duration(seconds: 1)),
          );
          sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
          await tester.pumpWidget(
            host(
              container,
              SizedBox(
                width: 420,
                child: PortalFilterCircuit(
                  subscriptionFilters: ['Panel Work'],
                  clock: () => now,
                  child: const SizedBox(width: 168, height: 204),
                ),
              ),
              navigatorKey: navigatorKey,
            ),
          );
          expect(periodicCreated, 1);
          await tester.pump(const Duration(seconds: 2));
          final firedBeforeCover = periodicFired;
          expect(firedBeforeCover, greaterThanOrEqualTo(1));

          navigatorKey.currentState!.push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('tour')),
            ),
          );
          await tester.pumpAndSettle();
          expect(periodicCreated, 1);
          await tester.pump(const Duration(seconds: 3));
          expect(periodicFired, firedBeforeCover);

          navigatorKey.currentState!.pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(periodicCreated, 2);
          await tester.pump(const Duration(seconds: 2));
          expect(periodicFired, greaterThan(firedBeforeCover));
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer:
              (zone, parent, zoneSpecification, duration, callback) {
                periodicCreated++;
                return parent.createPeriodicTimer(zone, duration, (timer) {
                  periodicFired++;
                  callback(timer);
                });
              },
        ),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    }
  });

  testWidgets(
    'a root dialog over a nested Navigator closes the combined gate and stops both',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final rootNavigatorKey = GlobalKey<NavigatorState>();
      final nestedNavigatorKey = GlobalKey<NavigatorState>();
      ValueListenable<bool>? gate;
      var periodicCreated = 0;
      var periodicFired = 0;
      try {
        await runZoned(
          () async {
            final now = DateTime.now();
            final sink = container.read(portalFlowProvider.notifier);
            sink.onRequest(
              connection('a', ['node', 'Panel Work']),
              now.subtract(const Duration(seconds: 1)),
            );
            sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
            await tester.pumpWidget(
              UncontrolledProviderScope(
                container: container,
                child: MaterialApp(
                  navigatorKey: rootNavigatorKey,
                  localizationsDelegates: const [AppLocalizations.delegate],
                  supportedLocales: AppLocalizations.delegate.supportedLocales,
                  home: Scaffold(
                    body: Center(
                      child: SizedBox(
                        width: 420,
                        height: 600,
                        child: Navigator(
                          key: nestedNavigatorKey,
                          onGenerateRoute: (_) => MaterialPageRoute<void>(
                            builder: (_) => PortalVisualFocusScope(
                              child: Builder(
                                builder: (context) {
                                  gate =
                                      PortalVisualFocusScope.activeListenableOf(
                                        context,
                                      );
                                  return const Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      PortalGatewayCore(
                                        isStart: true,
                                        suspended: false,
                                        runTime: 0,
                                      ),
                                      SizedBox(
                                        height: PortalCircuitLayout.height,
                                        child: PortalFilterCircuit(
                                          subscriptionFilters: ['Panel Work'],
                                          child: SizedBox(
                                            width: 168,
                                            height: 204,
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            expect(gate, isNotNull);
            await tester.pump(const Duration(milliseconds: 100));
            expect(gate!.value, isTrue);
            expect(tester.binding.transientCallbackCount, greaterThan(0));
            expect(periodicCreated, 1);
            await tester.pump(const Duration(seconds: 2));
            final firedBeforeDialog = periodicFired;
            expect(firedBeforeDialog, greaterThanOrEqualTo(1));

            // Push a dialog on the ROOT navigator while the dashboard lives in
            // a nested Navigator: the inner route stays current, only the outer
            // route becomes covered. The shared notifier must still flip.
            unawaited(
              showDialog<void>(
                context: tester.element(find.byType(PortalGatewayCore)),
                builder: (_) => const AlertDialog(title: Text('Cover')),
              ),
            );
            await tester.pump();
            expect(find.text('Cover'), findsOneWidget);
            expect(gate!.value, isFalse);
            expect(
              PortalVisualFocusScope.isActiveOf(
                tester.element(find.byType(PortalGatewayCore)),
              ),
              isFalse,
            );
            await tester.pump(const Duration(milliseconds: 400));
            expect(tester.binding.transientCallbackCount, 0);
            await tester.pump(const Duration(seconds: 3));
            expect(periodicFired, firedBeforeDialog);
            expect(periodicCreated, 1);

            rootNavigatorKey.currentState!.pop();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            expect(find.text('Cover'), findsNothing);
            expect(gate!.value, isTrue);
            expect(tester.binding.transientCallbackCount, greaterThan(0));
            expect(periodicCreated, 2);
            await tester.pump(const Duration(seconds: 2));
            expect(periodicFired, greaterThan(firedBeforeDialog));
          },
          zoneSpecification: ZoneSpecification(
            createPeriodicTimer:
                (zone, parent, zoneSpecification, duration, callback) {
                  if (duration == const Duration(seconds: 1)) {
                    periodicCreated++;
                    return parent.createPeriodicTimer(zone, duration, (timer) {
                      periodicFired++;
                      callback(timer);
                    });
                  }
                  return parent.createPeriodicTimer(zone, duration, callback);
                },
          ),
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );

  testWidgets(
    'a focused card paints a thick contour even when traffic stops without resizing its content',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      var now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 1024)}, now);
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        host(
          container,
          RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: 420,
              child: PortalFilterCircuit(
                subscriptionFilters: const ['Panel Work'],
                clock: () => now,
                child: const SizedBox(width: 168, height: 204),
              ),
            ),
          ),
        ),
      );
      final card = find
          .ancestor(
            of: find.text('Panel Work'),
            matching: find.byType(Container),
          )
          .first;
      final cardRect = tester.getRect(card);
      final nameRect = tester.getRect(find.text('Panel Work'));

      Future<int> strokePixels() async {
        final (image, origin, scale) = await _captureBoundary(
          tester,
          boundaryKey,
        );
        final raw = (await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        ))!;
        final width = image.width;
        final height = image.height;
        image.dispose();
        final y = ((cardRect.center.dy - origin.dy) * scale).round();
        final left = ((cardRect.left - origin.dx) * scale).round();
        var count = 0;
        for (var x = left - 6; x <= left + 5; x++) {
          if (x < 0 || x >= width || y < 0 || y >= height) continue;
          if (_lanePinkPixel(raw, width, x, y)) count++;
        }
        return count;
      }

      final unfocused = await strokePixels();
      container.read(portalFilterFocusProvider.notifier).select('Panel Work');
      await tester.pump();
      final focused = await strokePixels();
      expect(
        unfocused,
        inInclusiveRange(1, 2),
        reason: 'unfocused outline is a thin one-pixel border',
      );
      expect(
        focused,
        greaterThanOrEqualTo(4),
        reason: 'focused moving card must paint a visibly thick contour',
      );
      expect(
        focused,
        greaterThanOrEqualTo(unfocused + 2),
        reason: 'the focused contour must be substantially thicker',
      );
      expect(tester.getRect(card), cardRect);
      expect(tester.getRect(find.text('Panel Work')), nameRect);
      now = now.add(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('↑ 0.0 · ↓ 0.0 KB/s'), findsOneWidget);
      final idle = await strokePixels();
      expect(
        idle,
        greaterThanOrEqualTo(4),
        reason: 'a focused idle card must still paint its thick outer rim',
      );
      expect(tester.getRect(card), cardRect);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  test('router I/O lamps follow each direction and card placement', () {
    PortalFilterFlow flow({
      int up = 0,
      int down = 0,
      bool reserved = false,
      PortalFilterTarget target = PortalFilterTarget.portal,
    }) => PortalFilterFlow(
      name: 'F',
      bytesPerSecond: up + down,
      uploadBytesPerSecond: up,
      downloadBytesPerSecond: down,
      active: true,
      reserved: reserved,
      target: target,
      openConnections: 0,
    );

    final idle = portalCardLamps(flow());
    expect(idle.download, isFalse);
    expect(idle.upload, isFalse);
    final upOnly = portalCardLamps(flow(up: 1));
    expect(upOnly.upload, isTrue);
    expect(upOnly.download, isFalse);
    final downOnly = portalCardLamps(flow(down: 1));
    expect(downOnly.download, isTrue);
    expect(downOnly.upload, isFalse);
    final both = portalCardLamps(flow(up: 1, down: 1));
    expect(both.download, isTrue);
    expect(both.upload, isTrue);
    final reserved = portalCardLamps(flow(up: 1, down: 1, reserved: true));
    expect(reserved.download, isFalse);
    expect(reserved.upload, isFalse);

    const size = Size(146, 36);
    final right = portalCardLampPositions(
      cardSize: size,
      direct: false,
      exitRight: true,
    );
    expect(
      right.download.dx,
      closeTo(size.width - portalLampCenterInset, 0.01),
    );
    expect(right.upload.dx, closeTo(size.width - portalLampCenterInset, 0.01));
    expect(right.download.dy, lessThan(right.upload.dy));
    final left = portalCardLampPositions(
      cardSize: size,
      direct: false,
      exitRight: false,
    );
    expect(left.download.dx, closeTo(portalLampCenterInset, 0.01));
    final direct = portalCardLampPositions(
      cardSize: size,
      direct: true,
      exitRight: true,
    );
    expect(
      direct.download.dy,
      closeTo(size.height - portalLampCenterInset, 0.01),
    );
    expect(
      direct.upload.dy,
      closeTo(size.height - portalLampCenterInset, 0.01),
    );
    expect(direct.download.dx, lessThan(size.width / 2));
    expect(direct.upload.dx, greaterThan(size.width / 2));
  });

  testWidgets(
    'card lamps render green for download, red for upload, and dark at idle',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      var now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onRequest(
        connection('b', ['node', 'Chat']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({
        'a': (upload: 4096, download: 0),
        'b': (upload: 0, download: 2048),
      }, now);
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        host(
          container,
          RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: 420,
              child: PortalFilterCircuit(
                subscriptionFilters: const ['Panel Work', 'Chat'],
                clock: () => now,
                child: const SizedBox(width: 168, height: 204),
              ),
            ),
          ),
        ),
      );
      final boundaryRect = tester.getRect(find.byKey(boundaryKey));
      // Use the card box itself, not the text inside its padding.
      Offset cardOrigin(String name) {
        final card = find
            .ancestor(of: find.text(name), matching: find.byType(Container))
            .first;
        return tester.getRect(card).topLeft - boundaryRect.topLeft;
      }

      Future<(ByteData, int, double)> rawImage() async {
        final (image, origin, scale) = await _captureBoundary(
          tester,
          boundaryKey,
        );
        final raw = (await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        ))!;
        final width = image.width;
        image.dispose();
        return (raw, width, scale);
      }

      bool litLamp(ByteData raw, int width, String name, Offset lamp, Color c) {
        final origin = cardOrigin(name);
        return _rgbNear(
          raw,
          width,
          ((origin.dx + lamp.dx) * 1).round(),
          ((origin.dy + lamp.dy) * 1).round(),
          c,
          tolerance: 24,
        );
      }

      final (raw1, width1, _) = await rawImage();
      final panelSize = tester.getSize(
        find
            .ancestor(
              of: find.text('Panel Work'),
              matching: find.byType(Container),
            )
            .first,
      );
      final panelLamps = portalCardLampPositions(
        cardSize: panelSize,
        direct: false,
        exitRight: true,
      );
      expect(
        litLamp(
          raw1,
          width1,
          'Panel Work',
          panelLamps.upload,
          portalLampUploadColor,
        ),
        isTrue,
        reason: 'upload bytes must light the red lamp',
      );
      expect(
        litLamp(
          raw1,
          width1,
          'Panel Work',
          panelLamps.download,
          portalLampDownloadColor,
        ),
        isFalse,
      );
      final chatSize = tester.getSize(
        find
            .ancestor(of: find.text('Chat'), matching: find.byType(Container))
            .first,
      );
      final chatLamps = portalCardLampPositions(
        cardSize: chatSize,
        direct: false,
        exitRight: true,
      );
      expect(
        litLamp(
          raw1,
          width1,
          'Chat',
          chatLamps.download,
          portalLampDownloadColor,
        ),
        isTrue,
        reason: 'download bytes must light the green lamp',
      );
      expect(
        litLamp(raw1, width1, 'Chat', chatLamps.upload, portalLampUploadColor),
        isFalse,
      );

      // The wire goes idle: the same lamps turn dark, no invented glow.
      now = now.add(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      final (raw2, width2, _) = await rawImage();
      for (final (name, lamps) in [
        ('Panel Work', panelLamps),
        ('Chat', chatLamps),
      ]) {
        expect(
          litLamp(raw2, width2, name, lamps.download, portalLampOffColor),
          isTrue,
          reason: '$name download lamp must be dark at idle',
        );
        expect(
          litLamp(raw2, width2, name, lamps.upload, portalLampOffColor),
          isTrue,
          reason: '$name upload lamp must be dark at idle',
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets('card lamps stay static under reduced motion and offscreen', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      connection('a', ['node', 'Panel Work']),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'a': (upload: 4096, download: 4096)}, now);
    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      host(
        container,
        RepaintBoundary(
          key: boundaryKey,
          child: SizedBox(
            width: 420,
            child: PortalFilterCircuit(
              subscriptionFilters: const ['Panel Work'],
              clock: () => now,
              child: const SizedBox(width: 168, height: 204),
            ),
          ),
        ),
        reduceMotion: true,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.binding.transientCallbackCount,
      0,
      reason: 'reduced motion keeps the circuit ticker stopped',
    );
    final boundaryRect = tester.getRect(find.byKey(boundaryKey));
    final card = find
        .ancestor(of: find.text('Panel Work'), matching: find.byType(Container))
        .first;
    final cardSize = tester.getSize(card);
    final cardOrigin = tester.getRect(card).topLeft - boundaryRect.topLeft;
    final lamps = portalCardLampPositions(
      cardSize: cardSize,
      direct: false,
      exitRight: true,
    );

    Future<(ByteData, int)> rawImage() async {
      final (image, _, _) = await _captureBoundary(tester, boundaryKey);
      final raw = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      final width = image.width;
      image.dispose();
      return (raw, width);
    }

    final (before, widthBefore) = await rawImage();
    bool lampAt(ByteData raw, int width, Offset lamp, Color color) => _rgbNear(
      raw,
      width,
      (cardOrigin.dx + lamp.dx).round(),
      (cardOrigin.dy + lamp.dy).round(),
      color,
      tolerance: 24,
    );
    expect(
      lampAt(before, widthBefore, lamps.download, portalLampDownloadColor),
      isTrue,
    );
    expect(
      lampAt(before, widthBefore, lamps.upload, portalLampUploadColor),
      isTrue,
    );
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.transientCallbackCount, 0);
    final (afterReduced, widthReduced) = await rawImage();
    expect(
      lampAt(
        afterReduced,
        widthReduced,
        lamps.download,
        portalLampDownloadColor,
      ),
      isTrue,
    );
    expect(
      lampAt(afterReduced, widthReduced, lamps.upload, portalLampUploadColor),
      isTrue,
    );

    // Now the same mounted lamps while the app is not foregrounded.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    final (paused, widthPaused) = await rawImage();
    expect(
      lampAt(paused, widthPaused, lamps.download, portalLampDownloadColor),
      isTrue,
    );
    expect(
      lampAt(paused, widthPaused, lamps.upload, portalLampUploadColor),
      isTrue,
    );
    await tester.pump(const Duration(seconds: 2));
    final (afterPaused, widthAfterPaused) = await rawImage();
    expect(
      lampAt(
        afterPaused,
        widthAfterPaused,
        lamps.download,
        portalLampDownloadColor,
      ),
      isTrue,
    );
    expect(
      lampAt(
        afterPaused,
        widthAfterPaused,
        lamps.upload,
        portalLampUploadColor,
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets(
    'the pinned detail panel dismisses on an outside tap without swallowing the tap',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final now = DateTime.now();
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        connection('a', ['node', 'Panel Work']),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
      var underneath = 0;
      await tester.pumpWidget(
        host(
          container,
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => underneath++,
            child: SizedBox(
              width: 420,
              child: PortalFilterCircuit(
                subscriptionFilters: const ['Panel Work'],
                child: const SizedBox(width: 168, height: 204),
                detailsLoader: (flow) async => details(),
              ),
            ),
          ),
        ),
      );
      await tester.longPress(find.text('Panel Work').first);
      await tester.pump();
      await tester.pump();
      expect(find.text('example-1.org'), findsOneWidget);
      // Tapping inside the panel keeps it open and never reaches the page.
      await tester.tap(find.text('example-1.org'));
      await tester.pump();
      expect(find.text('example-1.org'), findsOneWidget);
      expect(underneath, 0);
      // Outside the panel, on the wrapping page area: closes it and the tap
      // still lands on the widget underneath. The bottom-right corner now
      // belongs to the DIRECT aggregate card, so tap the blank strip between
      // the two columns instead.
      final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
      await tester.tapAt(Offset(circuitRect.center.dx, circuitRect.bottom - 6));
      await tester.pump();
      expect(find.text('example-1.org'), findsNothing);
      expect(underneath, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets(
    'hidden window traffic causes zero circuit builds, paints or periodic callbacks and resumes latest state',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        debugOnRebuildDirtyWidget = null;
        debugOnProfilePaint = null;
      });
      for (final hidden in ['hide', 'minimize']) {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        var now = DateTime.now();
        final sink = container.read(portalFlowProvider.notifier);
        sink.onRequest(
          connection('a', ['node', 'Panel Work']),
          now.subtract(const Duration(seconds: 1)),
        );
        sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
        final boundaryKey = GlobalKey();
        var periodicCreated = 0;
        var periodicFired = 0;
        await runZoned(
          () async {
            await tester.pumpWidget(
              host(
                container,
                RepaintBoundary(
                  key: boundaryKey,
                  child: SizedBox(
                    width: 420,
                    child: PortalFilterCircuit(
                      subscriptionFilters: const ['Panel Work', 'Chat'],
                      clock: () => now,
                      child: const SizedBox(width: 168, height: 204),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
            final circuit = find.byType(PortalFilterCircuit);
            expect(circuit, findsOneWidget);
            final circuitElement = tester.element(circuit);
            expect(PortalVisualFocusScope.isActiveOf(circuitElement), isTrue);
            expect(find.text('4.0 KB/s'), findsOneWidget);
            expect(periodicCreated, greaterThanOrEqualTo(1));
            expect(tester.binding.transientCallbackCount, greaterThan(0));

            await tester.pump(const Duration(seconds: 1));
            final phaseBefore = _circuitPhase(tester);
            expect(phaseBefore, greaterThan(0.5), reason: hidden);

            var builds = 0;
            var paints = 0;
            debugOnRebuildDirtyWidget = (element, builtOnce) {
              if (identical(element, circuitElement)) builds++;
            };
            debugOnProfilePaint = (renderObject) {
              final creator = renderObject.debugCreator;
              if (creator is! DebugCreator) return;
              var inCircuit = identical(creator.element, circuitElement);
              if (!inCircuit) {
                creator.element.visitAncestorElements((ancestor) {
                  if (identical(ancestor, circuitElement)) {
                    inCircuit = true;
                    return false;
                  }
                  return true;
                });
              }
              if (inCircuit) paints++;
            };

            Future<Uint8List> snapshot() async {
              final (image, _, _) = await _captureBoundary(tester, boundaryKey);
              final raw = (await tester.runAsync(
                () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
              ))!;
              final bytes = Uint8List.fromList(raw.buffer.asUint8List());
              image.dispose();
              return bytes;
            }

            // Capture the last painted active frame while the subtree still
            // paints. A hidden Visibility deliberately paints nothing, so a
            // hidden captureImage is not a valid baseline.
            final cachedBeforeHide = await snapshot();

            // Close the shared visual gate: hidden or minimized window.
            // No timer/ticker may remain, and the circuit is static.
            if (hidden == 'hide') {
              container
                  .read(portalWindowVisualProvider.notifier)
                  .setVisible(false);
            } else {
              container
                  .read(portalWindowVisualProvider.notifier)
                  .setVisible(false);
            }
            await tester.pump();
            expect(
              PortalVisualFocusScope.isActiveOf(circuitElement),
              isFalse,
              reason: hidden,
            );
            expect(tester.binding.transientCallbackCount, 0, reason: hidden);
            expect(
              _circuitPhase(tester),
              phaseBefore,
              reason: '$hidden: closing the gate must not rewind phase',
            );

            final buildsBase = builds;
            final paintsBase = paints;
            final periodicCreatedBase = periodicCreated;
            final periodicFiredBase = periodicFired;

            // Background traffic must still update the provider/ledger, while
            // the hidden visual layer stays exactly as it was.
            now = now.add(const Duration(seconds: 1));
            sink.onRequest(
              connection('b', ['node', 'Chat']),
              now.subtract(const Duration(seconds: 1)),
            );
            sink.onTraffic({
              'a': (upload: 12288, download: 0),
              'b': (upload: 0, download: 2048),
            }, now);
            await tester.pump();
            await tester.pump(const Duration(seconds: 2));

            expect(
              builds,
              buildsBase,
              reason: '$hidden: hidden traffic must not rebuild the circuit',
            );
            expect(
              paints,
              paintsBase,
              reason: '$hidden: hidden traffic must not repaint the circuit',
            );
            expect(
              paints - paintsBase,
              0,
              reason: '$hidden: zero paint callbacks may run while hidden',
            );
            expect(periodicFired, periodicFiredBase, reason: hidden);
            expect(periodicCreated, periodicCreatedBase, reason: hidden);
            expect(tester.binding.transientCallbackCount, 0, reason: hidden);
            expect(tester.binding.hasScheduledFrame, isFalse, reason: hidden);
            expect(
              _circuitPhase(tester),
              phaseBefore,
              reason: '$hidden: hidden time must not advance phase',
            );
            expect(find.text('4.0 KB/s'), findsOneWidget, reason: hidden);
            expect(find.text('8.0 KB/s'), findsNothing, reason: hidden);
            expect(find.text('Chat'), findsNothing, reason: hidden);

            // Reopening reads the newest ledger state at once and resumes both
            // the packet ticker and the one-second refresh timer.
            if (hidden == 'hide') {
              container
                  .read(portalWindowVisualProvider.notifier)
                  .setVisible(true);
            } else {
              container
                  .read(portalWindowVisualProvider.notifier)
                  .setVisible(true);
            }
            await tester.pump();
            expect(builds, greaterThan(buildsBase), reason: hidden);
            expect(paints, greaterThan(paintsBase), reason: hidden);
            expect(
              tester.binding.transientCallbackCount,
              greaterThan(0),
              reason: hidden,
            );
            expect(find.text('8.0 KB/s'), findsOneWidget, reason: hidden);
            expect(find.text('Chat'), findsOneWidget, reason: hidden);
            // The restored frame must not be the cached pre-hide scene: the
            // hidden traffic has to be painted in once the gate reopens.
            final restored = await snapshot();
            expect(
              restored,
              isNot(equals(cachedBeforeHide)),
              reason:
                  '$hidden: restoring must repaint the latest scene instead of the cached pre-hide frame',
            );
            expect(
              periodicCreated,
              greaterThan(periodicCreatedBase),
              reason: hidden,
            );
            final resumedPhase = _circuitPhase(tester);
            expect(
              resumedPhase,
              greaterThanOrEqualTo(phaseBefore),
              reason: '$hidden: reopening must not reset circuit phase',
            );
            await tester.pump(const Duration(milliseconds: 500));
            expect(
              _circuitPhase(tester),
              greaterThan(resumedPhase),
              reason: '$hidden: reopened circuit must keep moving forward',
            );
            await tester.pump(const Duration(milliseconds: 500));
            expect(
              periodicFired,
              greaterThan(periodicFiredBase),
              reason: hidden,
            );
            // The live traffic subscription is back too: the next event
            // rebuilds the visible circuit without waiting for the timer.
            final buildsResumed = builds;
            now = now.add(const Duration(seconds: 1));
            sink.onTraffic({'a': (upload: 24576, download: 0)}, now);
            await tester.pump();
            expect(builds, greaterThan(buildsResumed), reason: hidden);
            expect(find.text('12.0 KB/s'), findsOneWidget, reason: hidden);
          },
          zoneSpecification: ZoneSpecification(
            createPeriodicTimer:
                (zone, parent, zoneSpecification, duration, callback) {
                  if (duration == const Duration(seconds: 1)) {
                    periodicCreated++;
                    return parent.createPeriodicTimer(zone, duration, (timer) {
                      periodicFired++;
                      callback(timer);
                    });
                  }
                  return parent.createPeriodicTimer(zone, duration, callback);
                },
          ),
        );
        debugOnRebuildDirtyWidget = null;
        debugOnProfilePaint = null;
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pump(const Duration(milliseconds: 1));
      }
    },
  );
}
