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
  test('each visible card owns one edge wire, ending at its side centre', () {
    for (final width in [320.0, 420.0, 1200.0]) {
      final bus = geometry(width);
      expect(bus.leftLanes, hasLength(2));
      expect(bus.rightLanes, hasLength(3));
      for (final lanes in [bus.leftLanes, bus.rightLanes]) {
        int verticalWiresAt(double y) => lanes.where((wire) {
          final start = wire.path[1];
          final end = wire.path[2];
          return start.dx == end.dx && end.dy < y && y < start.dy;
        }).length;
        final top = lanes.first.cardCenter.dy - 1;
        expect(verticalWiresAt(top), lanes.length);
        for (var index = 0; index < lanes.length; index++) {
          final lane = lanes[index];
          expect(lane.cardCenter.dy, lane.slot.rect.center.dy + bus.circuitTop);
          expect(
            lane.cardCenter.dx,
            bus.circuitLeft +
                (lane.slot.direct ? lane.slot.rect.right : lane.slot.rect.left),
          );
          expect(lane.path.first, lane.cardCenter);
          expect(lane.path, hasLength(3));
          expect(lane.path.last.dy, lane.hubRect.bottom);
          // The wire rises straight up into the corner button at its own x:
          // the rail column never bends again before the button's bottom.
          expect(lane.path.last.dx, lane.railX);
          expect(lane.path[1].dx, lane.railX);
          expect(
            lane.railX,
            inInclusiveRange(lane.hubRect.left, lane.hubRect.right),
          );
          final after = lane.cardCenter.dy + 1;
          expect(verticalWiresAt(after), lanes.length - index - 1);
          expect(lane.railX, inInclusiveRange(1, width - 1));
          for (var p = 1; p < lane.path.length; p++) {
            final delta = lane.path[p] - lane.path[p - 1];
            expect(
              delta.dx == 0 ||
                  delta.dy == 0 ||
                  (delta.dx.abs() - delta.dy.abs()).abs() < 0.001,
              isTrue,
            );
          }
        }
      }
      expect(bus.leftLanes.first.railX, greaterThan(bus.leftLanes.last.railX));
      expect(bus.rightLanes.first.railX, lessThan(bus.rightLanes.last.railX));
    }
  });

  test(
    'both header chains link the corner pair and no wire leaves the top',
    () {
      final bus = geometry(420);
      expect(bus.settingsToApps.first, bus.settingsRect.centerRight);
      expect(bus.settingsToApps.last, bus.appsRect.centerLeft);
      expect(
        bus.subscriptionsToConnections.first,
        bus.subscriptionsRect.centerLeft,
      );
      expect(
        bus.subscriptionsToConnections.last,
        bus.connectionsRect.centerRight,
      );
      // The owner removed the upward sprouts from Apps and Connections:
      // nothing in the bus geometry may rise above its button anymore.
      for (final lane in [...bus.leftLanes, ...bus.rightLanes]) {
        expect(lane.path.last.dy, lane.hubRect.bottom);
        expect(
          lane.path.every((point) => point.dy >= lane.hubRect.bottom),
          isTrue,
        );
      }
    },
  );

  test('bus packets run from the corner button into the card', () {
    final bus = geometry(420);
    final lane = bus.leftLanes.first;
    final start = busPackets(
      phase: 0,
      bytesPerSecond: 1024,
      index: 0,
      lane: lane,
    );
    expect(start, isNotEmpty);
    // Phase 0, index 0 sits on the button end of the lane, not on the card.
    expect(start.first, lane.path.last);
    expect((start.first - lane.cardCenter).distance, greaterThan(1));
    final later = busPackets(
      phase: 0.05,
      bytesPerSecond: 1024,
      index: 0,
      lane: lane,
    );
    expect(
      (later.first - lane.path.last).distance,
      greaterThan((start.first - lane.path.last).distance),
    );
  });

  test('card count and wire count follow traffic and side overflow', () {
    expect(geometry(420, left: 0, right: 0).hasCards, isFalse);
    expect(geometry(420, left: 0, right: 1).leftLanes, isEmpty);
    expect(geometry(420, left: 5, right: 2).leftLanes, hasLength(5));
    expect(geometry(420, left: 5, right: 2).rightLanes, hasLength(2));
    final overflow = geometry(420, left: 7, right: 1);
    expect(overflow.leftLanes, hasLength(6));
    expect(overflow.rightLanes, hasLength(2));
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
                      height: 254,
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
