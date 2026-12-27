/// One future alert, measured backwards from the subscription's expiry.
class ExpiryReminder {
  const ExpiryReminder(this.lead, this.at);

  final Duration lead;
  final DateTime at;
}

const expiryReminderLeads = <Duration>[
  Duration(days: 3),
  Duration(days: 2),
  Duration(days: 1),
  Duration(hours: 12),
  Duration(hours: 6),
  Duration(hours: 3),
  Duration(hours: 1),
  Duration(minutes: 30),
];

class ReminderSubscription {
  const ReminderSubscription({
    required this.id,
    required this.expiry,
    required this.title,
    this.renewUrl,
  });

  final int id;
  final DateTime expiry;
  final String title;
  final String? renewUrl;
}

class ExpiryReminderRequest {
  const ExpiryReminderRequest({
    required this.id,
    required this.payload,
    required this.at,
    required this.lead,
    required this.title,
    required this.body,
    required this.vibrate,
    this.url,
  });

  final int id;
  final String payload;
  final DateTime at;
  final Duration lead;
  final String title;
  final String body;
  final bool vibrate;
  final String? url;
}

class ExpiryReminderPending {
  const ExpiryReminderPending(this.id, this.payload);

  final int id;
  final String? payload;
}

abstract interface class ExpiryReminderPort {
  Future<List<ExpiryReminderPending>> getPending();
  Future<void> schedule(ExpiryReminderRequest request);
  Future<void> cancel(int id);
}

/// The platform plugin retains future alarms across Dart/Activity restarts.
/// Only its own payloads are touched; unrelated app notifications stay intact.
class SubscriptionReminderScheduler {
  SubscriptionReminderScheduler(this.port);

  static const prefix = 'subscription-expiry:v1:';

  /// A scheduled notification retains its renewal link until the OS fires it.
  static String? renewalUrl(String? payload) {
    if (payload == null || !payload.startsWith(prefix)) return null;
    final separator = payload.lastIndexOf(':');
    if (separator < prefix.length) return null;
    final value = Uri.decodeComponent(payload.substring(separator + 1));
    return value.isEmpty ? null : value;
  }

  final ExpiryReminderPort port;

  Future<void> reconcile({
    required List<ReminderSubscription> profiles,
    required DateTime now,
    required String Function(Duration lead) messageFor,
    bool vibrate = true,
  }) async {
    final pending = await port.getPending();
    final owned = {
      for (final p in pending)
        if (p.payload?.startsWith(prefix) ?? false) p.payload!: p,
    };
    final wanted = <String, (ReminderSubscription, ExpiryReminder)>{};
    final valid = <String>{};
    for (final profile in profiles) {
      if (!profile.expiry.isAfter(now)) continue;
      for (var index = 0; index < expiryReminderLeads.length; index++) {
        final lead = expiryReminderLeads[index];
        final at = profile.expiry.subtract(lead);
        final payload =
            '$prefix${profile.id}:${profile.expiry.millisecondsSinceEpoch}:$index:${vibrate ? 'v' : 'q'}:${Uri.encodeComponent(profile.renewUrl ?? '')}';
        // An inexact Android alarm already queued before its threshold must be
        // allowed to arrive late (Doze); do not create a new alarm if absent.
        valid.add(payload);
        if (at.isAfter(now)) {
          wanted[payload] = (profile, ExpiryReminder(lead, at));
        }
      }
    }
    for (final old in owned.entries) {
      if (!valid.contains(old.key)) await port.cancel(old.value.id);
    }
    // Reserve unrelated notification ids as well as still-current expiry ids.
    final used = <int>{
      0,
      1,
      for (final p in pending)
        if (!owned.containsKey(p.payload) || valid.contains(p.payload)) p.id,
    };
    for (final item in wanted.entries) {
      if (owned.containsKey(item.key)) continue;
      final (profile, reminder) = item.value;
      var id = _notificationId(item.key);
      while (used.contains(id)) {
        id = id == 0x7fffffff ? 2 : id + 1;
      }
      used.add(id);
      await port.schedule(
        ExpiryReminderRequest(
          id: id,
          payload: item.key,
          at: reminder.at,
          lead: reminder.lead,
          title: profile.title,
          body: messageFor(reminder.lead),
          url: profile.renewUrl,
          vibrate: vibrate,
        ),
      );
    }
  }

  int _notificationId(String key) {
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
    }
    return hash < 2 ? hash + 2 : hash;
  }
}

List<ExpiryReminder> pendingExpiryReminders({
  required DateTime expiry,
  required DateTime now,
}) {
  if (!expiry.isAfter(now)) return const [];
  return [
    for (final lead in expiryReminderLeads)
      if (expiry.subtract(lead).isAfter(now))
        ExpiryReminder(lead, expiry.subtract(lead)),
  ];
}
