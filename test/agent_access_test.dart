import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/agent/access.dart';
import 'package:fl_clash/agent/gateway.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/test_app.dart';
import 'helpers/test_profiles.dart';

class _Gateway implements Process {
  _Gateway({this.result = 0});
  final int result;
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
  Future<int> get exitCode async => result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Android launcher accepts only the installed native library directory',
    () async {
      system.setAndroidForTesting(true);
      addTearDown(() => system.setAndroidForTesting(null));
      const channel = MethodChannel('$packageName/app');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? directory;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getNativeLibraryDir');
        return directory;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(system.supportsAgentAccess, isTrue);
      await expectLater(agentGatewayExecutable(), throwsStateError);
      directory = 'relative';
      await expectLater(agentGatewayExecutable(), throwsStateError);
      directory = '/data/app/fixture/lib/arm64';
      expect(await agentGatewayExecutable(), '$directory/libportal_agent.so');
      system.setTVForTesting(true);
      addTearDown(() => system.setTVForTesting(false));
      expect(system.supportsAgentAccess, isFalse);
    },
  );

  testWidgets('Android phone settings start, share and stop a pairing card', (
    tester,
  ) async {
    system.setAndroidForTesting(true);
    addTearDown(() => system.setAndroidForTesting(null));
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(360, 760));
    final process = _Gateway();
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            child: AgentAccessHost(
              start: () async => process,
              child: const ToolsView(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final check = find.byKey(const Key('agent-access-checkbox'));
      await tester.scrollUntilVisible(
        check,
        360,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(check).value, isFalse);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(process.output.hasListener, isTrue);
      final fingerprint = 'sha256:${'a' * 64}';
      final pairingId = 'p_${'b' * 43}';
      const address = 'https://127.0.0.1:19444';
      process.output.add(
        utf8.encode(
          '${jsonEncode({
            'event': 'card',
            'card': {'app': address, 'expiresAt': 'fixture expiry', 'fingerprint': fingerprint, 'pairingId': pairingId, 'code': '01234567'},
          })}\n',
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('adb forward tcp:19444 tcp:19444'),
        findsOneWidget,
      );
      expect(find.text(address), findsOneWidget);
      expect(find.textContaining(fingerprint), findsOneWidget);
      expect(find.textContaining(pairingId), findsOneWidget);
      expect(find.text('fixture expiry'), findsOneWidget);
      expect(find.text('01234567'), findsOneWidget);
      final share = find.byKey(const Key('agent-share'));
      await tester.ensureVisible(share);
      await tester.pumpAndSettle();
      await tester.tap(share);
      await tester.pump();
      expect(copied, '$address\n$fingerprint $pairingId\nPIN 01234567');
      final stop = find.byKey(const Key('agent-dialog-checkbox'));
      await tester.ensureVisible(stop);
      await tester.pumpAndSettle();
      await tester.tap(stop);
      await tester.pumpAndSettle();
      expect(process.killed, isTrue);
      expect(tester.widget<Checkbox>(check).value, isFalse);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets('a port conflict fails once rather than rotating forever', (
    tester,
  ) async {
    final container = ProviderContainer();
    final gateway = container.read(agentGatewayProvider);
    var starts = 0;
    final process = _Gateway(result: 1);
    gateway.startProcess = () async {
      if (++starts > 1) throw StateError('unexpected retry');
      return process;
    };
    try {
      container
          .read(appSettingProvider.notifier)
          .update((s) => s.copyWith(agentAccessEnabled: true));
      await tester.pump();
      await process.output.close();
      await tester.pump();
      expect(starts, 1);
      expect(gateway.failed, isTrue);
      expect(gateway.running, isFalse);
    } finally {
      container.dispose();
    }
  });

  testWidgets('a late native launch cannot take over a new opt-in', (
    tester,
  ) async {
    final container = ProviderContainer();
    final gateway = container.read(agentGatewayProvider);
    final waiting = Completer<Process>();
    final stale = _Gateway();
    final fresh = _Gateway();
    void toggle(bool enabled) => container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: enabled));
    try {
      gateway.startProcess = () => waiting.future;
      toggle(true);
      toggle(false);
      waiting.complete(stale);
      gateway.startProcess = () async => fresh;
      toggle(true);
      await tester.pump();
      expect(stale.killed, isTrue);
      expect(fresh.output.hasListener, isTrue);
      expect(fresh.killed, isFalse);
      expect(gateway.failed, isFalse);
    } finally {
      container.dispose();
    }
  });

  testWidgets('unpaired PIN expiry rotates the gateway while enabled', (
    tester,
  ) async {
    final old = _Gateway();
    final renewed = _Gateway();
    final container = ProviderContainer();
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: true));
    var starts = 0;
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: AgentAccessHost(
              start: () async => starts++ == 0 ? old : renewed,
              child: const Scaffold(body: Text('Home')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(starts, 1);
      await old.output.close(); // The unpaired PIN has expired.
      await tester.pumpAndSettle();
      expect(starts, 2);
      expect(renewed.output.hasListener, isTrue);
      expect(container.read(appSettingProvider).agentAccessEnabled, isTrue);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets('approved access remains active without a grant deadline', (
    tester,
  ) async {
    final gateway = _Gateway();
    final container = ProviderContainer();
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: true));
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: AgentAccessHost(
              start: () async => gateway,
              child: const Scaffold(body: AgentAccess()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final event in [
        {
          'event': 'pending',
          'grantId': 'fixture',
          'clientName': 'Fixture client',
          'fingerprint': 'sha256:${'c' * 64}',
          'scopes': ['observe'],
        },
        {'event': 'approved'},
      ]) {
        gateway.output.add(
          Uint8List.fromList(utf8.encode('${jsonEncode(event)}\n')),
        );
        await tester.pumpAndSettle();
      }
      expect(
        find.text('Active while enabled, even when minimized'),
        findsOneWidget,
      );
      expect(gateway.killed, isFalse);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets('app exit stops an enabled gateway', (tester) async {
    final gateway = _Gateway();
    final container = ProviderContainer();
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: true));
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: AgentAccessHost(
              start: () async => gateway,
              child: const Scaffold(body: Text('Home')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(gateway.killed, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(gateway.killed, isTrue);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets('pairing confirmation appears when the access dialog is closed', (
    tester,
  ) async {
    final gateway = _Gateway();
    final container = ProviderContainer();
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: true));
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: AgentAccessHost(
              start: () async => gateway,
              child: const Scaffold(body: Text('Other page')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      gateway.output.add(
        Uint8List.fromList(
          utf8.encode(
            '${jsonEncode({
              'event': 'pending',
              'grantId': 'fixture',
              'clientName': 'Fixture client',
              'fingerprint': 'sha256:${'c' * 64}',
              'scopes': ['observe'],
            })}\n',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AgentAccess), findsOneWidget);
      expect(find.textContaining('Fixture client'), findsOneWidget);
      expect(find.textContaining('sha256:${'c' * 64}'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets(
    'write approval reaches root navigator after access dialog closes',
    (tester) async {
      final gateway = _Gateway();
      final container = ProviderContainer();
      container
          .read(appSettingProvider.notifier)
          .update((s) => s.copyWith(agentAccessEnabled: true));
      try {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              navigatorKey: globalState.navigatorKey,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              home: AgentAccessHost(
                start: () async => gateway,
                child: const Scaffold(body: Text('Other page')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(container.read(agentGatewayProvider).running, isTrue);
        expect(globalState.navigatorKey.currentContext, isNotNull);
        final approval = container
            .read(agentGatewayProvider)
            .ask('disconnect', {});
        await tester.pumpAndSettle();
        expect(find.text('disconnect'), findsOneWidget);
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(await approval, isTrue);
        expect(gateway.killed, isFalse);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      }
    },
  );

  testWidgets(
    'setting owns one gateway across dialog close, background and reopen',
    (tester) async {
      final gateway = _Gateway();
      final container = ProviderContainer();
      var starts = 0;
      final key = GlobalKey<NavigatorState>();
      Future<Process> start() async {
        starts++;
        return gateway;
      }

      try {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              navigatorKey: key,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              home: AgentAccessHost(
                start: start,
                child: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const AgentAccess(),
                      ),
                      child: const Text('Open access'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(starts, 0);
        container
            .read(appSettingProvider.notifier)
            .update((s) => s.copyWith(agentAccessEnabled: true));
        await tester.pumpAndSettle();
        expect(starts, 1);
        expect(gateway.output.hasListener, isTrue);
        await tester.tap(find.text('Open access'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(gateway.killed, isFalse);
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
          expect(gateway.killed, isFalse);
        }
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.tap(find.text('Open access'));
        await tester.pumpAndSettle();
        expect(find.byType(AgentAccess), findsOneWidget);
        expect(starts, 1);
        await tester.tap(find.byKey(const Key('agent-stop')));
        await tester.pump();
        expect(gateway.killed, isTrue);
        expect(container.read(appSettingProvider).agentAccessEnabled, isFalse);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      }
    },
  );

  testWidgets('closing access dialog keeps the enabled gateway alive', (
    tester,
  ) async {
    final gateway = _Gateway();
    final container = ProviderContainer();
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: true));
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: const [AppLocalizations.delegate],
            home: Scaffold(body: AgentAccess(start: () async => gateway)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agent-enable')));
      await tester.pump();
      expect(gateway.output.hasListener, isTrue);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: Text('Closed'))),
        ),
      );
      await tester.pump();
      expect(gateway.killed, isFalse);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets('pairing shows a short clickable endpoint without the SHA-256', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gateway = _Gateway();
    final container = ProviderContainer();
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: true));
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: const [AppLocalizations.delegate],
            home: Scaffold(body: AgentAccess(start: () async => gateway)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agent-enable')));
      await tester.pump();
      gateway.output.add(
        Uint8List.fromList(
          utf8.encode(
            '${jsonEncode({
              'event': 'card',
              'card': {'app': 'https://127.0.0.1:19444', 'expiresAt': 'fixture expiry', 'fingerprint': 'sha256:${'a' * 64}', 'pairingId': 'p_${'b' * 43}', 'code': '12345678'},
            })}\n',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('https://127.0.0.1:19444'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.text('https://127.0.0.1:19444'))
            .style
            ?.decoration,
        TextDecoration.underline,
      );
      expect(find.byTooltip('Copy link'), findsOneWidget);
      expect(find.textContaining('sha256:'), findsNothing);
      await tester.tap(find.byKey(const Key('agent-short-link')));
      await tester.pump();
      expect(copied, 'https://127.0.0.1:19444');
    } finally {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets('Share copies endpoint, portalctl pairing card, and PIN', (
    tester,
  ) async {
    final gateway = _Gateway();
    final container = ProviderContainer();
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: true));
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: const [AppLocalizations.delegate],
            home: Scaffold(body: AgentAccess(start: () async => gateway)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agent-enable')));
      await tester.pump();
      gateway.output.add(
        Uint8List.fromList(
          utf8.encode(
            '${jsonEncode({
              'event': 'card',
              'card': {'app': 'https://127.0.0.1:19444', 'expiresAt': 'fixture expiry', 'fingerprint': 'sha256:${'a' * 64}', 'pairingId': 'p_${'b' * 43}', 'code': '12345678'},
            })}\n',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agent-share')));
      await tester.pump();
      expect(
        copied,
        'https://127.0.0.1:19444\nsha256:${'a' * 64} p_${'b' * 43}\nPIN 12345678',
      );
      expect(copied!.split('\n'), hasLength(3));
      expect(find.textContaining('sha256:'), findsNothing);
    } finally {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

  testWidgets('PIN is selectable and has an explicit copy action', (
    tester,
  ) async {
    final gateway = _Gateway();
    final container = ProviderContainer();
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(agentAccessEnabled: true));
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: const [AppLocalizations.delegate],
            home: Scaffold(body: AgentAccess(start: () async => gateway)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('agent-enable')));
      await tester.pump();
      gateway.output.add(
        Uint8List.fromList(
          utf8.encode(
            '${jsonEncode({
              'event': 'card',
              'card': {'app': 'https://127.0.0.1:19444', 'expiresAt': 'fixture expiry', 'fingerprint': 'sha256:${'a' * 64}', 'pairingId': 'p_${'b' * 43}', 'code': '12345678'},
            })}\n',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is SelectableText && widget.data == '12345678',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('agent-pin-copy')));
      await tester.pump();
      expect(copied, '12345678');
    } finally {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    }
  });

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
          expect(
            pair,
            findsNothing,
          ); // The setting starts access without a second tap.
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
        expect(
          find.text('Active while enabled, even when minimized'),
          findsOneWidget,
        );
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
