import 'package:fl_clash/common/subscription_reminders.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryReminderPort implements ExpiryReminderPort {
  final pending = <int, ExpiryReminderRequest>{};
  final cancellations = <int>[];
  final scheduled = <ExpiryReminderRequest>[];

  @override
  Future<List<ExpiryReminderPending>> getPending() async => [
    for (final request in pending.values)
      ExpiryReminderPending(request.id, request.payload),
  ];

  @override
  Future<void> schedule(ExpiryReminderRequest request) async {
    pending[request.id] = request;
    scheduled.add(request);
  }

  @override
  Future<void> cancel(int id) async {
    pending.remove(id);
    cancellations.add(id);
  }
}

void main() {
  test(
    'all shipped languages render the hours, minutes and payment warning',
    () async {
      for (final locale in [
        const Locale('en'),
        const Locale('ru'),
        const Locale('es'),
        const Locale('fr'),
        const Locale('ja'),
        const Locale('ko'),
        const Locale('zh', 'CN'),
      ]) {
        final l10n = await AppLocalizations.load(locale);
        expect(l10n.subscriptionExpiresInHours(12), contains('12'));
        expect(l10n.subscriptionExpiresInMinutes(30), contains('30'));
        expect(l10n.subscriptionExpiryPaymentWarning, isNotEmpty);
      }
    },
  );

  test('restarting keeps pending reminders without duplicates', () async {
    final port = _MemoryReminderPort();
    final expiry = DateTime.utc(2027, 1, 10, 12);
    final profiles = [
      ReminderSubscription(
        id: 9876543212345,
        expiry: expiry,
        title: 'Plan',
        renewUrl: 'https://pay.example/renew',
      ),
    ];
    Future<void> sync() => SubscriptionReminderScheduler(port).reconcile(
      profiles: profiles,
      now: expiry.subtract(const Duration(days: 4)),
      messageFor: (lead) => 'Expires in $lead',
    );
    await sync();
    expect(port.pending.length, 8);
    expect(port.scheduled.length, 8);
    await sync(); // A new scheduler instance reads OS-persisted pending requests.
    expect(port.scheduled.length, 8);
    expect(
      port.pending.values
          .singleWhere((r) => r.lead == const Duration(hours: 1))
          .url,
      'https://pay.example/renew',
    );
  });
  test('renewal replaces old alarms and deletion cancels them', () async {
    final port = _MemoryReminderPort();
    final scheduler = SubscriptionReminderScheduler(port);
    final now = DateTime.utc(2027, 1, 1);
    final first = ReminderSubscription(
      id: 11,
      expiry: now.add(const Duration(days: 4)),
      title: 'First',
    );
    final second = ReminderSubscription(
      id: 22,
      expiry: now.add(const Duration(days: 5)),
      title: 'Second',
    );
    Future<void> sync(List<ReminderSubscription> profiles) => scheduler
        .reconcile(profiles: profiles, now: now, messageFor: (lead) => '$lead');
    await sync([first, second]);
    final oldFirstIds = port.pending.values
        .where((r) => r.title == 'First')
        .map((r) => r.id)
        .toSet();
    final secondIds = port.pending.values
        .where((r) => r.title == 'Second')
        .map((r) => r.id)
        .toSet();
    await sync([
      ReminderSubscription(
        id: first.id,
        expiry: now.add(const Duration(days: 8)),
        title: first.title,
      ),
      second,
    ]);
    expect(port.cancellations, containsAll(oldFirstIds));
    expect(port.pending.values.where((r) => r.title == 'First').length, 8);
    expect(port.pending.keys, containsAll(secondIds));
    await sync([second]);
    expect(port.pending.keys.toSet(), secondIds);
  });

  test(
    'a late Android alarm remains pending until it fires or expiry passes',
    () async {
      final port = _MemoryReminderPort();
      final scheduler = SubscriptionReminderScheduler(port);
      final expiry = DateTime.utc(2027, 1, 10, 12);
      final plan = ReminderSubscription(id: 1, expiry: expiry, title: 'Plan');
      Future<void> sync(DateTime now) => scheduler.reconcile(
        profiles: [plan],
        now: now,
        messageFor: (lead) => '$lead',
      );
      await sync(expiry.subtract(const Duration(days: 4)));
      await sync(expiry.subtract(const Duration(days: 2, hours: 23)));
      expect(port.pending.length, 8);
      final late = port.pending.values.singleWhere(
        (r) => r.lead == const Duration(days: 3),
      );
      port.pending.remove(
        late.id,
      ); // The OS delivered it, so it leaves its alarm queue.
      await sync(expiry.subtract(const Duration(days: 2, hours: 23)));
      expect(port.pending.length, 7);
    },
  );

  test(
    'an app reopening after a threshold schedules only future alarms',
    () async {
      final port = _MemoryReminderPort();
      final expiry = DateTime.utc(2027, 1, 2);
      await SubscriptionReminderScheduler(port).reconcile(
        profiles: [ReminderSubscription(id: 1, expiry: expiry, title: 'One')],
        now: expiry.subtract(const Duration(hours: 2)),
        messageFor: (lead) => '$lead',
      );
      expect(port.pending.values.map((r) => r.lead), [
        const Duration(hours: 1),
        const Duration(minutes: 30),
      ]);
      await SubscriptionReminderScheduler(port).reconcile(
        profiles: [ReminderSubscription(id: 1, expiry: expiry, title: 'One')],
        now: expiry.add(const Duration(seconds: 1)),
        messageFor: (lead) => '$lead',
      );
      expect(port.pending, isEmpty);
    },
  );

  test('the alarm payload opens only its renewal URL', () {
    expect(
      SubscriptionReminderScheduler.renewalUrl(
        'subscription-expiry:v1:987:123:6:https%3A%2F%2Fpay.example%2Frenew',
      ),
      'https://pay.example/renew',
    );
    expect(
      SubscriptionReminderScheduler.renewalUrl(
        'subscription-expiry:v1:987:123:6:',
      ),
      isNull,
    );
    expect(SubscriptionReminderScheduler.renewalUrl('unrelated'), isNull);
  });

  test('skips passed thresholds and expired subscriptions', () {
    final expiry = DateTime.utc(2027, 1, 10, 12);
    expect(
      pendingExpiryReminders(
        expiry: expiry,
        now: expiry.subtract(const Duration(hours: 2)),
      ).map((r) => r.lead),
      [const Duration(hours: 1), const Duration(minutes: 30)],
    );
    expect(pendingExpiryReminders(expiry: expiry, now: expiry), isEmpty);
  });

  test('plans each of the eight future thresholds at its exact instant', () {
    final expiry = DateTime.utc(2027, 1, 10, 12);
    final now = expiry.subtract(const Duration(days: 4));
    final reminders = pendingExpiryReminders(expiry: expiry, now: now);
    expect(reminders.map((r) => r.lead), [
      const Duration(days: 3),
      const Duration(days: 2),
      const Duration(days: 1),
      const Duration(hours: 12),
      const Duration(hours: 6),
      const Duration(hours: 3),
      const Duration(hours: 1),
      const Duration(minutes: 30),
    ]);
    for (final reminder in reminders) {
      expect(reminder.at, expiry.subtract(reminder.lead));
    }
  });
}
