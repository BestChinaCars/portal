import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

// A gateway incarnation serves exactly one disposable grant. No durable
// credentials, cross-grant operation lookups or automatic replay after exit.
typedef Json = Map<String, dynamic>;
typedef Guard = void Function();
typedef Commit = Future<Json> Function(String action, Json body, Guard guard);

final _random = Random.secure();
String opaqueId() =>
    base64Url.encode(List.generate(18, (_) => _random.nextInt(256)));
String utcNow() => DateTime.now().toUtc().toIso8601String();

class AgentFailure implements Exception {
  const AgentFailure(this.status, this.code);
  final int status;
  final String code;
  Json get problem => {'status': status, 'code': code};
}

const invalid = AgentFailure(400, 'invalid_request');
const stale = AgentFailure(412, 'stale_control');
const unavailable = AgentFailure(503, 'runtime_unavailable');
const unsupported = AgentFailure(422, 'unsupported_capability');
const expired = AgentFailure(410, 'cursor_expired');
const unauthorized = AgentFailure(401, 'unauthorized');

class AgentView {
  const AgentView({
    required this.state,
    required this.engines,
    required this.available,
    required this.catalogs,
    required this.commit,
    this.filters = const [],
    this.profiles = const [],
    this.version = '',
    this.foreground = true,
    this.traffic,
    this.readTotals,
  });
  final Json state, engines;
  final String version;
  final bool foreground;
  final Set<String> available;
  final Map<String, Json> catalogs;
  final List<Json> filters, profiles;
  final Json? traffic;
  final Future<Json?> Function()? readTotals;
  final Commit commit;
  String get revision => state['controlRevision'];
  bool get simple => state['mode'] == 'simple';
}

const _routes = {
  'GET capabilities': 'observe',
  'GET state': 'observe',
  'GET operations/{id}': 'observe',
  'POST connect': 'tunnel.start',
  'POST disconnect': 'tunnel.stop',
  'GET filters': 'observe',
  'GET servers': 'observe',
  'PUT selection': 'route.write',
  'POST delay-tests': 'probe',
  'GET delay-tests/{id}/results': 'probe',
  'GET traffic': 'observe',
  'GET logs': 'logs.read',
  'GET profiles': 'profiles.read',
  'GET profiles/{id}': 'profiles.read',
  'PUT mode': 'mode.write',
  'POST doctor': 'diagnostics',
};
const _deferred = {
  'POST park': 'tunnel.stop',
  'POST resume': 'tunnel.start',
  'PUT auto-fastest': 'route.write',
  'GET traffic/filters': 'traffic.filters',
  'GET connections': 'connections.read',
  'DELETE connections/{id}': 'connections.close',
  'GET events': 'observe',
  'POST profiles': 'profiles.write',
  'POST profiles/{id}/refresh': 'profiles.write',
  'POST profiles/{id}/activate': 'profiles.write',
  'POST profiles/{id}/rollback': 'profiles.restore',
  'GET imports/{id}': 'profiles.write',
  'POST imports/{id}/decision': 'profiles.write',
  'GET on-demand': 'policy.read',
  'GET on-demand/excluded-ssids': 'policy.read',
  'POST on-demand/excluded-ssids': 'policy.write',
  'DELETE on-demand/excluded-ssids/{id}': 'policy.write',
  'GET settings': 'observe',
  'PATCH settings': 'settings.write',
  'GET updates': 'observe',
  'POST updates/check': 'updates.check',
};
const _needsConsent = {'connect', 'disconnect', 'selection', 'mode'};
const _conditional = {
  'connect',
  'disconnect',
  'selection',
  'mode',
  'servers',
  'filters',
  'delay-tests',
  'traffic',
};
const _levels = ['debug', 'info', 'warn', 'error'];
final _uuid = RegExp(r'^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$');

typedef _Job = ({String digest, String scope, Json op});
typedef _Page = ({
  String revision,
  String binding,
  String snapshot,
  String asOf,
  DateTime expires,
  List items,
  Json extra,
  int index,
});

class AgentApi {
  AgentApi({required this.snapshot, required this.approve});
  final Future<AgentView> Function() snapshot;
  final Future<bool> Function(String action, Json target) approve;
  final _instance = opaqueId();
  final _digest = Hmac(sha256, utf8.encode(opaqueId()));
  final _jobs = <String, _Job>{};
  final _results = <String, Json>{};
  final _pages = <String, _Page>{};
  final _events = <Json>[];
  String? _lastRevision;
  bool _closed = false, _busy = false;
  int _session = 0;
  void replaceSession() {
    _session++;
  }

  void dispose() {
    _closed = true;
    _jobs.clear();
    _pages.clear();
    _results.clear();
    _events.clear();
  }

  void _log(String code, AgentView view, {bool warning = false}) {
    if (_closed) return;
    if (_events.length == 256) _events.removeLast();
    _events.insert(0, {
      'id': opaqueId(),
      'at': utcNow(),
      'source': 'app',
      'code': code,
      'level': warning ? 'warn' : 'info',
      'generation': view.state['generation'],
      'fields': {'phase': view.state['phase'], 'mode': view.state['mode']},
    });
  }

  Json _features(AgentView v, List scopes) {
    Json engine(String name, String route) {
      final path = route.split(' ').last;
      final supported =
          _routes.containsKey(route) && !(name == 'xray' && path == 'filters');
      final wrong =
          _conditional.contains(path) && v.state['desiredEngine'] != name;
      final ready =
          supported &&
          !wrong &&
          (!_conditional.contains(path) || v.available.contains(path));
      return {
        'supported': supported,
        'available': ready,
        if (!ready)
          'reason': !supported
              ? 'unsupported_capability'
              : wrong
              ? 'wrong_mode'
              : 'runtime_unavailable',
        if (path == 'delay-tests') ...{
          'intents': ['measure'],
          'offline': name == 'xray',
          'singleOnly': true,
        },
      };
    }

    return {
      for (final e in {..._routes, ..._deferred}.entries)
        e.key.replaceFirst(' ', ' /v1/'): {
          'scope': e.value,
          'granted': scopes.contains(e.value),
          'approval': _needsConsent.contains(e.key.split(' ').last)
              ? 'required'
              : 'none',
          'mihomo': engine('mihomo', e.key),
          'xray': engine('xray', e.key),
        },
    };
  }

  Future<Json> handle(Json req) async {
    try {
      return await _dispatch(req);
    } on AgentFailure catch (e) {
      return e.problem;
    } catch (_) {
      return const AgentFailure(500, 'internal').problem;
    }
  }

  Future<Json> _dispatch(Json req) async {
    final session = _session;
    final deadline = DateTime.parse(req['expiresAt']);
    void guard() {
      if (_closed ||
          session != _session ||
          !DateTime.now().isBefore(deadline)) {
        throw unauthorized;
      }
    }

    guard();
    final scopes = req['scopes'] as List;
    final path = (req['path'] as String).substring(4);
    final parts = path.split('/');
    final template = switch (parts) {
      ['profiles', _, 'activate' || 'rollback' || 'refresh'] =>
        'profiles/{id}/${parts.last}',
      ['connections' || 'imports', _] => '${parts.first}/{id}',
      ['imports', _, 'decision'] => 'imports/{id}/decision',
      ['on-demand', 'excluded-ssids', _] => 'on-demand/excluded-ssids/{id}',
      ['operations' || 'profiles', _] => '${parts.first}/{id}',
      ['delay-tests', _, 'results'] => 'delay-tests/{id}/results',
      _ => path,
    };
    final route = '${req['method']} $template';
    final scope = _routes[route];
    if (scope == null) {
      if (_deferred.containsKey(route)) throw unsupported;
      throw const AgentFailure(404, 'not_found');
    }
    if (!scopes.contains('observe') || !scopes.contains(scope)) {
      throw const AgentFailure(403, 'insufficient_scope');
    }
    final query = req['query'] as Json;
    final body = req['body'] as Json;
    Json ok(Object value) => {'status': 200, 'data': value};
    final write = req['method'] != 'GET';
    final paged = {
      'profiles',
      'logs',
      'filters',
      'servers',
      'delay-tests/{id}/results',
    }.contains(template);
    final keys = {
      if (paged) ...['limit', 'cursor'],
      if (path == 'servers') 'scopeId',
      if (path == 'logs') ...['level', 'source'],
    };
    if (query.keys.any((k) => !keys.contains(k))) throw invalid;
    if (template == 'operations/{id}') {
      final job = _jobs.values.where((j) => j.op['id'] == parts[1]).firstOrNull;
      if (job == null) throw const AgentFailure(404, 'not_found');
      if (!scopes.contains(job.scope)) {
        throw const AgentFailure(403, 'insufficient_scope');
      }
      return ok(job.op);
    }
    final key = (req['key'] as String).toLowerCase();
    final revision = req['revision'] as String;
    final digest = _digest
        .convert(
          utf8.encode(jsonEncode([route, revision, SplayTreeMap.of(body)])),
        )
        .toString();
    Json accepted(Json op) => {
      'status': 202,
      'data': Map.of(op),
      'location': '/v1/operations/${op['id']}',
    };
    if (write) {
      if (!_uuid.hasMatch(key)) throw invalid;
      if (revision.isEmpty) throw const AgentFailure(428, 'revision_required');
      final old = _jobs[key];
      if (old != null) {
        if (old.digest != digest) throw const AgentFailure(409, 'key_reused');
        return accepted(old.op);
      }
    }
    final v = await snapshot().timeout(const Duration(seconds: 7));
    guard();
    if (_lastRevision != v.revision) {
      _log('runtime_snapshot', v);
      _lastRevision = v.revision;
    }
    if (write) {
      // A second client request could have reserved this key during snapshot.
      final existing = _jobs[key];
      if (existing != null) {
        if (existing.digest != digest) {
          throw const AgentFailure(409, 'key_reused');
        }
        return accepted(existing.op);
      }
      if (v.revision != revision) throw stale;
      _validate(path, body, v);
      if (_busy) throw const AgentFailure(409, 'busy');
      if (_jobs.length >= 320) throw const AgentFailure(429, 'rate_limited');
      final consent = _needsConsent.contains(path);
      final op = <String, dynamic>{
        'id': opaqueId(),
        'action': path,
        'status': consent ? 'awaiting_user' : 'running',
        'controlRevision': revision,
        'progress': null,
        'changed': null,
        'result': null,
        'problem': null,
        'finishedAt': null,
        if (consent)
          'interaction': {
            'kind': path,
            'expiresAt': DateTime.now()
                .toUtc()
                .add(const Duration(seconds: 60))
                .toIso8601String(),
          },
      };
      _jobs[key] = (op: op, digest: digest, scope: scope);
      _busy = true;
      final response = accepted(op);
      unawaited(_run(op, v, body, guard));
      return response;
    }
    if (path == 'filters' && v.simple) throw unsupported;
    if (_conditional.contains(path) && !v.available.contains(path)) {
      throw unavailable;
    }
    final bind = jsonEncode([
      path,
      query['scopeId'],
      query['level'],
      query['source'],
    ]);
    Json page(List items, [Json extra = const {}]) =>
        ok(_page(query, bind, v.revision, items, extra));
    switch (template) {
      case 'state':
        return ok({
          ...v.state,
          'instanceId': _instance,
          'observedAt': utcNow(),
        });
      case 'capabilities':
        return ok({
          'api': '1.0',
          'appVersion': v.version,
          'deviceId': req['deviceId'],
          'platform': Platform.operatingSystem,
          'transport': 'loopback',
          'foreground': v.foreground,
          'scopes': scopes,
          'engines': v.engines,
          'features': _features(v, scopes),
          'streams': [],
          'limits': {'pageMax': 200, 'streams': 0},
        });
      case 'profiles':
        return page(v.profiles);
      case 'profiles/{id}':
        final p = v.profiles.where((p) => p['id'] == parts[1]).firstOrNull;
        if (p != null) return ok(p);
      case 'filters':
        return page(v.filters);
      case 'servers':
        final scopeId =
            query['scopeId'] ?? (v.simple ? v.catalogs.keys.firstOrNull : null);
        final cat = v.catalogs[scopeId];
        if (cat == null) throw const AgentFailure(422, 'invalid_target');
        return page(cat['items'], Map.of(cat)..remove('items'));
      case 'delay-tests/{id}/results':
        final data = _results[parts[1]];
        if (data != null) {
          return page(data['items'], Map.of(data)..remove('items'));
        }
      case 'traffic':
        final sample = v.traffic ?? await v.readTotals?.call();
        guard();
        return ok(sample ?? (throw unavailable));
      case 'logs':
        final minimum = _levels.indexOf(query['level'] ?? 'debug');
        if (minimum < 0 ||
            ![null, 'app', 'mihomo', 'xray'].contains(query['source'])) {
          throw invalid;
        }
        return page(
          _events
              .where(
                (ev) =>
                    DateTime.now()
                            .difference(DateTime.parse(ev['at']))
                            .inSeconds <
                        60 &&
                    _levels.indexOf(ev['level']) >= minimum &&
                    (query['source'] == null ||
                        query['source'] == ev['source']),
              )
              .toList(),
        );
    }
    throw const AgentFailure(404, 'not_found');
  }

  Json _page(Json query, String bind, String revision, List items, Json extra) {
    final count = int.tryParse(query['limit'] ?? '50') ?? 0;
    if (count < 1 || count > 200) throw invalid;
    final now = DateTime.now();
    _pages.removeWhere((_, p) => !now.isBefore(p.expires));
    final cursor = query['cursor'];
    final p = cursor == null
        ? (
            binding: bind,
            revision: revision,
            items: items,
            extra: extra,
            index: 0,
            snapshot: opaqueId(),
            expires: now.add(const Duration(seconds: 60)),
            asOf: utcNow(),
          )
        : _pages[cursor];
    if (p == null || p.binding != bind || p.revision != revision) throw expired;
    String? next;
    if (p.index + count < p.items.length) {
      if (_pages.length >= 32) _pages.remove(_pages.keys.first);
      next = opaqueId();
      _pages[next] = (
        binding: bind,
        revision: revision,
        items: p.items,
        extra: p.extra,
        index: p.index + count,
        snapshot: p.snapshot,
        expires: p.expires,
        asOf: p.asOf,
      );
    }
    return {
      ...p.extra,
      'snapshotId': p.snapshot,
      'asOf': p.asOf,
      'nextCursor': next,
      'items': p.items.skip(p.index).take(count).toList(),
    };
  }

  void _validate(String path, Json body, AgentView v) {
    switch (path) {
      case 'connect':
      case 'disconnect':
        if (body.isNotEmpty) throw invalid;
      case 'mode':
        if (body.length != 1 || !['network', 'simple'].contains(body['mode'])) {
          throw invalid;
        }
      case 'selection':
      case 'delay-tests':
        final probe = path == 'delay-tests';
        if (body.length != (probe ? 4 : 3) ||
            probe && body['intent'] != 'measure') {
          throw invalid;
        }
        final cat = v.catalogs[body['scopeId']];
        if (cat == null || cat['catalogRevision'] != body['catalogRevision']) {
          throw stale;
        }
        final row = (cat['items'] as List)
            .where((row) => row['id'] == body['serverId'])
            .firstOrNull;
        if (row == null || row[probe ? 'measurable' : 'selectable'] != true) {
          throw const AgentFailure(422, 'invalid_target');
        }
      case 'doctor':
        final checks = body['checks'];
        if (body.length != 2 ||
            body['activeProbe'] != false ||
            checks is! List ||
            checks.isEmpty ||
            checks.any(
              (k) => ![
                'profile',
                'runtime',
                'route',
                'permissions',
                'counters',
              ].contains(k),
            )) {
          throw invalid;
        }
    }
    if (!v.available.contains(path)) throw unavailable;
  }

  Future<void> _run(Json op, AgentView v, Json body, Guard guard) async {
    final action = op['action'] as String;
    try {
      if (_needsConsent.contains(action)) {
        final approved = await approve(
          action,
          body,
        ).timeout(const Duration(seconds: 60), onTimeout: () => false);
        guard();
        if (!approved) throw const AgentFailure(403, 'policy_denied');
        final fresh = await snapshot().timeout(const Duration(seconds: 7));
        guard();
        if (fresh.revision != v.revision) throw stale;
        _validate(action, body, fresh);
        v = fresh;
      }
      guard();
      op['status'] = 'running';
      op.remove('interaction');
      final result = action == 'doctor'
          ? _doctor(v, body)
          : await v.commit(action, body, guard);
      if (_closed) return;
      if (action == 'delay-tests') {
        final id = opaqueId();
        final row = result.remove('row') as Json;
        _results[id] = {
          'scopeId': body['scopeId'],
          'catalogRevision': body['catalogRevision'],
          'items': [row],
          'complete': true,
        };
        final ok = row['status'] == 'ok';
        final timeout = row['status'] == 'timeout';
        result.addAll({
          'testId': id,
          'attempted': 1,
          'measured': ok ? 1 : 0,
          'timedOut': timeout ? 1 : 0,
          'failed': ok || timeout ? 0 : 1,
          'selectionChanged': false,
        });
        op['result'] = result;
        if (!ok) throw const AgentFailure(502, 'core_refused');
      }
      op['changed'] = result.remove('changed') ?? false;
      op['status'] = 'succeeded';
      op['result'] = result;
    } catch (e) {
      final failure = e is AgentFailure
          ? e
          : const AgentFailure(500, 'internal');
      op['status'] = failure == stale
          ? 'superseded'
          : (e is TimeoutException || failure == unavailable)
          ? 'indeterminate'
          : 'failed';
      op['problem'] = failure.problem;
    } finally {
      op.remove('interaction');
      op['finishedAt'] = utcNow();
      _busy = false;
      _log(
        '${action}_${op['status']}',
        v,
        warning: op['status'] != 'succeeded',
      );
    }
  }

  Json _doctor(AgentView v, Json body) {
    final state = v.state;
    Json check(String name) {
      final String status = switch (name) {
        'runtime' => switch (state['phase']) {
          'Off' || 'Active' => 'pass',
          'Failed' => 'fail',
          _ => 'unknown',
        },
        'profile' =>
          v.engines[state['desiredEngine']]?['usable'] == true
              ? 'pass'
              : 'fail',
        'counters' when v.traffic?['quality'] == 'fresh' => 'pass',
        _ => 'unknown',
      };
      return {
        'name': name,
        'status': status,
        'code': status == 'unknown' ? 'not_observed' : '${name}_$status',
        'next': status == 'pass' ? null : 'check_app',
      };
    }

    return {
      'checks': [for (final name in body['checks']) check(name)],
      'generation': state['generation'],
      'checkedAt': utcNow(),
      'reachability': 'unknown',
    };
  }
}
