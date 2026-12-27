import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/agent/access.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_app.dart';
import 'helpers/test_profiles.dart';

class _Gateway implements Process {
  final output = StreamController<Uint8List>();
  bool killed = false;
  @override
  final stdin = IOSink(StreamController<List<int>>()..stream.listen((_) {}));
  @override
  Stream<Uint8List> get stdout => output.stream;
  @override
  Stream<Uint8List> get stderr => const Stream.empty();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    unawaited(stdin.close());
    unawaited(output.close());
    return true;
  }

  @override
  int get pid => throw UnimplementedError();
  @override
  Future<int> get exitCode => throw UnimplementedError();
}

void main() {
  for (final lateStart in [false, true]) {
    testWidgets(
      'disabling fences a ${lateStart ? 'starting' : 'running'} gateway',
      (tester) async {
        final gateway = _Gateway();
        final process = Completer<Process>();
        final container = ProviderContainer();
        void enable(bool yes) => container
            .read(appSettingProvider.notifier)
            .update((s) => s.copyWith(agentAccessEnabled: yes));
        try {
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                localizationsDelegates: const [AppLocalizations.delegate],
                home: Scaffold(body: AgentAccess(start: () => process.future)),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final pair = find.byKey(const Key('agent-enable'));
          expect(pair, findsNothing);
          enable(true);
          await tester.pumpAndSettle();
          await tester.tap(pair);
          await tester.pump();
          if (!lateStart) {
            process.complete(gateway);
            await tester.pumpAndSettle();
            expect(gateway.output.hasListener, isTrue);
          }
          enable(false);
          if (lateStart) process.complete(gateway);
          await tester.pumpAndSettle();
          expect(gateway.killed, isTrue);
          expect(pair, findsNothing);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          container.dispose();
        }
      },
    );
  }
  test('old settings default off; the preference survives a restart', () {
    AppSettingProps restored(Map<String, dynamic> data) =>
        AppSettingProps.fromJson(
          jsonDecode(jsonEncode(data)) as Map<String, dynamic>,
        );
    expect(restored({}).toJson()['agentAccessEnabled'], isFalse);
    expect(
      restored({'agentAccessEnabled': true}).toJson()['agentAccessEnabled'],
      isTrue,
    );
  });

  testWidgets(
    'normal desktop settings offer persistent opt-in and explicit pairing',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(
        overrides: [profilesProvider.overrideWith(TestProfiles.new)],
      );
      globalState.container = container;
      container
          .read(viewSizeProvider.notifier)
          .update((_) => const Size(1400, 1300));
      final check = find.byKey(const Key('agent-access-checkbox'));
      bool checked() => tester.widget<Checkbox>(check).value!;
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      try {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(child: ToolsView()),
          ),
        );
        await tester.pumpAndSettle();
        expect(container.read(appSettingProvider).developerMode, isFalse);
        expect(find.text('Agent access'), findsOneWidget);
        expect(checked(), isFalse);
        expect(find.byType(AgentAccess), findsNothing);
        await tap(check);
        expect(find.byKey(const Key('agent-enable')), findsOneWidget);
        expect(
          container.read(appSettingProvider).toJson()['agentAccessEnabled'],
          isTrue,
        );
        await tap(find.text('Close'));
        expect(checked(), isTrue);
        await tap(find.text('Agent access'));
        expect(find.byType(AgentAccess), findsOneWidget);
        await tap(find.byKey(const Key('agent-dialog-checkbox')));
        expect(find.byType(AgentAccess), findsNothing);
        expect(checked(), isFalse);
        await tap(check);
        await tap(find.text('Close'));
        await tap(check);
        expect(checked(), isFalse);
        expect(find.byType(AgentAccess), findsNothing);
        expect(
          container.read(appSettingProvider).toJson()['agentAccessEnabled'],
          isFalse,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      }
    },
  );
  testWidgets('opening access alone never starts a listener', (tester) async {
    var started = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingProvider.overrideWithBuild(
            (_, _) => const AppSettingProps(agentAccessEnabled: true),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(
            body: AgentAccess(
              start: () {
                started = true;
                throw StateError('sensitive path');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(started, isFalse);
    await tester.tap(find.byKey(const Key('agent-enable')));
    await tester.pumpAndSettle();
    expect(started, isTrue);
    expect(find.textContaining('sensitive'), findsNothing);
    expect(find.byKey(const Key('agent-error')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
