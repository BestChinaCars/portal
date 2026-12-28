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
          () =>
              LanPairingTransport().send(invitation, 'https://example.com/sub'),
          createHttpClient: (_) => client,
        );
        expect(ok, status == 200);
      }
      verify(() => request.followRedirects = false).called(4);
      verify(
        () => headers.set('authorization', 'Bearer ${invitation.token}'),
      ).called(4);
      verify(
        () => request.write(jsonEncode({'link': 'https://example.com/sub'})),
      ).called(4);
      verify(() => client.close(force: true)).called(4);
      final proxy =
          verify(() => client.findProxy = captureAny()).captured.last
              as String Function(Uri);
      expect(proxy(invitation.endpoint), 'DIRECT');
    },
  );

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

      expect(await post({'link': 7}), 400);
      expect(await post({'link': 'https://example.com', 'extra': true}), 400);
      expect(await post({'link': 'x' * 17000}), 400);
      expect(calls, 0);
      expect(await post({'link': 'https://example.com'}), 422);
      expect(await session.completed, isFalse);
      expect(await post({'link': 'https://example.com'}), 410);
      expect(calls, 1);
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
        request.write(jsonEncode(body ?? {'link': 'https://example.com/sub'}));
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      expect(await post(token: 'wrong'), 403);
      expect(await post(body: {'link': 'bad'}), 400);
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
