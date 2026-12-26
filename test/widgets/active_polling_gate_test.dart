import 'dart:async';

import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:fl_clash/widgets/active_polling.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Probe extends StatefulWidget {
  const _Probe({super.key, this.handler, this.pollOnStart = true});

  final Future<void> Function(PollGuard isCurrent)? handler;
  final bool pollOnStart;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe>
    with WidgetsBindingObserver, ActivePollingMixin<_Probe> {
  int pollCalls = 0;
  int applied = 0;
  String value = 'cached';

  @override
  Duration get pollInterval => const Duration(seconds: 1);

  @override
  bool get pollOnStart => widget.pollOnStart;

  void applyResult() {
    setState(() {
      applied++;
      value = 'fresh-$applied';
    });
  }

  @override
  Future<void> poll(PollGuard isCurrent) async {
    pollCalls++;
    final handler = widget.handler;
    if (handler != null) {
      await handler(isCurrent);
      return;
    }
    if (!isCurrent() || !mounted) return;
    applyResult();
  }

  @override
  Widget build(BuildContext context) => Text(value);
}

Future<ProviderContainer> _pumpProbe(
  WidgetTester tester,
  GlobalKey<_ProbeState> key, {
  Future<void> Function(PollGuard isCurrent)? handler,
  bool pollOnStart = true,
}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: _Probe(key: key, handler: handler, pollOnStart: pollOnStart),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  tearDown(() {
    system.setAndroidForTesting(null);
  });

  testWidgets('Android polls only while the Activity is strictly resumed', (
    tester,
  ) async {
    system.setAndroidForTesting(true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final key = GlobalKey<_ProbeState>();
    await _pumpProbe(tester, key);
    final state = key.currentState!;

    expect(state.pollCalls, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(state.pollCalls, 3);

    // Inactive under the shade: strictly not resumed, so the timer stops
    // even though the shared app visibility flag would still be true.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(state.pollCalls, 3);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 3));
    expect(state.pollCalls, 3);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(state.pollCalls, 4);
    await tester.pump(const Duration(seconds: 1));
    expect(state.pollCalls, 5);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'desktop stop polling when the window is minimized and resume when restored',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final key = GlobalKey<_ProbeState>();
      final container = await _pumpProbe(tester, key);
      final state = key.currentState!;

      expect(state.pollCalls, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(state.pollCalls, 3);

      // Minimized: lifecycle stays resumed, only native visibility changes.
      container.read(portalWindowVisualProvider.notifier).setVisible(false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(state.pollCalls, 3);

      container.read(portalWindowVisualProvider.notifier).setVisible(true);
      await tester.pump();
      expect(state.pollCalls, 4);
      await tester.pump(const Duration(seconds: 1));
      expect(state.pollCalls, 5);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'a poll in flight when the window minimizes is discarded and not rescheduled',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final key = GlobalKey<_ProbeState>();
      final first = Completer<void>();
      final second = Completer<void>();
      final completers = <Completer<void>>[first, second];
      var request = 0;

      final container = await _pumpProbe(
        tester,
        key,
        handler: (isCurrent) async {
          final completer = request < completers.length
              ? completers[request++]
              : null;
          if (completer != null) await completer.future;
          if (!isCurrent() || !key.currentState!.mounted) return;
          key.currentState!.applyResult();
        },
      );
      final state = key.currentState!;

      expect(state.pollCalls, 1);
      expect(state.applied, 0);
      expect(find.text('cached'), findsOneWidget);

      container.read(portalWindowVisualProvider.notifier).setVisible(false);
      await tester.pump();

      // The stale reply lands while minimized: it must not update the UI.
      first.complete();
      await tester.pump();
      expect(state.applied, 0);
      expect(find.text('cached'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(state.pollCalls, 1);

      // Restored: one fresh poll starts, applies, and the single timer resumes.
      container.read(portalWindowVisualProvider.notifier).setVisible(true);
      await tester.pump();
      expect(state.pollCalls, 2);
      second.complete();
      await tester.pump();
      await tester.pump();
      expect(state.applied, 1);
      expect(find.text('fresh-1'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(state.pollCalls, 4);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
