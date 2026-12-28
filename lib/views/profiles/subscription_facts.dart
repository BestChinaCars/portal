import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/models/provider_headers.dart';

/// The two facts every subscription shows, in one place.
///
/// The list and the working screen must say the same thing, and a panel that sends no usage
/// must still produce the same shape — a dash, never a missing line.
class SubscriptionFacts {
  const SubscriptionFacts._(this.traffic, this.expiry, this.mark);

  final String traffic;
  final String expiry;
  final String mark;

  static SubscriptionFacts of(Profile profile) {
    final info = profile.subscriptionInfo;
    final traffic = profile.subscriptionTrafficText ?? '— / —';
    final expire = info?.expireDate;
    final mark = expire == null
        ? '⏳'
        : expire.isAfter(DateTime.now())
            ? '✅'
            : '❌';
    return SubscriptionFacts._(traffic, expire == null ? '—' : _dayMonthYear(expire), mark);
  }

  /// Words for the two facts live in the ARB files, not here: a hardcoded Russian label
  /// spilled into the English and Chinese interface.
}

/// 25.12.2026 — the shape the owner reads at a glance, without a locale library.
String _dayMonthYear(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}.'
    '${date.month.toString().padLeft(2, '0')}.${date.year}';
