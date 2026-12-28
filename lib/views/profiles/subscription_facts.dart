import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/models/provider_headers.dart';

/// The same identity is used on the ticket and in its passport. A panel name,
/// a local label and the plan are often three copies of the same string.
class SubscriptionIdentity {
  SubscriptionIdentity.of(Profile profile) {
    final headers = profile.headers;
    final seen = <String>{};
    String? safe(String? raw) {
      final value = raw?.trim();
      if (value == null ||
          value.isEmpty ||
          value.contains('://') ||
          value.contains(RegExp(r'[\r\n]'))) {
        return null;
      }
      return value;
    }

    String? unique(String? raw) {
      final value = safe(raw);
      return value != null && seen.add(value.toLowerCase()) ? value : null;
    }

    final label = safe(profile.label);
    final plan = safe(headers.subscriptionName);
    final service = safe(headers.title);
    // Legacy profiles may only have a saved email or a "name | email"
    // title. Never look through a URL, announcement, or node credentials.
    String? address(String? text) {
      if (text == null) return null;
      final parts = text.split(RegExp(r'\s+[|·•]\s+'));
      if (parts.length > 2) return null;
      return ProviderHeaders.isEmail(parts.last) ? parts.last : null;
    }

    final contact =
        headers.email ??
        address(headers.username) ??
        address(label) ??
        address(plan) ??
        address(service);
    String? name(String? text) {
      final value = ProviderHeaders.nameFromTitle(text);
      return value == null || ProviderHeaders.isEmail(value) ? null : value;
    }

    final local = label == profile.defaultLabel ? null : name(label);
    final provider = safe(headers.serviceName);
    title =
        unique(
          name(plan) ??
              local ??
              name(service) ??
              provider ??
              contact ??
              profile.defaultLabel,
        ) ??
        profile.id.toString();
    email = unique(contact);
    username = unique(headers.username);
    alias = unique(local);
    providers = [?unique(provider), ?unique(name(service))];
  }

  late final String title;
  late final String? email, username, alias;
  late final List<String> providers;
}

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
    return SubscriptionFacts._(
      traffic,
      expire == null ? '—' : _dayMonthYear(expire),
      mark,
    );
  }

  /// Words for the two facts live in the ARB files, not here: a hardcoded Russian label
  /// spilled into the English and Chinese interface.
}

/// 25.12.2026 — the shape the owner reads at a glance, without a locale library.
String _dayMonthYear(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}.'
    '${date.month.toString().padLeft(2, '0')}.${date.year}';
