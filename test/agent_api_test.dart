import 'dart:async';
import 'dart:convert';
import 'package:fl_clash/agent/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AgentApi api;
  late Completer<bool> consent;
  var revision = 'r1';
  var calls = 0;
  const key = '736def90-59d1-46c7-b032-e093c75420ad';
  const full = ['observe', 'probe', 'mode.write', 'diagnostics', 'logs.read'];
  Future<Json> send(
    String path, {
    String method = 'GET',
    List<String> scopes = full,
    Json body = const {},
    String rev = 'r1',
    String id = key,
    Json query = const {},
  }) => api.handle({
    'method': method,
    'path': '/v1/$path',
    'deviceId': 'd',
    'body': body,
    'query': query,
    'scopes': scopes,
    'key': id,
    'revision': rev,
    'expiresAt': DateTime.now()
        .toUtc()
        .add(const Duration(minutes: 10))
        .toIso8601String(),
  });
  setUp(() {
    revision = 'r1';
    calls = 0;
    consent = Completer<bool>();
    api = AgentApi(
      snapshot: () async => AgentView(
        state: {
          'mode': 'simple',
          'controlRevision': revision,
          'phase': 'Off',
          'connected': false,
          'generation': '2',
          'desiredEngine': 'xray',
        },
        engines: const {
          'mihomo': {'usable': true},
          'xray': {'usable': true},
        },
        available: const {'mode', 'delay-tests', 'servers', 'doctor'},
        catalogs: const {
          's': {
            'scopeId': 's',
            'catalogRevision': 'c',
            'items': [
              {'id': 'n1', 'alias': 'Portal 1', 'measurable': true},
              {'id': 'n2', 'alias': 'Portal 2'},
            ],
          },
        },
        commit: (action, body, guard) async {
          guard();
          calls++;
          if (action == 'delay-tests') {
            return {
              'row': <String, dynamic>{
                'serverId': body['serverId'],
                'status': 'ok',
                'ms': 23,
              },
            };
          }
          return {'mode': body['mode']};
        },
      ),
      approve: (_, _) => consent.future,
    );
  });
  tearDown(() => api.dispose());
  test(
    'read-only cannot change mode, start a probe, inspect logs or trigger consent',
    () async {
      for (final path in ['mode', 'delay-tests', 'logs']) {
        expect(
          (await send(
            path,
            method: path == 'mode'
                ? 'PUT'
                : path == 'logs'
                ? 'GET'
                : 'POST',
            scopes: ['observe'],
          ))['status'],
          403,
        );
      }
      expect((await send('filters'))['code'], 'unsupported_capability');
      expect((await send('state'))['data']['connected'], false);
      final caps = (await send('capabilities', scopes: ['observe']))['data'];
      expect(caps['features']['POST /v1/delay-tests']['granted'], false);
      expect(caps['features']['GET /v1/filters']['xray']['supported'], false);
      expect(calls, 0);
    },
  );
  test(
    'membership, unknown inputs and missing guard fail before effects',
    () async {
      for (final extra in [
        {'serverId': 'bad'},
        {'url': 'https://example.invalid'},
        {'intent': 'select_fastest'},
      ]) {
        final r = await send(
          'delay-tests',
          method: 'POST',
          body: {
            'intent': 'measure',
            'scopeId': 's',
            'serverId': 'n1',
            'catalogRevision': 'c',
            ...extra,
          },
        );
        expect(r['status'], greaterThanOrEqualTo(400));
      }
      expect(
        (await send(
          'mode',
          method: 'PUT',
          body: {'mode': 'network'},
          rev: '',
        ))['status'],
        428,
      );
      expect(calls, 0);
    },
  );
  test('approval binds the revision; stale approval cannot run', () async {
    final r = await send('mode', method: 'PUT', body: {'mode': 'network'});
    expect(r['status'], 202);
    expect(r['data']['status'], 'awaiting_user');
    revision = 'r2';
    consent.complete(true);
    await pumpEventQueue();
    final op = await send('operations/${r['data']['id']}');
    expect(op['data']['problem']['code'], 'stale_control');
    expect(calls, 0);
  });
  test(
    'same key returns one operation before stale checks; different input conflicts',
    () async {
      Future<Json> change([String mode = 'network']) =>
          send('mode', method: 'PUT', body: {'mode': mode});
      final first = await change();
      consent.complete(true);
      await pumpEventQueue();
      revision = 'r2';
      final second = await change();
      expect(second['location'], first['location']);
      expect(second['data']['status'], 'succeeded');
      expect(calls, 1);
      expect((await change('simple'))['code'], 'key_reused');
      expect(
        (await send(
          'operations/${first['data']['id']}',
          scopes: ['observe'],
        ))['status'],
        403,
      );
    },
  );
  test('a valid measurement has one scoped result and never selects', () async {
    final r = await send(
      'delay-tests',
      method: 'POST',
      body: {
        'intent': 'measure',
        'scopeId': 's',
        'serverId': 'n1',
        'catalogRevision': 'c',
      },
    );
    expect(r['status'], 202);
    await pumpEventQueue();
    final op = (await send('operations/${r['data']['id']}'))['data'];
    final result = op['result'];
    expect(result['selectionChanged'], false);
    final url = 'delay-tests/${result['testId']}/results';
    expect((await send(url))['data']['items'].first['ms'], 23);
    expect((await send(url, scopes: ['observe']))['status'], 403);
    expect(calls, 1);
  });
  test('membership without an explicit measurable flag fails closed', () async {
    final response = await send(
      'delay-tests',
      method: 'POST',
      body: {
        'scopeId': 's',
        'catalogRevision': 'c',
        'serverId': 'n2',
        'intent': 'measure',
      },
    );
    expect(response['code'], 'invalid_target');
    expect(calls, 0);
  });
  test('token substitution invalidates pending local approval', () async {
    await send('mode', method: 'PUT', body: {'mode': 'network'});
    api.replaceSession();
    consent.complete(true);
    await pumpEventQueue();
    expect(calls, 0);
  });
  test('revoke during approval prevents commit', () async {
    await send('mode', method: 'PUT', body: {'mode': 'network'});
    api.dispose();
    consent.complete(true);
    await pumpEventQueue();
    expect(calls, 0);
  });
  test('cursor cannot be reused after revision changes', () async {
    final page = (await send('servers', query: {'limit': '1'}))['data'];
    expect(page['items'], hasLength(1));
    revision = 'r2';
    expect(
      (await send('servers', query: {'cursor': page['nextCursor']}))['status'],
      410,
    );
  });
  test(
    'doctor is passive and does not infer reachability from status',
    () async {
      final r = await send(
        'doctor',
        method: 'POST',
        body: {
          'checks': ['route', 'runtime'],
          'activeProbe': false,
        },
      );
      await pumpEventQueue();
      final op = (await send('operations/${r['data']['id']}'))['data'];
      expect(op['result']['reachability'], 'unknown');
      expect(jsonEncode(op), isNot(contains('http')));
      expect(calls, 0);
    },
  );
}
