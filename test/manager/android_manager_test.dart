import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/constant.dart' show packageName;
import 'package:fl_clash/common/system.dart' show system;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/android_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/portal_runtime.dart';
import 'package:fl_clash/plugins/service.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _RecordingSetupAction extends SetupAction {
  static final requests = <bool>[];

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    requests.add(running);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late SharedPreferences store;
  var shadePings = 0;
  late Future<void> Function({void Function()? onRequest}) shadePing;

  setUp(() async {
    await mockPreferences();
    store = await SharedPreferences.getInstance();
    _RecordingSetupAction.requests.clear();
    shadePings = 0;
    shadePing = ({onRequest}) async {
      shadePings++;
    };
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        setupActionProvider.overrideWith(_RecordingSetupAction.new),
        xrayBestAfterPingProvider.overrideWithValue(
          ({onRequest}) => shadePing(onRequest: onRequest),
        ),
        // Bypassing private addresses computes the routes in Isolate.run, which
        // the fake clock never lets finish.
        networkSettingProvider.overrideWithBuild(
          (_, _) => const NetworkProps(bypassPrivateRoute: false),
        ),
      ],
    );
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  Future<void> pumpAndroidManager(
    WidgetTester tester, {
    bool withStatusManager = false,
  }) async {
    await container.read(vpnOptionsProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          withStatusManager: withStatusManager,
          child: const AndroidManager(child: SizedBox(key: Key('child'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (refusal, notice) in [
    (VpnRefusal.cancelled, 'You did not allow Portal to connect as a VPN'),
    (
      VpnRefusal.restricted,
      'VPN is restricted on this device by its administrator',
    ),
  ]) {
    testWidgets('a ${refusal.name} vpn request is told in a notice', (
      tester,
    ) async {
      await pumpAndroidManager(tester, withStatusManager: true);

      unawaited(explainVpnRefusal(refusal));
      await tester.pump();

      expect(find.text(notice), findsOneWidget);
      expect(find.text('Open VPN settings'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('a vpn request another app blocked offers the vpn settings', (
    tester,
  ) async {
    await pumpAndroidManager(tester);
    var opened = 0;

    final explained = explainVpnRefusal(
      VpnRefusal.otherAlwaysOn,
      openVpnSettings: () async => opened++,
    );
    await tester.pumpAndSettle();

    expect(find.text('VPN blocked by another app'), findsOneWidget);
    await tester.tap(find.text('Open VPN settings'));
    await tester.pumpAndSettle();
    await explained;
    expect(opened, 1);
    expect(find.text('VPN blocked by another app'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('renders its child unchanged', (tester) async {
    await pumpAndroidManager(tester);

    expect(find.byKey(const Key('child')), findsOneWidget);
    expect(tester.takeException(), null);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the Xray shade ping uses the shared best-after-ping action', (
    tester,
  ) async {
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global));
    await pumpAndroidManager(tester);
    final listener =
        tester.state(find.byType(AndroidManager)) as ServiceListener;
    listener.onPingRequested();
    await tester.pumpAndSettle();
    expect(shadePings, 1);
    expect(_RecordingSetupAction.requests, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a deferred Xray sweep reports completion only after settling', (
    tester,
  ) async {
    final reports = <String>[];
    final tokens = <Object?>[];
    final sweep = Completer<void>();
    const channel = MethodChannel('$packageName/portal');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'reportXrayTestFinished') {
        tokens.add((call.arguments as Map)['token']);
        reports.add(call.method);
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global));
    shadePing = ({onRequest}) => sweep.future;
    await pumpAndroidManager(tester);
    final listener =
        tester.state(find.byType(AndroidManager)) as ServiceListener;
    listener.onPingRequested(7);
    await tester.pump();
    expect(reports, isEmpty);
    sweep.complete();
    await tester.pump();
    expect(reports, ['reportXrayTestFinished']);
    expect(tokens, [7]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  /// The shade's number must never keep looking fresh after a failed Test:
  /// an app-run sweep that fails reports the failure natively so the stale
  /// latency is cleared and the localized failure line shows.
  testWidgets('a failed app sweep reports the shade failure', (tester) async {
    final reports = <String>[];
    const channel = MethodChannel('$packageName/portal');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'reportXrayTestFailed' ||
          call.method == 'reportXrayTestFinished') {
        reports.add(call.method);
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global));
    shadePing = ({onRequest}) async {
      throw StateError('the core refused every node');
    };
    await pumpAndroidManager(tester);
    final listener =
        tester.state(find.byType(AndroidManager)) as ServiceListener;
    listener.onPingRequested();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(reports, ['reportXrayTestFailed', 'reportXrayTestFinished']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    // The shared-state debounce timer must fire before the test ends.
    await tester.pump(const Duration(seconds: 2));
  });

  /// A cancelled run — the mode changed mid-sweep — is not a failure: the
  /// machine already reset its state on the transition, and reporting here
  /// would paint a false "Test failed" over a healthy portal.
  testWidgets('a cancelled app sweep never reports a failure', (tester) async {
    final reports = <String>[];
    const channel = MethodChannel('$packageName/portal');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'reportXrayTestFailed' ||
          call.method == 'reportXrayTestFinished') {
        reports.add(call.method);
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global));
    shadePing = ({onRequest}) async {
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.rule));
      throw StateError('cancelled by the mode switch');
    };
    await pumpAndroidManager(tester);
    final listener =
        tester.state(find.byType(AndroidManager)) as ServiceListener;
    listener.onPingRequested();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(reports, ['reportXrayTestFinished']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    // The mode change reschedules the shared-state debounce: let it fire.
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
    'a headless shade pick is restored to the matching profile on UI attach',
    (tester) async {
      system.setAndroidForTesting(true);
      addTearDown(() => system.setAndroidForTesting(null));
      addTearDown(
        () => portalRuntime.status.value = const PortalRuntimeStatus.unknown(),
      );
      container.read(currentProfileIdProvider.notifier).value = 42;
      container
          .read(appSettingProvider.notifier)
          .update((s) => withPortalXrayPick(s, 42, 'Old node'));
      portalRuntime.status.value = PortalRuntimeStatus.fromMap(const {
        'phase': 'Active',
        'owner': 'Xray',
        'selectedProfileId': 42,
        'selectedServer': 'New node',
      });
      await pumpAndroidManager(tester);
      expect(
        portalXrayPickFor(container.read(appSettingProvider), 42),
        'New node',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets('a headless shade pick from another profile is ignored', (
    tester,
  ) async {
    system.setAndroidForTesting(true);
    addTearDown(() => system.setAndroidForTesting(null));
    addTearDown(
      () => portalRuntime.status.value = const PortalRuntimeStatus.unknown(),
    );
    container.read(currentProfileIdProvider.notifier).value = 42;
    portalRuntime.status.value = PortalRuntimeStatus.fromMap(const {
      'phase': 'Active',
      'owner': 'Xray',
      'selectedProfileId': 43,
      'selectedServer': 'Foreign node',
    });
    await pumpAndroidManager(tester);
    expect(
      portalXrayPickFor(container.read(appSettingProvider), 42),
      isNot('Foreign node'),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a stop the service reports turns the running state off', (
    tester,
  ) async {
    await pumpAndroidManager(tester);
    final listener =
        tester.state(find.byType(AndroidManager)) as ServiceListener;

    listener.onServiceStopped();
    await tester.pump();

    expect(_RecordingSetupAction.requests, [false]);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('persists shared state after the debounce window', (
    tester,
  ) async {
    await pumpAndroidManager(tester);
    expect(store.getString('sharedState'), isNull);

    container.read(appSettingProvider.notifier).value = const AppSettingProps(
      testUrl: 'http://shared.test',
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    final raw = store.getString('sharedState');
    expect(raw, isNotNull);
    final restored = SharedState.fromJson(
      json.decode(raw!) as Map<String, Object?>,
    );
    expect(restored.setupParams?.testUrl, 'http://shared.test');
    expect(tester.takeException(), null);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('does not persist when shared state is unchanged', (
    tester,
  ) async {
    await pumpAndroidManager(tester);

    container.read(appSettingProvider.notifier).value = const AppSettingProps();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(store.getString('sharedState'), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
