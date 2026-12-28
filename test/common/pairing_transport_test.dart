import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/pairing_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:fl_clash/common/subscription_pairing.dart';

class _Client extends Mock implements HttpClient {}

class _Request extends Mock implements HttpClientRequest {}

class _Response extends Mock implements HttpClientResponse {}

class _Headers extends Mock implements HttpHeaders {}

void main() {
  test(
    'sender pins LAN endpoint, disables proxies/redirects and requires an import ACK',
    () async {
      final invitation = PairingInvitation(
        host: '192.168.1.20',
        port: 23456,
        token: 'abcdefghijklmnopqrstuvwxyz012345',
        expires: DateTime.now().add(const Duration(minutes: 4)),
      );
      final client = _Client();
      final request = _Request();
      final response = _Response();
      final headers = _Headers();
      when(
        () => client.postUrl(invitation.endpoint),
      ).thenAnswer((_) async => request);
      when(() => request.headers).thenReturn(headers);
      when(() => request.close()).thenAnswer((_) async => response);
      when(() => response.drain<void>()).thenAnswer((_) async {});
      for (final status in [200, 302, 422, 410]) {
        when(() => response.statusCode).thenReturn(status);
        final ok = await HttpOverrides.runZoned(
          () => LanPairingTransport().send(invitation, [
            'https://example.com/sub',
          ]),
          createHttpClient: (_) => client,
        );
        expect(ok, status == 200);
      }
      verify(() => request.followRedirects = false).called(4);
      verify(
        () => headers.set('authorization', 'Bearer ${invitation.token}'),
      ).called(4);
      verify(
        () => request.write(
          jsonEncode({
            'links': ['https://example.com/sub'],
          }),
        ),
      ).called(4);
      verify(() => client.close(force: true)).called(4);
      final proxy =
          verify(() => client.findProxy = captureAny()).captured.last
              as String Function(Uri);
      expect(proxy(invitation.endpoint), 'DIRECT');
      when(() => response.statusCode).thenReturn(200);
      final multiple = await HttpOverrides.runZoned(
        () => LanPairingTransport().send(invitation, [
          'https://example.com/one',
          'https://example.com/two',
        ]),
        createHttpClient: (_) => client,
      );
      expect(multiple, isTrue);
      verify(
        () => request.write(
          jsonEncode({
            'links': ['https://example.com/one', 'https://example.com/two'],
          }),
        ),
      ).called(1);
    },
  );

  test(
    'sender rejects empty, oversized and expired batches before HTTP',
    () async {
      final valid = PairingInvitation(
        host: '192.168.1.20',
        port: 23456,
        token: 'abcdefghijklmnopqrstuvwxyz012345',
        expires: DateTime.now().add(const Duration(minutes: 4)),
      );
      final expired = PairingInvitation(
        host: valid.host,
        port: valid.port,
        token: valid.token,
        expires: DateTime.now().subtract(const Duration(seconds: 1)),
      );
      final transport = LanPairingTransport();
      expect(await transport.send(valid, []), isFalse);
      expect(
        await transport.send(valid, List.filled(17, 'https://example.com')),
        isFalse,
      );
      expect(
        await transport.send(valid, ['https://example.com', 'invalid']),
        isFalse,
      );
      expect(await transport.send(expired, ['https://example.com']), isFalse);
    },
  );

  test('a new receiver cycle generates a fresh one-use token', () async {
    final transport = LanPairingTransport();
    final first = await transport.receive((_) async => true, host: '127.0.0.1');
    await first!.close();
    final second = await transport.receive(
      (_) async => true,
      host: '127.0.0.1',
    );
    addTearDown(second!.close);
    expect(first.invitation.token == second.invitation.token, isFalse);
    expect(await first.completed, isFalse);
  });

  test('one exchange imports multiple links before acknowledging', () async {
    final received = <String>[];
    final session = await LanPairingTransport().receive((link) async {
      received.add(link);
      return true;
    }, host: '127.0.0.1');
    addTearDown(session!.close);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    Future<int> post(List<String> links) async {
      final request = await client.postUrl(session.invitation.endpoint);
      request.headers.contentType = ContentType.json;
      request.headers.set(
        'Authorization',
        'Bearer ${session.invitation.token}',
      );
      request.write(jsonEncode({'links': links}));
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    final links = ['https://example.com/one', 'https://example.com/two'];
    expect(await post(links), 200);
    expect(received, links);
    expect(await session.completed, isTrue);
    expect(await post(links), 410);
  });

  test(
    'failed import consumes the session and returns 422, not success',
    () async {
      var calls = 0;
      final session = await LanPairingTransport().receive((_) async {
        calls++;
        return false;
      }, host: '127.0.0.1');
      addTearDown(session!.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<int> post(Object body) async {
        final request = await client.postUrl(session.invitation.endpoint);
        request.headers.contentType = ContentType.json;
        request.headers.set(
          'Authorization',
          'Bearer ${session.invitation.token}',
        );
        request.write(jsonEncode(body));
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(await post({'links': []}), 400);
      expect(
        await post({
          'links': [7],
        }),
        400,
      );
      expect(
        await post({
          'links': ['bad'],
        }),
        400,
      );
      expect(
        await post({
          'links': ['https://example.com', 'bad'],
        }),
        400,
      );
      expect(
        await post({
          'links': ['https://example.com'],
          'extra': true,
        }),
        400,
      );
      expect(
        await post({'links': List.filled(17, 'https://example.com')}),
        400,
      );
      expect(
        await post({
          'links': ['x' * 17000],
        }),
        400,
      );
      expect(calls, 0);
      expect(
        await post({
          'links': ['https://example.com'],
        }),
        422,
      );
      expect(await session.completed, isFalse);
      expect(
        await post({
          'links': ['https://example.com'],
        }),
        410,
      );
      expect(calls, 1);
    },
  );

  test(
    'partial failure stops the batch, returns 422 and consumes the token',
    () async {
      final received = <String>[];
      final session = await LanPairingTransport().receive((link) async {
        received.add(link);
        return !link.endsWith('/two');
      }, host: '127.0.0.1');
      addTearDown(session!.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<int> post() async {
        final request = await client.postUrl(session.invitation.endpoint);
        request.headers.contentType = ContentType.json;
        request.headers.set(
          'Authorization',
          'Bearer ${session.invitation.token}',
        );
        request.write(
          jsonEncode({
            'links': [
              'https://example.com/one',
              'https://example.com/two',
              'https://example.com/three',
            ],
          }),
        );
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(await post(), 422);
      expect(await session.completed, isFalse);
      expect(received, ['https://example.com/one', 'https://example.com/two']);
      expect(await post(), 410);
    },
  );

  test(
    'delivery acknowledges import, never accepts a second request',
    () async {
      final received = <String>[];
      final imported = Completer<bool>();
      final session = await LanPairingTransport().receive((link) async {
        received.add(link);
        return imported.future;
      }, host: '127.0.0.1');
      addTearDown(session!.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<int> post({String? token, Object? body, String? origin}) async {
        final request = await client.postUrl(session.invitation.endpoint);
        request.headers.contentType = ContentType.json;
        request.headers.set(
          'Authorization',
          'Bearer ${token ?? session.invitation.token}',
        );
        if (origin != null) request.headers.set('Origin', origin);
        request.write(
          jsonEncode(
            body ??
                {
                  'links': ['https://example.com/sub'],
                },
          ),
        );
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(await post(token: 'wrong'), 403);
      expect(
        await post(
          body: {
            'links': ['bad'],
          },
        ),
        400,
      );
      expect(await post(origin: 'https://evil.example'), 403);
      var acknowledged = false;
      final pending = post().then((status) {
        acknowledged = true;
        return status;
      });
      while (received.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(acknowledged, isFalse);
      expect(await post(), 410);
      final closing = session.close();
      imported.complete(true);
      expect(await pending, 200);
      expect(await session.completed, isTrue);
      await closing;
      expect(received, ['https://example.com/sub']);
    },
  );

  test(
    'expired sessions and import failures never acknowledge success',
    () async {
      final session = await LanPairingTransport().receive(
        (_) async => false,
        host: '127.0.0.1',
        lifetime: const Duration(milliseconds: 20),
      );
      expect(await session!.completed, isFalse);
      await session.close();
    },
  );
}
