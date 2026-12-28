import 'dart:io';

import 'link.dart';
import 'link_receiver.dart';

/// A separate scheme prevents a pairing invitation being imported as a profile.
class SubscriptionQr {
  const SubscriptionQr._({this.link, this.pairing});

  final String? link;
  final PairingInvitation? pairing;
  String get value => pairing?.payload ?? link!;

  static SubscriptionQr? parse(String value, {DateTime? now}) {
    final text = value.trim();
    if (text.toLowerCase().startsWith('portal-pair:')) {
      final pairing = PairingInvitation.parse(text, now: now);
      return pairing == null ? null : SubscriptionQr._(pairing: pairing);
    }
    final link = profileUrlFromQrCodes([text]);
    return link == null ? null : SubscriptionQr._(link: link);
  }

  static String? first(Iterable<String?> values) {
    for (final value in values) {
      if (value == null) continue;
      final code = parse(value);
      if (code != null) return code.value;
    }
    return null;
  }
}

class PairingInvitation {
  static const lifetime = Duration(minutes: 5);
  const PairingInvitation({
    required this.host,
    required this.port,
    required this.token,
    required this.expires,
  });

  final String host;
  final int port;
  final String token;
  final DateTime expires;

  String get payload => Uri(
    scheme: 'portal-pair',
    host: host,
    port: port,
    path: '/v1',
    queryParameters: {
      'token': token,
      'expires': '${expires.millisecondsSinceEpoch}',
    },
  ).toString();

  Uri get endpoint =>
      Uri(scheme: 'http', host: host, port: port, path: '/v1/subscription');

  static PairingInvitation? parse(String value, {DateTime? now}) {
    try {
      if (value.length > 512) return null;
      final uri = Uri.parse(value);
      if (uri.scheme != 'portal-pair' ||
          uri.path != '/v1' ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment ||
          !uri.hasPort ||
          uri.port < 1 ||
          uri.port > 65535) {
        return null;
      }
      // Literal RFC1918 IPv4 only: no DNS rebinding, localhost, link-local,
      // public endpoints, alternative number forms or arbitrary URL paths.
      final address = InternetAddress.tryParse(uri.host);
      if (address == null ||
          address.address != uri.host ||
          LinkReceiver.lanAddress([address]) == null) {
        return null;
      }
      final query = uri.queryParametersAll;
      if (query.length != 2 ||
          query['token']?.length != 1 ||
          query['expires']?.length != 1) {
        return null;
      }
      final token = query['token']!.single;
      if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(token)) return null;
      final epoch = int.tryParse(query['expires']!.single);
      if (epoch == null) return null;
      final expires = DateTime.fromMillisecondsSinceEpoch(epoch);
      final remaining = expires.difference(now ?? DateTime.now());
      if (remaining <= Duration.zero || remaining > lifetime) return null;
      return PairingInvitation(
        host: uri.host,
        port: uri.port,
        token: token,
        expires: expires,
      );
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }
}
