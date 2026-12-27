import 'package:fl_clash/common/subscription_reminders.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _Port implements ExpiryReminderPort {
  final pending = <int, ExpiryReminderRequest>{};
  @override
  Future<List<ExpiryReminderPending>> getPending() async => [
    for (final request in pending.values)
      ExpiryReminderPending(request.id, request.payload),
  ];
  @override
  Future<void> schedule(ExpiryReminderRequest request) async =>
      pending[request.id] = request;
  @override
  Future<void> cancel(int id) async => pending.remove(id);
}

Profile _profile(int id, DateTime expiry) => Profile(
  id: id,
  label: 'Plan $id',
  type: ProfileType.url,
  url: 'https://sub.example/$id',
  autoUpdateDuration: const Duration(days: 1),
  subscriptionInfo: SubscriptionInfo(
    expire: expiry.millisecondsSinceEpoch ~/ 1000,
  ),
);

void main() {
  late ProviderContainer container;
  late _Port port;

  setUp(() {
    port = _Port();
    expiryReminderPort = port;
    addTearDown(() => expiryReminderPort = null);
  });

  Future<void> pumpHost(WidgetTester tester, List<Profile> profiles) async {
    const size = Size(1000, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(() => TestProfiles(profiles))],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.listen(appSettingProvider, (_, _) {});
    container.read(viewSizeProvider.notifier).update((_) => size);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: Scaffold(body: SizedBox.shrink())),
      ),
    );
    await tester.pump();
  }

  testWidgets('changing vibration reschedules future alerts quietly', (
    tester,
  ) async {
    await pumpHost(tester, [
      _profile(101, DateTime.now().add(const Duration(days: 4))),
    ]);
    await container
        .read(profilesActionProvider.notifier)
        .noticeSubscriptionExpiries();
    expect(port.pending.values.every((r) => r.vibrate), isTrue);
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(vibration: false));
    await tester.pump();
    expect(port.pending.length, 8);
    expect(port.pending.values.every((r) => !r.vibrate), isTrue);
  });

  testWidgets('only the final hour and half-hour carry the payment warning', (
    tester,
  ) async {
    final expiry = DateTime.now().add(const Duration(days: 4));
    await pumpHost(tester, [_profile(101, expiry)]);
    await container
        .read(profilesActionProvider.notifier)
        .noticeSubscriptionExpiries();
    final warning = currentAppLocalizations.subscriptionExpiryPaymentWarning;
    final withWarning = port.pending.values.where(
      (r) => r.body.contains(warning),
    );
    expect(
      withWarning.map((r) => r.lead),
      containsAll([const Duration(hours: 1), const Duration(minutes: 30)]),
    );
    expect(withWarning.length, 2);
    expect(
      port.pending.values
          .singleWhere((r) => r.lead == const Duration(hours: 12))
          .body,
      currentAppLocalizations.subscriptionExpiresInHours(12),
    );
  });

  testWidgets('a saved profile expiry update replaces its eight alarms', (
    tester,
  ) async {
    final expiry = DateTime.now().add(const Duration(days: 4));
    await pumpHost(tester, [_profile(101, expiry)]);
    final action = container.read(profilesActionProvider.notifier);
    await action.noticeSubscriptionExpiries();
    final oldIds = port.pending.keys.toSet();
    action.putProfile(_profile(101, expiry.add(const Duration(days: 30))));
    await tester.pump();
    expect(port.pending.length, 8);
    expect(port.pending.keys.toSet().intersection(oldIds), isEmpty);
  });

  testWidgets('reconcile cancels a deleted saved subscription', (tester) async {
    final expiry = DateTime.now().add(const Duration(days: 4));
    await pumpHost(tester, [_profile(101, expiry), _profile(202, expiry)]);
    final action = container.read(profilesActionProvider.notifier);
    await action.noticeSubscriptionExpiries();
    expect(port.pending.length, 16);
    await container.read(profilesProvider.notifier).del(101);
    await action.noticeSubscriptionExpiries();
    expect(port.pending.length, 8);
    expect(port.pending.values.every((r) => r.title == 'Plan 202'), isTrue);
  });
}
