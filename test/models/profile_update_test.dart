import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/views/profiles/subscription_facts.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/app_paths.dart';
import '../helpers/scratch_temp.dart';

const _primary = 'https://old.example.com/sub/abc?x=1';
const _moved = 'https://new.example.com/sub/abc?x=1';

/// A subscription body that carries one node, so the refresh path's non-empty
/// check accepts it. The host tag keeps each answer distinguishable.
String _nodeBody(String host) =>
    'proxies:\n  - name: n\n    type: ss\n    server: 1.1.1.1\n    port: 443 # $host';

Response<Uint8List> _answer(
  String host, {
  Map<String, String> headers = const {},
}) => Response(
  requestOptions: RequestOptions(path: host),
  statusCode: 200,
  data: Uint8List.fromList(utf8.encode(_nodeBody(host))),
  headers: Headers.fromMap({
    for (final MapEntry(:key, :value) in headers.entries) key: [value],
  }),
);

DioException _status(String url, int status) => DioException.badResponse(
  statusCode: status,
  requestOptions: RequestOptions(path: url),
  response: Response(
    requestOptions: RequestOptions(path: url),
    statusCode: status,
  ),
);

/// Answers each URL from [byUrl], recording the order and timeouts asked.
class _Fetcher {
  _Fetcher(this.byUrl);

  final Map<String, Object> byUrl;
  final calls = <(String, Duration)>[];
  final sentHeaders = <Map<String, String>>[];

  Future<Response<Uint8List>> call(
    String url, {
    Duration timeout = downloadTimeoutDuration,
    Map<String, String> headers = const {},
  }) async {
    // Only the engine fetch carries no user-agent; the xray probe does, and it
    // is not what these tests count.
    if (!headers.containsKey('User-Agent')) {
      calls.add((url, timeout));
      sentHeaders.add(headers);
    }
    return switch (byUrl[url]) {
      final Response<Uint8List> answer => answer,
      final Exception error => throw error,
      _ => throw StateError('unexpected $url'),
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = scratchTempDir('profile_update_test');
    await useAppPaths(tempDir);
  });

  tearDownAll(() => trashDir(tempDir));

  Profile profile({String hosts = 'new.example.com'}) => Profile.normal(
    label: 'p',
    url: _primary,
  ).copyWith(providerHeaders: {'flclashx-newdomain': hosts});

  Future<String> valid(String path, String key) async => '';

  Future<String> saved(Profile profile) async =>
      (await profile.file).readAsString();

  test('an import selection survives profile persistence', () {
    final profile = Profile.normal(
      url: _primary,
    ).copyWith(importedServiceGroups: ['Video']);
    expect(
      Profile.fromJson({
        ...profile.toJson(),
        'overrides': <String, Object?>{},
      }).importedServiceGroups,
      ['Video'],
    );
  });

  test(
    'an Xray-only subscription imports for Simple without claiming Network',
    () async {
      const body =
          '{"outbounds":[{"tag":"Node","protocol":"vless",'
          '"settings":{"vnext":[{"address":"node.example","port":443,'
          '"users":[{"id":"00000000-0000-4000-8000-000000000001"}]}]}}]}';
      final answer = Response<Uint8List>(
        requestOptions: RequestOptions(path: _primary),
        statusCode: 200,
        data: Uint8List.fromList(utf8.encode(body)),
      );
      final fetch = _Fetcher({_primary: answer});
      final imported = await profile()
          .copyWith(label: '')
          .update(
            validate: (path, key) async => 'not a Mihomo config',
            fetch: fetch.call,
          );
      expect(imported.subscriptionVariants, isNotEmpty);
      expect(await saved(imported), body);
      expect(mihomoHealth(await saved(imported)).usable, isFalse);
      expect(xrayHealth(await imported.readXrayFormat()).usable, isTrue);
    },
  );

  test('an Xray-only refresh keeps the last usable Network document', () async {
    const xray =
        '{"outbounds":[{"tag":"Node","protocol":"vless",'
        '"settings":{"vnext":[{"address":"node.example","port":443,'
        '"users":[{"id":"00000000-0000-4000-8000-000000000001"}]}]}}]}';
    const yaml =
        'proxies:\n  - name: Node\n    type: ss\n'
        '    server: node.example\n    port: 443\n    cipher: aes-128-gcm\n'
        '    password: synthetic\nrules:\n  - MATCH,Node\n';
    final firstAnswer = Response<Uint8List>(
      requestOptions: RequestOptions(path: _primary),
      statusCode: 200,
      data: Uint8List.fromList(utf8.encode(yaml)),
    );
    final first = await profile().update(
      validate: valid,
      fetch: _Fetcher({_primary: firstAnswer}).call,
    );
    final before = await saved(first);
    final response = Response<Uint8List>(
      requestOptions: RequestOptions(path: _primary),
      statusCode: 200,
      data: Uint8List.fromList(utf8.encode(xray)),
    );
    final next = await first.update(
      validate: valid,
      fetch: _Fetcher({_primary: response}).call,
    );
    expect(await saved(next), before);
    expect(xrayHealth(await next.readXrayFormat()).usable, isTrue);
  });

  test('a fetched expiry survives save and is shown as a date', () async {
    final expiry = DateTime.now().add(const Duration(days: 30));
    final seconds = expiry.millisecondsSinceEpoch ~/ 1000;
    final fetch = _Fetcher({
      _primary: _answer(
        'old',
        headers: {
          'subscription-userinfo':
              'upload=1; download=2; total=100; expire=$seconds',
        },
      ),
    });

    final updated = await profile().update(validate: valid, fetch: fetch.call);
    final restored = Profile.fromJson(
      jsonDecode(jsonEncode(updated.toJson())) as Map<String, dynamic>,
    );
    final facts = SubscriptionFacts.of(restored);

    expect(updated.subscriptionInfo?.expire, seconds);
    expect(restored.subscriptionInfo?.expire, seconds);
    expect(facts.mark, '✅');
    expect(facts.expiry, isNot('—'));
  });

  test(
    'an unchanged refresh updates newly supplied expiry and the card',
    () async {
      final first = await profile().update(
        validate: valid,
        fetch: _Fetcher({_primary: _answer('unchanged')}).call,
      );
      expect(SubscriptionFacts.of(first).mark, '⏳');

      final seconds =
          DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch ~/
          1000;
      final refreshed = await first.update(
        validate: valid,
        fetch: _Fetcher({
          _primary: _answer(
            'unchanged',
            headers: {
              'subscription-userinfo':
                  'upload=1; download=2; total=100; expire=$seconds',
            },
          ),
        }).call,
      );
      final restored = Profile.fromJson(
        jsonDecode(jsonEncode(refreshed.toJson())) as Map<String, dynamic>,
      );
      expect(restored.subscriptionInfo?.expire, seconds);
      expect(SubscriptionFacts.of(restored).mark, '✅');
      expect(SubscriptionFacts.of(restored).expiry, isNot('—'));
    },
  );

  test('a working host is the only one asked', () async {
    final fetch = _Fetcher({_primary: _answer('old')});

    final updated = await profile().update(validate: valid, fetch: fetch.call);

    expect(fetch.calls, [(_primary, downloadTimeoutDuration)]);
    expect(updated.url, _primary);
    expect(await saved(updated), _nodeBody('old'));
  });

  test(
    'a new profile is named by profile-title before the file name',
    () async {
      final fetch = _Fetcher({
        _primary: _answer(
          'old',
          headers: {
            'profile-title': 'base64:${base64.encode(utf8.encode('Мой VPN'))}',
            'content-disposition': 'attachment; filename="sub.yaml"',
          },
        ),
      });

      final named = await profile().update(validate: valid, fetch: fetch.call);
      expect(named.label, 'p');

      final fresh = await profile()
          .copyWith(label: '')
          .update(validate: valid, fetch: fetch.call);
      expect(fresh.label, 'Мой VPN');
    },
  );

  test('a raw GitHub URL never exposes its host as a subscription label', () {
    final unnamed = Profile.normal(
      url: 'https://raw.githubusercontent.com/example/repo/main/sub.yaml',
    );
    expect(unnamed.defaultLabel, isNot('raw.githubusercontent.com'));
  });

  test(
    'body #profile-title names a raw subscription without a response header',
    () async {
      final fetch = _Fetcher({
        _primary: Response<Uint8List>(
          requestOptions: RequestOptions(path: _primary),
          statusCode: 200,
          data: Uint8List.fromList(
            utf8.encode('#profile-title: Example Nodes\n${_nodeBody('old')}'),
          ),
        ),
      });
      final named = await profile()
          .copyWith(label: '')
          .update(validate: valid, fetch: fetch.call);
      expect(named.label, 'Example Nodes');
    },
  );

  test('an outage is served by the fallback and the link stays', () async {
    final fetch = _Fetcher({
      _primary: _status(_primary, 503),
      _moved: _answer('new'),
    });

    final updated = await profile().update(validate: valid, fetch: fetch.call);

    expect(fetch.calls, [
      (_primary, downloadTimeoutDuration),
      (_moved, fallbackTimeoutDuration),
    ]);
    expect(updated.url, _primary);
    expect(await saved(updated), _nodeBody('new'));
  });

  test(
    'a gone host moves the profile onto the fallback that answered',
    () async {
      final fetch = _Fetcher({
        _primary: _status(_primary, 404),
        'https://dead.example.com/sub/abc?x=1': _status('dead', 404),
        _moved: _answer(
          'new',
          headers: {'flclashx-newdomain': 'old.example.com'},
        ),
      });

      final updated = await profile(
        hosts: 'dead.example.com, new.example.com',
      ).update(validate: valid, fetch: fetch.call);

      expect(updated.url, _moved);
      expect(updated.providerHeaders, {
        'flclashx-newdomain': 'old.example.com',
      });
      expect(await saved(updated), _nodeBody('new'));
    },
  );

  test('a host serving something else counts as gone', () async {
    final fetch = _Fetcher({
      _primary: _answer('parked'),
      _moved: _answer('new'),
    });
    Future<String> validate(String path, String key) async =>
        (await File(path).readAsString()).contains('parked') ? 'invalid' : '';

    final updated = await profile().update(
      validate: validate,
      fetch: fetch.call,
    );

    expect(updated.url, _moved);
    expect(await saved(updated), _nodeBody('new'));
  });

  test('a download no longer current stops short of the file', () async {
    final fetch = _Fetcher({_primary: _answer('old'), _moved: _answer('new')});
    final before = profile();
    await (await before.file).writeAsString('proxies: [] # kept');

    await expectLater(
      before.update(validate: valid, fetch: fetch.call, isCurrent: () => false),
      throwsA(isA<ProfileUpdateSupersededException>()),
    );

    expect(fetch.calls, hasLength(1));
    expect(await saved(before), 'proxies: [] # kept');
    final file = await before.file;
    final siblings = await file.parent
        .list()
        .where((entity) => entity.path.startsWith(file.path))
        .toList();
    expect(siblings.map((entity) => entity.path), [file.path]);
  });

  test('the first error is reported when no fallback answers either', () async {
    final fetch = _Fetcher({
      _primary: _status(_primary, 503),
      _moved: _status(_moved, 404),
    });

    await expectLater(
      profile().update(validate: valid, fetch: fetch.call),
      throwsA(
        isA<DioException>().having(
          (e) => e.response?.statusCode,
          'status',
          503,
        ),
      ),
    );
    expect(fetch.calls, hasLength(2));
  });

  test('without fallback hosts the error passes straight through', () async {
    final fetch = _Fetcher({_primary: _status(_primary, 404)});

    await expectLater(
      profile(hosts: '').update(validate: valid, fetch: fetch.call),
      throwsA(isA<DioException>()),
    );
    expect(fetch.calls, hasLength(1));
  });

  test('the panel sets the auto-update interval in hours', () async {
    final fetch = _Fetcher({
      _primary: _answer('old', headers: {'profile-update-interval': '6'}),
    });

    final updated = await profile().update(validate: valid, fetch: fetch.call);

    expect(updated.autoUpdateDuration, const Duration(hours: 6));
  });

  test('without the interval header the profile keeps its own', () async {
    final fetch = _Fetcher({_primary: _answer('old')});
    final before = profile().copyWith(
      autoUpdateDuration: const Duration(minutes: 90),
    );

    final updated = await before.update(validate: valid, fetch: fetch.call);

    expect(updated.autoUpdateDuration, const Duration(minutes: 90));
  });

  group('device headers', () {
    const device = {'x-hwid': 'ABCDEF0123456789', 'x-device-os': 'macOS'};
    Future<Map<String, String>> identity() async => device;

    test('go with the first request and with each fallback', () async {
      final fetch = _Fetcher({
        _primary: _status(_primary, 503),
        _moved: _answer('new'),
      });

      await profile().update(
        validate: valid,
        fetch: fetch.call,
        deviceHeaders: identity,
      );

      // The first request carries the device id; when the panel refuses it the
      // link is asked once more without it, and each fallback goes with the id.
      expect(fetch.sentHeaders, [device, {}, device]);
    });

    test('stay home when the profile has them off', () async {
      final fetch = _Fetcher({_primary: _answer('old')});
      var asked = false;

      await profile()
          .copyWith(sendDeviceHeaders: false)
          .update(
            validate: valid,
            fetch: fetch.call,
            deviceHeaders: () async {
              asked = true;
              return device;
            },
          );

      expect(fetch.sentHeaders, [isEmpty]);
      expect(asked, isFalse);
    });
  });
}
