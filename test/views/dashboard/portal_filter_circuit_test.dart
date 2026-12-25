import 'dart:async';

import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/views/dashboard/portal_gateway.dart';
import 'package:fl_clash/views/dashboard/portal_filter_circuit.dart';
import 'package:fl_clash/views/dashboard/portal_filter_flow.dart';
import 'package:fl_clash/views/dashboard/portal_visual_focus.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

TrackerInfo connection(String id, List<String> chains) => TrackerInfo(
  id: id,
  start: DateTime.utc(2026),
  metadata: const Metadata(),
  chains: chains,
  rule: 'MATCH',
  rulePayload: '',
);

Widget host(ProviderContainer container, Widget child, {GlobalKey<NavigatorState>? navigatorKey}) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: navigatorKey,
        home: Scaffold(
          body: Center(child: PortalVisualFocusScope(child: child)),
        ),
      ),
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
    expect(find.text('DIRECT'), findsOneWidget);
    expect(find.text('Panel Work'), findsOneWidget);
    expect(find.text('Video'), findsNothing);
    expect(find.textContaining('KB/s'), findsOneWidget);
    final direct = tester.getRect(find.text('DIRECT'));
    final work = tester.getRect(find.text('Panel Work'));
    expect(direct.left, lessThanOrEqualTo(work.left));
    expect(direct.top, lessThan(work.top));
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
    expect(find.text('DIRECT'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('narrow screens keep every slot on screen with DIRECT upper-left', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(320, 640);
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
    expect(find.text('DIRECT'), findsOneWidget);
    final circuitRect = tester.getRect(find.byType(PortalFilterCircuit));
    final direct = tester.getRect(find.text('DIRECT'));
    expect(direct.left - circuitRect.left, lessThan(160));
    for (final name in names) {
      final rect = tester.getRect(find.text(name));
      expect(rect.left, greaterThanOrEqualTo(circuitRect.left));
      expect(rect.right, lessThanOrEqualTo(circuitRect.right));
      // Upper-left reserved slot: DIRECT is never below or to the right of a
      // filter card (a same-row right-column card shares its top).
      expect(direct.top, lessThanOrEqualTo(rect.top));
      expect(direct.left, lessThanOrEqualTo(rect.left));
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
                  height: 208,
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
      expect(find.text('DIRECT'), findsOneWidget);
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
                                    height: 208,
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
