import 'dart:async';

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
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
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
}) =>
    UncontrolledProviderScope(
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
                child: PortalVisualFocusScope(child: child),
              ),
            ),
          ),
        ),
      ),
    );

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
  connections: connections ??
      [for (var i = 1; i <= 5; i++) PortalConnectionDetails(
        uploadBytesPerSecond: 1024 * i,
        downloadBytesPerSecond: 2048 * i,
        active: true,
        host: 'example-$i.org',
      )],
);

void main() {
  testWidgets('corner rows show only subscription filter names with real movement', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onRequest(connection('b', ['node', 'Video']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0), 'b': (upload: 2048, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    expect(find.text('DIRECT'), findsNothing);
    expect(find.text('Panel Work'), findsOneWidget);
    expect(find.text('Video'), findsNothing);
    expect(find.textContaining('KB/s'), findsOneWidget);
    final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
    final work = tester.getRect(find.text('Panel Work'));
    // Normal filters sit on the left; the «Прямо» display lives in the
    // header hub, not inside the circuit.
    expect(work.center.dx, lessThan(circuitRect.center.dx));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a stale row holds its slot for five minutes with zero speed and leaves', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        clock: () => now,
        child: const SizedBox(width: 168, height: 204),
      ),
    )));
    expect(find.text('Panel Work'), findsOneWidget);
    expect(find.text('4.0 KB/s'), findsOneWidget);
    // Four minutes fifty-nine seconds later: the row is still there, at zero.
    now = now.add(const Duration(minutes: 4, seconds: 59));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Panel Work'), findsOneWidget);
    expect(find.text('0.0 KB/s'), findsOneWidget);
    // Past five minutes: the row leaves; DIRECT keeps its reserved slot.
    now = now.add(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Panel Work'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
      sink.onRequest(connection('$i', ['node', names[i]]), now.subtract(const Duration(seconds: 1)));
      sink.onTraffic({'$i': (upload: 1024 * (i + 1), download: 0)}, now);
    }
    await tester.pumpWidget(host(container, SizedBox(
      width: 320,
      child: PortalFilterCircuit(
        subscriptionFilters: names,
        child: const SizedBox(width: 168, height: 204),
      ),
    )));
    final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
    for (final name in names) {
      final rect = tester.getRect(find.text(name));
      expect(rect.left, greaterThanOrEqualTo(circuitRect.left));
      expect(rect.right, lessThanOrEqualTo(circuitRect.right));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('wide screens cap the cards and keep the centre lane free for the button', (tester) async {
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
      sink.onRequest(connection('$i', ['node', names[i]]), now.subtract(const Duration(seconds: 1)));
      sink.onTraffic({'$i': (upload: 1024 * (i + 1), download: 0)}, now);
    }
    await tester.pumpWidget(host(container, SizedBox(
      width: 1200,
      child: PortalFilterCircuit(
        subscriptionFilters: names,
        child: const SizedBox(width: 168, height: 204),
      ),
    )));
    final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
    expect(circuitRect.width, 1200);
    final card = tester.getRect(find.text('Filter7'));
    expect(card.width, lessThanOrEqualTo(146));
    expect(card.left, lessThan(circuitRect.center.dx));
    final rightCard = tester.getRect(find.text('Filter1'));
    expect(rightCard.left, greaterThan(circuitRect.center.dx));
    final centre = tester.getRect(find.byWidgetPredicate(
      (w) => w is SizedBox && w.width == 168,
    ));
    expect(centre.center.dx, closeTo(circuitRect.center.dx, 1));
    expect(card.right, lessThan(centre.left));
    expect(rightCard.left, greaterThan(centre.right));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a named filter whose chain exits DIRECT keeps its own upper-right card', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['DIRECT', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onRequest(connection('b', ['node', 'Chat']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0), 'b': (upload: 2048, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work', 'Chat'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    // The named group keeps its own card in the upper-right direct cluster.
    final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
    final work = tester.getRect(find.text('Panel Work'));
    final chat = tester.getRect(find.text('Chat'));
    expect(work.center.dx, greaterThan(circuitRect.center.dx));
    expect(chat.center.dx, lessThan(circuitRect.center.dx));
    // The card shows its own rate; the hub aggregate lives in the header now.
    expect(find.text('4.0 KB/s'), findsOneWidget);
    expect(find.text('2.0 KB/s'), findsOneWidget);
    // No separate DIRECT card exists: the hub is the direct display.
    expect(find.text('DIRECT'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an on-demand detailsLoader resolves a named DIRECT card through the real tooltip contract', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final core = _Core();
    final container = ProviderContainer(
      overrides: [coreHandlerProvider.overrideWithValue(core)],
    );
    addTearDown(container.dispose);
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['DIRECT', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onRequest(connection('b', ['node', 'Chat']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0), 'b': (upload: 2048, download: 0)}, now);
    // The same mapping hero.dart wires: flow + target -> tooltip -> details.
    Future<PortalFilterDetails?> load(PortalFilterFlow flow) async {
      final tooltip = await sink.tooltipFor(
        flow.name,
        ['Panel Work', 'Chat'],
        target: flow.target,
      );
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

    await tester.pumpWidget(host(container, SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work', 'Chat'],
        detailsLoader: load,
        child: const SizedBox(width: 168, height: 204),
      ),
    )));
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
    await tester.longPress(find.text('Panel Work'));
    await tester.pump();
    await tester.pump();
    // The fresh tooltip reuses the recent snapshot without a second call.
    expect(core.snapshots, hasLength(1));
    // Only the DIRECT-side connection lands on the direct card's panel.
    expect(find.text('private.example.com'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('corner cards stay name-only and ignore the strip display cycling', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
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
  });

  testWidgets('a long press opens the detail panel with current connections and toggles closed', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: const SizedBox(width: 168, height: 204),
        detailsLoader: (flow) async => details(),
      ),
    )));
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
  });

  testWidgets('the detail panel reports the remaining connection count', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: const SizedBox(width: 168, height: 204),
        detailsLoader: (flow) async => details(openConnections: 8),
      ),
    )));
    await tester.longPress(find.text('Panel Work'));
    await tester.pump();
    await tester.pump();
    expect(find.text('3 more'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('hover opens the detail panel and leaving the card closes it', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: const SizedBox(width: 168, height: 204),
        detailsLoader: (flow) async => details(connections: [
          const PortalConnectionDetails(
            uploadBytesPerSecond: 1024,
            downloadBytesPerSecond: 2048,
            active: true,
            host: 'hover-example.org',
          ),
        ]),
      ),
    )));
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

  testWidgets('a missing detail source shows the honest no-connection-data state', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    await tester.longPress(find.text('Panel Work'));
    await tester.pump();
    await tester.pump();
    expect(find.text('No connection data yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a real snapshot with zero connections says so instead of inventing rows', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, SizedBox(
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
    )));
    await tester.longPress(find.text('Panel Work'));
    await tester.pump();
    await tester.pump();
    expect(find.text('No current connections'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('filter cards carry no redundant name tooltips', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    expect(find.byType(Tooltip), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a card shows its speed on the right and a neutral route mark on the left', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    final rate = tester.getRect(find.text('4.0 KB/s'));
    final cardBox = tester.getRect(
      find.ancestor(of: find.text('Panel Work'), matching: find.byType(Container)).first,
    );
    // The speed plate sits at the card's right edge, inside its padding, and
    // is never clipped; the neutral route mark leads.
    expect(rate.right, closeTo(cardBox.right - 9, 1));
    expect(rate.right, lessThanOrEqualTo(cardBox.right));
    expect(find.text('·'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the strip focus shows split rates and highlights only real movement', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 1024)}, now);
    await tester.pumpWidget(host(container, SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        clock: () => now,
        child: const SizedBox(width: 168, height: 204),
      ),
    )));
    Container card() => tester.widget<Container>(
      find.ancestor(of: find.text('Panel Work'), matching: find.byType(Container)).first,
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

    // Three seconds later the row is stale: split rates stay honest at zero,
    // but the highlight leaves — no movement, no highlight.
    now = now.add(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('↑ 0.0 · ↓ 0.0 KB/s'), findsOneWidget);
    expect(border(), laneColor(1).withValues(alpha: 0.65));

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

  testWidgets('the second line leads with the flag and the real route country name', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['🇭🇰 Hong Kong', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    expect(find.text('🇭🇰 Hong Kong'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an unknown route country shows the honest code, never an invented name', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    // Cuba is a real flag but not in the label map: the code itself shows.
    sink.onRequest(connection('a', ['🇨🇺 Havana', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    expect(find.text('🇨🇺 CU'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a long country label runs behind the opaque speed plate', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['🇦🇪 Dubai', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    final card = find.ancestor(of: find.text('Panel Work'), matching: find.byType(Container)).first;
    final stack = tester.widget<Stack>(
      find.descendant(of: card, matching: find.byType(Stack)).first,
    );
    // The country text leads (first child); the opaque plate is painted last,
    // over it, so a long name hides behind it while the speed stays on top.
    expect(stack.children, hasLength(2));
    expect((stack.children.last as Align).alignment, Alignment.centerRight);
    final plate = tester.widget<Container>(
      find.descendant(of: find.byWidget(stack.children.last), matching: find.byType(Container)).first,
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

  testWidgets('on TV the corner cards are not focusable and stay inert', (tester) async {
    system.setTVForTesting(true);
    addTearDown(() => system.setTVForTesting(false));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    await tester.pumpWidget(host(container, const SizedBox(
      width: 420,
      child: PortalFilterCircuit(
        subscriptionFilters: ['Panel Work'],
        child: SizedBox(width: 168, height: 204),
      ),
    )));
    // A long press opens no detail panel on TV.
    await tester.longPress(find.text('Panel Work'));
    await tester.pump();
    await tester.pump();
    expect(find.text('No connection data yet'), findsNothing);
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

  test('packet samples only exist for positive rates and advance along the lane', () {
    const from = Offset(10, 100);
    const to = Offset(110, 100);
    expect(packetOffsets(phase: 0.0, bytesPerSecond: 0, index: 0, from: from, to: to), isEmpty);
    final first = packetOffsets(phase: 0.0, bytesPerSecond: 4096, index: 0, from: from, to: to);
    final later = packetOffsets(phase: 0.25, bytesPerSecond: 4096, index: 0, from: from, to: to);
    expect(first, hasLength(2));
    expect(later, hasLength(2));
    for (final offset in [...first, ...later]) {
      expect(offset.dy, from.dy);
      expect(offset.dx, inInclusiveRange(from.dx, to.dx));
    }
    expect(first[0].dx, isNot(later[0].dx));
  });

  testWidgets('the refresh timer stops when the dashboard leaves the screen', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var periodicCreated = 0;
    var periodicFired = 0;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await runZoned(
      () async {
        final now = DateTime.now();
        final sink = container.read(portalFlowProvider.notifier);
        sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
        sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
        await tester.pumpWidget(host(container, const SizedBox(
          width: 420,
          child: PortalFilterCircuit(
            subscriptionFilters: ['Panel Work'],
            child: SizedBox(width: 168, height: 204),
          ),
        )));
        expect(periodicCreated, greaterThanOrEqualTo(1));
        await tester.pump(const Duration(seconds: 2));
        final firedWhileVisible = periodicFired;
        expect(firedWhileVisible, greaterThanOrEqualTo(1));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        final firedAtPause = periodicFired;
        await tester.pump(const Duration(seconds: 3));
        expect(periodicFired, firedAtPause);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(seconds: 2));
        expect(periodicFired, greaterThan(firedAtPause));
      },
      zoneSpecification: ZoneSpecification(
        createPeriodicTimer: (zone, parent, zoneSpecification, duration, callback) {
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

  testWidgets('one shared gate stops circuit timer and portal ticker', (tester) async {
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
          sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
          sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
          await tester.pumpWidget(host(container, const SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PortalGatewayCore(isStart: true, suspended: false, runTime: 0),
                SizedBox(
                  height: PortalCircuitLayout.height,
                  child: PortalFilterCircuit(
                    subscriptionFilters: ['Panel Work'],
                    child: SizedBox(width: 168, height: 204),
                  ),
                ),
              ],
            ),
          )));
          // The scope is the only native window state consumer: gateway and
          // circuit share its notifier instead of registering their own.
          expect(periodicCreated, 1);
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          await tester.pump(const Duration(seconds: 2));
          final firedWhileFocused = periodicFired;
          expect(firedWhileFocused, greaterThanOrEqualTo(1));

          // Window blur: both the gateway ticker and the 1s expiry timer stop
          // at once, and no hidden timer keeps firing behind the window.
          container.read(portalWindowVisualProvider.notifier).setFocused(false);
          await tester.pump();
          expect(tester.binding.transientCallbackCount, 0);
          final createdBeforeBlur = periodicCreated;
          await tester.pump(const Duration(seconds: 3));
          expect(periodicFired, firedWhileFocused);
          expect(periodicCreated, createdBeforeBlur);

          // Focus returns: both resume, still through the single scope.
          container.read(portalWindowVisualProvider.notifier).setFocused(true);
          await tester.pump();
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          expect(periodicCreated, createdBeforeBlur + 1);
          await tester.pump(const Duration(seconds: 2));
          expect(periodicFired, greaterThan(firedWhileFocused));
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (zone, parent, zoneSpecification, duration, callback) {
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

  testWidgets('an expired row refreshes immediately when the gate reopens', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var now = DateTime.now();
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
    sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
    try {
      await tester.pumpWidget(host(container, SizedBox(
        width: 420,
        child: PortalFilterCircuit(
          subscriptionFilters: ['Panel Work', 'Chat'],
          clock: () => now,
          child: const SizedBox(width: 168, height: 204),
        ),
      )));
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

  testWidgets('a covering route pauses the circuit timer and resumes on pop', (tester) async {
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
          sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
          sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
          await tester.pumpWidget(host(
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
          ));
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
          createPeriodicTimer: (zone, parent, zoneSpecification, duration, callback) {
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

  testWidgets('a root dialog over a nested Navigator closes the combined gate and stops both', (tester) async {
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
          sink.onRequest(connection('a', ['node', 'Panel Work']), now.subtract(const Duration(seconds: 1)));
          sink.onTraffic({'a': (upload: 4096, download: 0)}, now);
          await tester.pumpWidget(UncontrolledProviderScope(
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
                              gate = PortalVisualFocusScope.activeListenableOf(context);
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
                                      child: SizedBox(width: 168, height: 204),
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
          ));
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
          unawaited(showDialog<void>(
            context: tester.element(find.byType(PortalGatewayCore)),
            builder: (_) => const AlertDialog(title: Text('Cover')),
          ));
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
          createPeriodicTimer: (zone, parent, zoneSpecification, duration, callback) {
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
  });
}
