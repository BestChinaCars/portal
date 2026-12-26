import 'dart:async';

import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/views/dashboard/portal_direct_bus.dart';
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';

void main() {
  testWidgets('the bus follows a scrolled header without waiting for traffic', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final now = DateTime.now();
    final container = ProviderContainer(
      overrides: [portalFilterClockProvider.overrideWithValue(() => now)],
    );
    addTearDown(container.dispose);
    final sink = container.read(portalFlowProvider.notifier);
    sink.onRequest(
      TrackerInfo(
        id: 'scroll-bus',
        start: now,
        metadata: const Metadata(),
        chains: const ['DIRECT', 'Panel Filter'],
        rule: 'MATCH',
        rulePayload: '',
      ),
      now.subtract(const Duration(seconds: 1)),
    );
    sink.onTraffic({'scroll-bus': (upload: 4096, download: 2048)}, now);
    final settingsKey = GlobalKey();
    final appsKey = GlobalKey();
    final connectionsKey = GlobalKey();
    final subscriptionsKey = GlobalKey();
    final circuitKey = GlobalKey();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: PortalVisualFocusScope(
            child: SizedBox(
              width: 420,
              height: 300,
              child: PortalDirectBusOverlay(
                settingsKey: settingsKey,
                appsKey: appsKey,
                connectionsKey: connectionsKey,
                subscriptionsKey: subscriptionsKey,
                circuitKey: circuitKey,
                subscriptionFilters: const ['Panel Filter'],
                clock: () => now,
                child: SingleChildScrollView(
                  controller: scroll,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SizedBox(key: settingsKey, width: 48, height: 48),
                          SizedBox(key: appsKey, width: 48, height: 48),
                          const Spacer(),
                          SizedBox(key: connectionsKey, width: 48, height: 48),
                          SizedBox(
                            key: subscriptionsKey,
                            width: 48,
                            height: 48,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(key: circuitKey, width: 420, height: 212),
                      const SizedBox(height: 400),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    PortalDirectBusGeometry geometry() =>
        (tester
                    .widget<CustomPaint>(
                      find.byWidgetPredicate(
                        (widget) =>
                            widget is CustomPaint &&
                            widget.painter is PortalDirectBusPainter,
                      ),
                    )
                    .painter!
                as PortalDirectBusPainter)
            .geometry;
    expect(geometry().hasCards, isTrue);
    final initialTop = geometry().circuitTop;
    scroll.jumpTo(24);
    await tester.pump();
    await tester.pump();
    expect(geometry().circuitTop, closeTo(initialTop - 24, 0.1));
    expect(
      geometry().circuitTop,
      closeTo(tester.getTopLeft(find.byKey(circuitKey)).dy, 0.1),
    );
  });

  testWidgets(
    'a hidden gate freezes the bus scene and ignores traffic until reopened',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      var now = DateTime.now();
      final container = ProviderContainer(
        overrides: [portalFilterClockProvider.overrideWithValue(() => now)],
      );
      final sink = container.read(portalFlowProvider.notifier);
      sink.onRequest(
        TrackerInfo(
          id: 'bus-energy',
          start: now,
          metadata: const Metadata(),
          chains: const ['DIRECT', 'Panel Filter'],
          rule: 'MATCH',
          rulePayload: '',
        ),
        now.subtract(const Duration(seconds: 1)),
      );
      sink.onTraffic({'bus-energy': (upload: 4096, download: 2048)}, now);
      final settingsKey = GlobalKey();
      final appsKey = GlobalKey();
      final connectionsKey = GlobalKey();
      final subscriptionsKey = GlobalKey();
      final circuitKey = GlobalKey();
      var periodicTimers = 0;
      PortalDirectBusPainter busPainter() =>
          tester
                  .widget<CustomPaint>(
                    find.byWidgetPredicate(
                      (widget) =>
                          widget is CustomPaint &&
                          widget.painter is PortalDirectBusPainter,
                    ),
                  )
                  .painter!
              as PortalDirectBusPainter;
      int directRate(PortalDirectBusPainter painter) => painter.flows
          .firstWhere((flow) => flow.name == 'DIRECT')
          .bytesPerSecond;
      try {
        await runZoned(
          () async {
            await tester.pumpWidget(
              UncontrolledProviderScope(
                container: container,
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: PortalVisualFocusScope(
                    child: PortalDirectBusOverlay(
                      settingsKey: settingsKey,
                      appsKey: appsKey,
                      connectionsKey: connectionsKey,
                      subscriptionsKey: subscriptionsKey,
                      circuitKey: circuitKey,
                      subscriptionFilters: const ['Panel Filter'],
                      clock: () => now,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              SizedBox(key: settingsKey, width: 48, height: 48),
                              SizedBox(key: appsKey, width: 48, height: 48),
                              const Spacer(),
                              SizedBox(
                                key: connectionsKey,
                                width: 48,
                                height: 48,
                              ),
                              SizedBox(
                                key: subscriptionsKey,
                                width: 48,
                                height: 48,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SizedBox(key: circuitKey, width: 420, height: 212),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));

            // Gate open: the direct lane is live and moving.
            expect(busPainter().geometry.hasCards, isTrue);
            expect(directRate(busPainter()), 6144);
            expect(tester.binding.transientCallbackCount, greaterThan(0));
            final livePhase = busPainter().phase.value;
            await tester.pump(const Duration(milliseconds: 100));
            expect(busPainter().phase.value, greaterThan(livePhase));

            // Window blur closes the gate. The scene freezes on its cache.
            container
                .read(portalWindowVisualProvider.notifier)
                .setFocused(false);
            await tester.pump();
            await tester.pump();
            expect(tester.binding.transientCallbackCount, 0);
            portalDirectBusProbe.reset();
            final blurredPainter = busPainter();
            final blurredGeometry = blurredPainter.geometry;
            final blurredFlows = blurredPainter.flows;
            final blurredPhase = blurredPainter.phase.value;

            // Traffic keeps arriving while hidden: the bus must not rebuild,
            // measure or paint, and the cached scene must not shift its
            // packets or counters.
            now = now.add(const Duration(seconds: 1));
            sink.onTraffic({
              'bus-energy': (upload: 4096 + 8192, download: 2048 + 4096),
            }, now);
            await tester.pump(const Duration(milliseconds: 500));
            await tester.pump();
            expect(
              portalDirectBusProbe.builds,
              0,
              reason: 'hidden traffic must not rebuild the bus',
            );
            expect(
              portalDirectBusProbe.measures,
              0,
              reason: 'hidden traffic must not measure the bus',
            );
            expect(
              portalDirectBusProbe.paints,
              0,
              reason: 'hidden traffic must not repaint the bus',
            );
            expect(tester.binding.transientCallbackCount, 0);
            final frozenBlur = busPainter();
            expect(frozenBlur.geometry, same(blurredGeometry));
            expect(frozenBlur.flows, same(blurredFlows));
            expect(
              directRate(frozenBlur),
              6144,
              reason: 'the frozen scene keeps its last counters',
            );
            expect(
              frozenBlur.phase.value,
              blurredPhase,
              reason: 'the frozen packet phase must not jump',
            );

            // Reopen: the bus reads the latest flow at once and resumes motion.
            portalDirectBusProbe.reset();
            container
                .read(portalWindowVisualProvider.notifier)
                .setFocused(true);
            await tester.pump();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
            expect(portalDirectBusProbe.builds, greaterThan(0));
            expect(
              directRate(busPainter()),
              12288,
              reason: 'reopening reads the latest DIRECT rate',
            );
            expect(tester.binding.transientCallbackCount, greaterThan(0));
            final resumedPhase = busPainter().phase.value;
            expect(
              resumedPhase,
              greaterThanOrEqualTo(blurredPhase),
              reason: 'reopening resumes from the banked packet phase',
            );
            await tester.pump(const Duration(milliseconds: 100));
            expect(busPainter().phase.value, greaterThan(resumedPhase));

            // Window minimized (visible false) follows the same contract.
            container
                .read(portalWindowVisualProvider.notifier)
                .setVisible(false);
            await tester.pump();
            await tester.pump();
            expect(tester.binding.transientCallbackCount, 0);
            portalDirectBusProbe.reset();
            final hiddenPainter = busPainter();
            final hiddenGeometry = hiddenPainter.geometry;
            final hiddenFlows = hiddenPainter.flows;
            final hiddenPhase = hiddenPainter.phase.value;
            now = now.add(const Duration(seconds: 1));
            sink.onTraffic({
              'bus-energy': (
                upload: 4096 + 8192 + 16384,
                download: 2048 + 4096 + 8192,
              ),
            }, now);
            await tester.pump(const Duration(milliseconds: 500));
            await tester.pump();
            expect(
              portalDirectBusProbe.builds,
              0,
              reason: 'minimized traffic must not rebuild the bus',
            );
            expect(
              portalDirectBusProbe.measures,
              0,
              reason: 'minimized traffic must not measure the bus',
            );
            expect(
              portalDirectBusProbe.paints,
              0,
              reason: 'minimized traffic must not repaint the bus',
            );
            expect(tester.binding.transientCallbackCount, 0);
            final frozenHidden = busPainter();
            expect(frozenHidden.geometry, same(hiddenGeometry));
            expect(frozenHidden.flows, same(hiddenFlows));
            expect(directRate(frozenHidden), 12288);
            expect(frozenHidden.phase.value, hiddenPhase);

            portalDirectBusProbe.reset();
            container
                .read(portalWindowVisualProvider.notifier)
                .setVisible(true);
            await tester.pump();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
            expect(
              directRate(busPainter()),
              24576,
              reason: 'showing the window reads the latest DIRECT rate',
            );
            expect(tester.binding.transientCallbackCount, greaterThan(0));
            final shownPhase = busPainter().phase.value;
            expect(
              shownPhase,
              greaterThanOrEqualTo(hiddenPhase),
              reason: 'showing the window resumes from the banked packet phase',
            );
            await tester.pump(const Duration(milliseconds: 100));
            expect(busPainter().phase.value, greaterThan(shownPhase));
            expect(
              periodicTimers,
              0,
              reason: 'the bus overlay never creates a periodic timer',
            );
          },
          zoneSpecification: ZoneSpecification(
            createPeriodicTimer:
                (zone, parent, zoneSpecification, duration, callback) {
                  periodicTimers++;
                  return parent.createPeriodicTimer(zone, duration, (timer) {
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
    },
  );
}
