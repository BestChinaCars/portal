import 'package:fl_clash/common/subscription_pairing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 28);
  final expires = now.add(const Duration(minutes: 5)).millisecondsSinceEpoch;
  final payload =
      'portal-pair://192.168.1.20:12345/v1'
      '?token=abcdefghijklmnopqrstuvwxyz012345&expires=$expires';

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
