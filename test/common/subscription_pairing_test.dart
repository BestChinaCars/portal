import 'dart:convert';

import 'package:fl_clash/common/subscription_pairing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 28);
  final expires = now.add(const Duration(minutes: 5)).millisecondsSinceEpoch;
  final payload =
      'portal-pair://192.168.1.20:12345/v1'
      '?token=abcdefghijklmnopqrstuvwxyz012345&expires=$expires';

  const url = 'https://example.net/sub/a%2Fb?sig=a+b%3D&x=3#name';
  const nodes = [
    'vless://0d8c399a-8988-4af4-9897-9fc44ec48d56@example.net:443#Москва',
    'vmess://eyJhZGQiOiJleGFtcGxlLm5ldCJ9',
    'ss://YWVzLTI1Ni1nY206ZXhhbXBsZQ@example.net:8388#test',
  ];
  String encode(String data) => base64.encode(utf8.encode(data));

  test(
    'Happ add links preserve nested signatures, fragments and node data',
    () {
      for (final link in [url, ...nodes]) {
        for (final input in [
          link,
          'happ://add/$link',
          'happ://add/${Uri.encodeComponent(link)}',
          'happ://add?url=${Uri.encodeComponent(link)}',
          'happ://add/${encode(link)}',
          encode(link),
        ]) {
          expect(SubscriptionQr.parse(input)?.link, link, reason: input);
        }
      }
    },
  );

  test(
    'Happ scanner returns complete ordered bundles, never just the first link',
    () {
      final bundle =
          '#profile-title: test\r\n$url\r\n${nodes.join('\n')}\n\n$url';
      final b64 = encode(bundle);
      for (final input in [
        bundle,
        b64,
        '${b64.substring(0, 60)}\n${b64.substring(60)}',
        'happ://add/$b64',
        'happ://add/${Uri.encodeComponent(bundle)}',
        base64Url.encode(utf8.encode(bundle)).replaceAll('=', ''),
      ]) {
        final scanned = SubscriptionQr.first([null, 'unrelated', input]);
        expect(scanned, [url, ...nodes].join('\n'));
        expect(SubscriptionQr.parse(scanned!)!.link, isNull);
      }
    },
  );

  test(
    'Happ containers never bypass pairing or partly import invalid data',
    () {
      for (final input in [
        'happ://add/',
        'happ://add/%GG',
        'happ://routing/onadd/$url',
        'happ://crypt5/${encode(url)}',
        encode('not a link'),
        encode(payload),
        'happ://add/$payload',
        '$url\n$payload',
        '$url\nnot a link',
        encode('${nodes.first}\nfile:///tmp/x'),
        encode(encode(url)),
        'A' * 70000,
      ]) {
        expect(SubscriptionQr.parse(input, now: now), isNull);
      }
    },
  );

  test('pairing is distinct from an ordinary subscription', () {
    final code = SubscriptionQr.parse(payload, now: now)!;
    expect(code.pairing, isNotNull);
    expect(code.link, isNull);
    expect(code.pairing!.payload, payload);
    expect(
      SubscriptionQr.parse('https://example.com/sub')!.link,
      'https://example.com/sub',
    );
  });

  test('scanner parses only the invitation, never a links request body', () {
    final current = DateTime.now();
    final livePayload = PairingInvitation(
      host: '192.168.1.20',
      port: 12345,
      token: 'abcdefghijklmnopqrstuvwxyz012345',
      expires: current.add(const Duration(minutes: 4)),
    ).payload;
    expect(
      SubscriptionQr.first([livePayload, encode(url)], acceptPairing: false),
      url,
    );
    final code = SubscriptionQr.first([
      '{"links":["https://example.com/one","https://example.com/two"]}',
      livePayload,
    ]);
    expect(code, livePayload);
    expect(SubscriptionQr.parse(code!, now: current)!.pairing, isNotNull);
  });

  test('rejects expired, public, ambiguous and malformed pairing codes', () {
    for (final invalid in [
      payload.replaceFirst('192.168.1.20', 'example.com'),
      payload.replaceFirst('192.168.1.20', '8.8.8.8'),
      payload.replaceFirst('192.168.1.20', '127.0.0.1'),
      payload.replaceFirst('192.168.1.20', '169.254.1.1'),
      payload.replaceFirst(':12345', ':0'),
      payload.replaceFirst('/v1', '/v2'),
      payload.replaceFirst('abcdefghijklmnopqrstuvwxyz012345', 'short'),
      '$payload&token=abcdefghijklmnopqrstuvwxyz012345',
      '$payload&extra=1',
      '$payload#fragment',
      payload.replaceFirst('192.168', 'user@192.168'),
      'portal-pair://bad',
    ]) {
      expect(SubscriptionQr.parse(invalid, now: now), isNull, reason: invalid);
    }
    expect(
      SubscriptionQr.parse(payload, now: now.add(const Duration(minutes: 6))),
      isNull,
    );
  });
}
