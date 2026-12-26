import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/views/dashboard/portal_direct_bus.dart';
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

PortalFilterFlow flow(String name, {bool direct = false}) => PortalFilterFlow(
  name: name,
  bytesPerSecond: 1024,
  uploadBytesPerSecond: 1024,
  downloadBytesPerSecond: 0,
  active: true,
  reserved: false,
  target: direct ? PortalFilterTarget.direct : PortalFilterTarget.portal,
  openConnections: 0,
);

PortalFilterFlow flowWith({required int up, required int down}) =>
    PortalFilterFlow(
      name: 'F',
      bytesPerSecond: up + down,
      uploadBytesPerSecond: up,
      downloadBytesPerSecond: down,
      active: true,
      reserved: false,
      target: PortalFilterTarget.direct,
      openConnections: 0,
    );

/// The DIRECT aggregate, [right] named DIRECT services (rows inside the
/// aggregate card, not cards of their own) and [left] ordinary portal cards.
PortalDirectBusGeometry geometry(double width, {int left = 2, int right = 3}) =>
    PortalDirectBusGeometry(
      overlayWidth: width,
      overlayHeight: 640,
      width: width - 32,
      circuitLeft: 16,
      circuitTop: 96,
      circuitBottom: 96 + PortalCircuitLayout.height,
      settingsRect: const Rect.fromLTWH(0, 32, 48, 48),
      appsRect: const Rect.fromLTWH(48, 32, 48, 48),
      connectionsRect: Rect.fromLTWH(width - 96, 32, 48, 48),
      subscriptionsRect: Rect.fromLTWH(width - 48, 32, 48, 48),
      flows: [
        flow('DIRECT', direct: true),
        for (var i = 0; i < right; i++) flow('D$i', direct: true),
        for (var i = 0; i < left; i++) flow('P$i'),
      ],
    );

void main() {
  test('ordinary wires run horizontal to the viewport edge; DIRECT drops down then right', () {
    for (final width in [320.0, 420.0, 1200.0]) {
      final bus = geometry(width);
      expect(bus.leftLanes, hasLength(2));
      // One lane per card: two ordinary left cards plus the DIRECT aggregate.
      // Named DIRECT services are rows inside the aggregate card and own no
      // lanes of their own.
      expect(bus.rightLanes, hasLength(1));
      for (final lane in bus.leftLanes) {
        expect(lane.slot.direct, isFalse);
        // The wire starts at the card's side centre facing the viewport edge.
        expect(
          lane.cardCenter,
          Offset(
            bus.circuitLeft + lane.slot.rect.left,
            bus.circuitTop + lane.slot.rect.center.dy,
          ),
        );
        expect(lane.path.first, lane.cardCenter);
        // A single horizontal segment to the viewport's own edge.
        expect(lane.path, hasLength(2));
        expect(lane.path.last.dy, lane.cardCenter.dy);
        expect(lane.path.last.dx, 0);
        for (var p = 1; p < lane.path.length; p++) {
          final delta = lane.path[p] - lane.path[p - 1];
          expect(delta.dy, 0);
        }
        // Nothing rises toward the header: the whole wire stays in the
        // circuit's vertical band.
        expect(
          lane.path.every((point) => point.dy >= bus.circuitTop),
          isTrue,
        );
      }
      final direct = bus.rightLanes.single;
      expect(direct.slot.direct, isTrue);
      expect(direct.slot.flow.name, 'DIRECT');
      // The aggregate wire exits the card's bottom edge, drops straight down,
      // then runs right to the viewport edge.
      final bottom = Offset(
        bus.circuitLeft + direct.slot.rect.center.dx,
        bus.circuitTop + direct.slot.rect.bottom,
      );
      expect(direct.path, hasLength(3));
      expect(direct.path.first, bottom);
      expect(direct.path[1].dx, bottom.dx);
      expect(direct.path[1].dy, greaterThan(bottom.dy));
      expect(direct.path[2].dy, direct.path[1].dy);
      expect(direct.path[2].dx, width);
      // Every segment is axis-aligned, and nothing enters the header.
      for (var p = 1; p < direct.path.length; p++) {
        final delta = direct.path[p] - direct.path[p - 1];
        expect(
          delta.dx == 0 || delta.dy == 0,
          isTrue,
          reason: 'width $width: no arbitrary-angle chords',
        );
      }
      expect(
        direct.path.every((point) => point.dy >= bus.circuitTop),
        isTrue,
      );
    }
  });

  test('overflow ordinary wires join the right edge above the DIRECT wire', () {
    final bus = geometry(420, left: 7, right: 1);
    expect(bus.leftLanes, hasLength(5));
    // Two overflow cards on the right plus the DIRECT aggregate lane.
    expect(bus.rightLanes, hasLength(3));
    final overflow = bus.rightLanes.where((lane) => !lane.slot.direct);
    expect(overflow, hasLength(2));
    for (final lane in overflow) {
      expect(lane.path, hasLength(2));
      expect(lane.path.last.dy, lane.cardCenter.dy);
      expect(lane.path.last.dx, 420);
      // The horizontal edge wire starts at the card's right side centre.
      expect(
        lane.cardCenter.dx,
        bus.circuitLeft + lane.slot.rect.right,
      );
      expect(lane.path.every((point) => point.dy >= bus.circuitTop), isTrue);
    }
    final direct = bus.rightLanes.singleWhere((lane) => lane.slot.direct);
    // The DIRECT card sits below every overflow card: its drop starts lower
    // than any overflow wire.
    final lowestOverflow = overflow
        .map((lane) => lane.path.first.dy)
        .reduce((a, b) => a > b ? a : b);
    expect(direct.path.first.dy, greaterThan(lowestOverflow));
  });

  test(
    'no header chains and no wire leaves the circuit band upward',
    () {
      final bus = geometry(420);
      // The header chains are gone: nothing links the corner buttons anymore.
      expect(bus.settingsToApps, isEmpty);
      expect(bus.subscriptionsToConnections, isEmpty);
      // No wire may rise toward the header row or enter a corner button.
      for (final lane in [...bus.leftLanes, ...bus.rightLanes]) {
        expect(
          lane.path.every((point) => point.dy >= bus.circuitTop),
          isTrue,
          reason: '${lane.slot.flow.name}: wire rose above the circuit',
        );
        for (final point in lane.path) {
          for (final hub in [
            bus.settingsRect,
            bus.appsRect,
            bus.connectionsRect,
            bus.subscriptionsRect,
          ]) {
            expect(hub.contains(point), isFalse);
          }
        }
      }
    },
  );

  test('bus packets run card-to-edge for download and edge-to-card for upload', () {
    // The lane path is written card-first; busTrackPoints picks the run
    // direction from the flow exactly like the portal circuit's tracks:
    // download wins -> card to edge, upload wins (or a tie) -> edge to card.
    const path = <Offset>[Offset(20, 100), Offset(0, 100)];
    expect(busTrackPoints(path, flowWith(up: 100, down: 900)), path);
    expect(
      busTrackPoints(path, flowWith(up: 900, down: 100)),
      path.reversed.toList(),
    );
    expect(
      busTrackPoints(path, flowWith(up: 500, down: 500)),
      path.reversed.toList(),
    );
    // Sampling runs along the chosen direction from its first point.
    final moving = busPackets(
      phase: 0,
      bytesPerSecond: 1024,
      index: 0,
      lane: geometry(420).leftLanes.first,
    );
    expect(moving, isNotEmpty);
  });

  test('card count and wire count follow traffic and side overflow', () {
    expect(geometry(420, left: 0, right: 0).hasCards, isTrue);
    expect(geometry(420, left: 0, right: 0).leftLanes, isEmpty);
    // The DIRECT aggregate owns its lane even without any named cards.
    expect(geometry(420, left: 0, right: 0).rightLanes, hasLength(1));
    expect(geometry(420, left: 5, right: 2).leftLanes, hasLength(5));
    expect(geometry(420, left: 5, right: 2).rightLanes, hasLength(1));
    final overflow = geometry(420, left: 7, right: 1);
    expect(overflow.leftLanes, hasLength(5));
    expect(overflow.rightLanes, hasLength(3));
  });

  testWidgets('overlay ink never steals header or card taps', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final now = DateTime.now();
    final container = ProviderContainer(
      overrides: [portalFilterClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(container.dispose);
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      TrackerInfo(
        id: 'wire-tap',
        start: now,
        metadata: const Metadata(),
        chains: const ['DIRECT', 'D'],
        rule: 'MATCH',
        rulePayload: '',
      ),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'wire-tap': (upload: 4096, download: 0)}, now);
    final keys = List.generate(4, (_) => GlobalKey());
    final cardKey = GlobalKey();
    final circuitKey = GlobalKey();
    final hits = <int>[];
    Widget button(int i) => GestureDetector(
      key: keys[i],
      behavior: HitTestBehavior.opaque,
      onTap: () => hits.add(i),
      child: const SizedBox(width: 48, height: 48),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: PortalVisualFocusScope(
            child: SizedBox(
              width: 420,
              height: 500,
              child: PortalDirectBusOverlay(
                settingsKey: keys[0],
                appsKey: keys[1],
                connectionsKey: keys[2],
                subscriptionsKey: keys[3],
                circuitKey: circuitKey,
                subscriptionFilters: const ['D'],
                clock: () => now,
                child: Column(
                  children: [
                    Row(
                      children: [
                        button(0),
                        button(1),
                        const Spacer(),
                        button(2),
                        button(3),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      key: circuitKey,
                      width: 420,
                      height: 212,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 420 - 4 - 112,
                            top: 5,
                            child: GestureDetector(
                              key: cardKey,
                              behavior: HitTestBehavior.opaque,
                              onTap: () => hits.add(4),
                              child: const SizedBox(width: 112, height: 36),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint && widget.painter is PortalDirectBusPainter,
      ),
      findsOneWidget,
    );
    for (final (index, key) in [...keys, cardKey].indexed) {
      await tester.tap(find.byKey(key));
      await tester.pump();
      expect(hits.last, index);
    }
    expect(hits, [0, 1, 2, 3, 4]);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
