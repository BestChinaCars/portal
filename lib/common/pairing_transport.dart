import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'link.dart';
import 'link_receiver.dart';
import 'subscription_pairing.dart';

typedef PairingImport = Future<bool> Function(String link);

abstract interface class PairingSession {
  PairingInvitation get invitation;
  Future<bool> get completed;
  Future<void> close();
}

abstract interface class PairingTransport {
  Future<PairingSession?> receive(PairingImport import);
  Future<bool> send(PairingInvitation invitation, List<String> links);
}

/// Manual, credential-bearing transfer over a trusted LAN only. Like
/// LinkReceiver, this uses HTTP, not an Internet relay. No URLs/tokens are logged.
class LanPairingTransport implements PairingTransport {
  static const maxLinks = 16;

  @override
  Future<PairingSession?> receive(
    PairingImport import, {
    @visibleForTesting String? host,
    @visibleForTesting Duration lifetime = PairingInvitation.lifetime,
  }) async {
    host ??= await LinkReceiver.lanHost();
    if (host == null) return null;
    final server = await HttpServer.bind(InternetAddress(host), 0);
    final random = Random.secure();
    final invitation = PairingInvitation(
      host: host,
      port: server.port,
      token: base64Url.encode(List.generate(24, (_) => random.nextInt(256))),
      expires: DateTime.now().add(lifetime),
    );
    return _LanPairingSession(server, invitation, import, lifetime);
  }

  @override
  Future<bool> send(PairingInvitation invitation, List<String> links) async {
    // Revalidate after the user has chosen subscriptions: the QR may have
    // expired while the picker was open. Never follow redirects or use a proxy.
    if (PairingInvitation.parse(invitation.payload) == null ||
        links.isEmpty ||
        links.length > maxLinks ||
        links.any((link) => profileUrlFromQrCodes([link]) == null) ||
        utf8.encode(jsonEncode({'links': links})).length > 16 * 1024) {
      return false;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = (_) => 'DIRECT';
    try {
      return await (() async {
        final request = await client.postUrl(invitation.endpoint);
        request.followRedirects = false;
        request.headers
          ..contentType = ContentType.json
          ..set(HttpHeaders.authorizationHeader, 'Bearer ${invitation.token}');
        request.write(jsonEncode({'links': links}));
        final response = await request.close();
        // A 200 is emitted only after the receiving import commits successfully.
        final ok = response.statusCode == HttpStatus.ok;
        await response.drain<void>();
        return ok;
      })().timeout(const Duration(minutes: 2));
    } on Exception {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}

class _LanPairingSession implements PairingSession {
  _LanPairingSession(
    this._server,
    this.invitation,
    this._import,
    Duration ttl,
  ) {
    _expiry = Timer(ttl, () {
      if (!_claimed) unawaited(close());
    });
    _server.listen((request) {
      unawaited(
        _handle(request).catchError((Object _) {
          try {
            request.response.statusCode = HttpStatus.badRequest;
          } on StateError {
            // The peer may disconnect after headers have been sent.
          }
          return request.response.close().then<void>(
            (_) {},
            onError: (Object _) {},
          );
        }),
      );
    }, onError: (Object _) {});
  }

  final HttpServer _server;
  final PairingImport _import;
  @override
  final PairingInvitation invitation;
  final _completed = Completer<bool>();
  late Timer _expiry;
  bool _claimed = false;
  bool _closed = false;

  @override
  Future<bool> get completed => _completed.future;

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    Future<void> reject(int status) async {
      response.statusCode = status;
      await response.close();
    }

    if (_closed || _claimed || !DateTime.now().isBefore(invitation.expires)) {
      return reject(HttpStatus.gone);
    }
    if (request.uri.toString() != '/v1/subscription') {
      return reject(HttpStatus.notFound);
    }
    if (request.method != 'POST') return reject(HttpStatus.methodNotAllowed);
    if (request.headers.value('origin') != null ||
        request.headers.value(HttpHeaders.authorizationHeader) !=
            'Bearer ${invitation.token}') {
      return reject(HttpStatus.forbidden);
    }
    if (request.headers.contentType?.mimeType != 'application/json' ||
        request.contentLength > 16 * 1024) {
      return reject(HttpStatus.badRequest);
    }
    final bytes = <int>[];
    try {
      await for (final chunk in request.timeout(const Duration(seconds: 5))) {
        bytes.addAll(chunk);
        if (bytes.length > 16 * 1024) {
          return await reject(HttpStatus.badRequest);
        }
      }
      final body = jsonDecode(utf8.decode(bytes));
      if (body is! Map ||
          body.length != 1 ||
          body['links'] is! List ||
          (body['links'] as List).isEmpty ||
          (body['links'] as List).length > LanPairingTransport.maxLinks) {
        return await reject(HttpStatus.badRequest);
      }
      final links = <String>[];
      for (final value in body['links'] as List) {
        if (value is! String) return await reject(HttpStatus.badRequest);
        final link = profileUrlFromQrCodes([value]);
        if (link == null) return await reject(HttpStatus.badRequest);
        links.add(link);
      }
      // Claim before the first await: concurrent valid requests cannot import twice.
      if (_closed || _claimed || !DateTime.now().isBefore(invitation.expires)) {
        return await reject(HttpStatus.gone);
      }
      _claimed = true;
      var imported = true;
      try {
        for (final link in links) {
          if (!await _import(link)) {
            imported = false;
            break;
          }
        }
      } catch (_) {
        imported = false;
      }
      try {
        response.statusCode = imported
            ? HttpStatus.ok
            : HttpStatus.unprocessableEntity;
        await response.close();
      } finally {
        // Finish only this claimed request, including if its peer disconnects.
        // Malformed concurrent requests must never complete another import.
        _expiry.cancel();
        final remaining = invitation.expires.difference(DateTime.now());
        _expiry = Timer(remaining.isNegative ? Duration.zero : remaining, () {
          unawaited(close());
        });
        if (!_completed.isCompleted) _completed.complete(imported);
      }
    } on FormatException {
      return reject(HttpStatus.badRequest);
    } on TimeoutException {
      return reject(HttpStatus.requestTimeout);
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    // Importing can replace the empty start page. Finish the HTTP acknowledgement
    // before tearing its receiver down; the phone must observe the committed import.
    if (_claimed && !_completed.isCompleted) await _completed.future;
    _expiry.cancel();
    if (!_completed.isCompleted) _completed.complete(false);
    await _server.close(force: true);
  }
}
