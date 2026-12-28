import 'dart:convert';
import 'dart:io';

import 'link.dart';
import 'link_receiver.dart';

/// Only an unwrapped invitation can start a LAN pairing. A scanner result is
/// otherwise a newline-separated list, shared by camera, image and paste.
class SubscriptionQr {
  const SubscriptionQr._({this.links = const [], this.pairing});

  final List<String> links;
  String? get link => links.length == 1 ? links.single : null;
  final PairingInvitation? pairing;
  String get value => pairing?.payload ?? links.join('\n');

  static final _happAdd = RegExp(
    r'^happ://add(?:/?\?url=|/)',
    caseSensitive: false,
  );

  static SubscriptionQr? parse(String value, {DateTime? now}) {
    if (value.length > 64 * 1024) return null;
    var text = value.trim();
    if (text.toLowerCase().startsWith('portal-pair:')) {
      final pairing = PairingInvitation.parse(text, now: now);
      return pairing == null ? null : SubscriptionQr._(pairing: pairing);
    }
    try {
      // Happ's add link can wrap an intact signed URL or a percent-encoded
      // payload. Never decode an already intact URL's query or fragment.
      final wrapper = _happAdd.firstMatch(text);
      if (wrapper != null) {
        text = text.substring(wrapper.end);
        if (!text.contains('://')) text = Uri.decodeComponent(text);
      }
      // Unwrap at most one standard or URL-safe subscription container.
      // In particular, leave vmess:// and ss:// node data for the core.
      if (!text.contains('://')) {
        if (text.startsWith('base64:')) text = text.substring('base64:'.length);
        final body = text.replaceAll(RegExp(r'\s+'), '');
        text = utf8.decode(base64.decode(base64.normalize(body)));
      }
      final links = <String>{};
      for (final line in const LineSplitter().convert(text)) {
        final input = line.trim();
        if (input.isEmpty || input.startsWith('#')) continue;
        final link = profileUrlFromQrCodes([input]);
        if (link == null || link.contains(RegExp(r'[\r\n\x00]'))) return null;
        links.add(link);
        if (links.length > 128) return null;
      }
      return links.isEmpty
          ? null
          : SubscriptionQr._(links: List.unmodifiable(links));
    } on FormatException {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  static String? first(Iterable<String?> values, {bool acceptPairing = true}) {
    for (final value in values) {
      if (value == null) continue;
      final code = parse(value);
      if (code != null && (acceptPairing || code.pairing == null)) {
        return code.value;
      }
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
