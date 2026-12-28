import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/core/desktop/xray_child.dart';
import 'package:fl_clash/core/portal_document.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/core/xray_measure.dart';
import 'package:fl_clash/core/xray_subscription.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixture = File('test/fixtures/xray_happ.json').readAsStringSync();
  final server = parseXraySubscription(fixture).single;

  test(
    'selected Happ fallback document keeps the panel routing and observer when AUTO is off',
    () {
      final child =
          jsonDecode(portalChildDocument([server], selected: server.name))
              as Map<String, dynamic>;

      expect(child['routing'], server.config['routing']);
      expect(child['outbounds'], server.config['outbounds']);
      expect(child['burstObservatory'], server.config['burstObservatory']);
    },
  );

  test('Happ reserve measurement asks the panel fallback tier members', () {
    final measured = measureConfig([server]);
    final outbounds = (jsonDecode(measured.config)['outbounds'] as List)
        .cast<Map>();

    expect(measured.entries, [
      (name: server.name, tag: 'node-0-0'),
      (name: server.name, tag: 'node-0-1'),
    ]);
    expect(outbounds.take(2).map((outbound) => outbound['tag']), [
      'node-0-0',
      'node-0-1',
    ]);
    expect(outbounds.take(2).map((outbound) => outbound['protocol']), [
      'vless',
      'vless',
    ]);
  });

  test('ordinary panel JSON keeps direct, block, proxy and DNS policy', () {
    final proxy = {
      ...(server.config['outbounds'] as List).first as Map,
      'mux': {'enabled': true, 'concurrency': 4},
    };
    final panel = {
      'remarks': 'Estonia',
      'inbounds': server.config['inbounds'],
      'dns': {
        'hosts': {'resolver.example': '192.0.2.1'},
        'servers': ['https://resolver.example/dns-query'],
      },
      'outbounds': [
        {'tag': 'direct', 'protocol': 'freedom'},
        proxy,
        {'tag': 'block', 'protocol': 'blackhole'},
      ],
      'routing': {
        'domainStrategy': 'IPIfNonMatch',
        'domainMatcher': 'mph',
        'rules': [
          {
            'domain': ['full:claude.ai', 'domain:anthropic.com'],
            'outboundTag': 'proxy',
          },
          {
            'domain': ['geosite:category-ru', 'domain:vk.com'],
            'outboundTag': 'direct',
          },
          {
            'domain': ['full:ads.example'],
            'outboundTag': 'block',
          },
          {'network': 'tcp,udp', 'outboundTag': 'proxy'},
        ],
      },
    };
    final servers = parseXraySubscription(jsonEncode([server.config, panel]));
    for (final algorithm in PingAlgorithm.values) {
      final child = portalRestartChildDocument(
        servers,
        selected: 'Estonia',
        probeUrl: 'https://probe.example',
        pingAlgorithm: algorithm,
        probeInterval: const Duration(minutes: 5),
      );
      expect(jsonDecode(child), panel);
    }
  });

  test('implicit first proxy carries split routes, not an implicit DIRECT', () {
    final proxy = (server.config['outbounds'] as List).first;
    final direct = {'tag': 'direct', 'protocol': 'freedom'};
    final rules = [
      {
        'domain': ['domain:ru'],
        'outboundTag': 'direct',
      },
    ];
    Map build(List outbounds, [List? defaults]) {
      final servers = parseXraySubscription(
        jsonEncode({
          'outbounds': outbounds,
          'routing': {
            'rules': [...rules, ...?defaults],
          },
        }),
      );
      return jsonDecode(portalChildDocument(servers, selected: 'stale')) as Map;
    }

    expect(build([proxy, direct])['routing']['rules'], rules);
    for (final config in [
      build([direct, proxy]),
      build(
        [proxy, direct],
        [
          {'network': 'tcp,udp', 'outboundTag': 'direct'},
          {'network': 'tcp,udp', 'outboundTag': 'proxy'},
        ],
      ),
      build(
        [proxy, direct],
        [
          {'network': 'tcp,udp', 'balancerTag': 'missing'},
        ],
      ),
      build([
        {'protocol': 'dns'},
        {'protocol': 'loopback'},
        proxy,
      ]),
    ]) {
      expect(
        config['routing']['rules'].single['outboundTag'],
        portalSelectedTag,
      );
      expect((config['outbounds'] as List).first['protocol'], 'vless');
    }
  });

  test('a single-member default balancer needs no fallback to own routing', () {
    final config =
        jsonDecode(jsonEncode(server.config)) as Map<String, dynamic>;
    final routing = config['routing'] as Map;
    (routing['balancers'] as List).first.remove('fallbackTag');
    final plain = XrayServerConfig(
      name: server.name,
      config: config,
      protocol: server.protocol,
    );
    expect(xrayHasPanelFallback(config), isFalse);
    expect(xrayPanelReserveBalancerTag(config), isNull);

    final child =
        jsonDecode(
              portalChildDocument(
                [plain],
                selected: plain.name,
                probeInterval: const Duration(seconds: 600),
              ),
            )
            as Map;
    expect(child, config);
    expect(measureConfig([plain]).entries.length, 1);
  });

  test('a default route scoped to the replaced user inlet stays effective', () {
    final proxy = (server.config['outbounds'] as List).first;
    final config = {
      'inbounds': server.config['inbounds'],
      'outbounds': [
        {'tag': 'direct', 'protocol': 'freedom'},
        proxy,
      ],
      'routing': {
        'rules': [
          {
            'inboundTag': ['socks-in'],
            'network': 'tcp,udp',
            'outboundTag': 'proxy',
          },
        ],
      },
    };
    final servers = parseXraySubscription(jsonEncode(config));
    expect(jsonDecode(portalChildDocument(servers, selected: 'proxy')), config);
  });

  test(
    'split networks, array syntax and full port ranges cover both transports',
    () {
      for (final defaults in [
        [
          {
            'network': ['udp', 'tcp'],
            'outboundTag': 'proxy',
          },
        ],
        [
          {'port': '1-65535', 'outboundTag': 'proxy'},
        ],
        [
          {'network': 'tcp', 'outboundTag': 'proxy'},
          {'network': 'udp', 'outboundTag': 'proxy'},
        ],
      ]) {
        final panel = {
          'outbounds': [
            {'protocol': 'freedom', 'tag': 'direct'},
            server.config['outbounds'].first,
          ],
          'routing': {'rules': defaults},
        };
        final servers = parseXraySubscription(jsonEncode(panel));
        expect(
          jsonDecode(portalChildDocument(servers, selected: 'proxy')),
          panel,
        );
      }
    },
  );

  test('helper aliases never become an implicit proxy or selected node', () {
    final servers = parseXraySubscription(
      jsonEncode({
        'outbounds': [
          {'protocol': 'direct', 'tag': 'bypass'},
          {'protocol': 'block', 'tag': 'discard'},
          server.config['outbounds'].first,
        ],
        'routing': {'domainStrategy': 'AsIs'},
      }),
    );
    expect(xrayHealth(jsonEncode(servers.single.config)).usable, isTrue);
    expect(
      (jsonDecode(measureConfig(servers).config)['outbounds'] as List)
          .first['protocol'],
      'vless',
    );
    expect(servers.single.name, 'proxy');
    final child = jsonDecode(portalChildDocument(servers, selected: 'proxy'));
    expect(child['routing']['rules'].single['outboundTag'], portalSelectedTag);
    expect(child['outbounds'].first['protocol'], 'vless');
  });

  test('desktop replaces listeners but keeps routing, policy and sniffing', () {
    final config = jsonDecode(fixture) as Map<String, dynamic>;
    final inlet = config['inbounds'].first as Map;
    inlet['sniffing'] = {
      'enabled': true,
      'routeOnly': false,
      'destOverride': ['tls', 'http'],
      'domainsExcluded': ['full:private.example'],
    };
    config['inbounds'].insert(0, {
      'tag': 'dns-in',
      'protocol': 'dokodemo-door',
      'sniffing': {'enabled': false},
    });
    config['routing']['rules'].insert(0, {
      'inboundTag': ['socks-in'],
      'domain': ['domain:ru'],
      'outboundTag': 'direct',
    });
    config['policy'] = {
      'system': {'statsOutboundUplink': false, 'custom': 1},
      'levels': {
        '1': {'connIdle': 30},
      },
    };
    config['dns'] = {
      'servers': ['https://resolver.example/dns-query'],
    };
    final child = DesktopXrayChild.withSocksInbound(
      jsonEncode(config),
      1234,
      5678,
    )!;
    final socks = (child['inbounds'] as List).single as Map;
    expect(socks['protocol'], 'socks');
    expect(socks['listen'], '127.0.0.1');
    expect(socks['port'], 1234);
    expect(socks['sniffing'], inlet['sniffing']);
    expect(child['dns'], config['dns']);
    final rules = (child['routing'] as Map)['rules'] as List;
    expect(rules.first['inboundTag'], [socks['tag']]);
    expect(rules.sublist(1), server.config['routing']['rules']);
    final policy = child['policy'] as Map;
    expect(policy['levels'], config['policy']['levels']);
    expect(policy['system']['custom'], 1);
    expect(policy['system']['statsOutboundUplink'], isTrue);
  });

  test(
    'missing sniffing gets safe domain routing without changing dial IP',
    () {
      final child = DesktopXrayChild.withSocksInbound(fixture, 1234, 5678)!;
      expect((child['inbounds'] as List).single['sniffing'], {
        'enabled': true,
        'destOverride': ['http', 'tls', 'quic'],
        'routeOnly': true,
      });
    },
  );

  test('Android adapter does not force public DNS or a DIRECT exception', () {
    final source = File(
      'android/app/src/main/kotlin/com/follow/clashx/plugins/XrayPlugin.kt',
    ).readAsStringSync();
    expect(source.contains('FALLBACK_DNS_1'), isFalse);
    expect(source.contains('prepareObservatory(root)'), isFalse);
  });

  final privateFixture = Platform.environment['PORTAL_PRIVATE_XRAY_FIXTURE'];
  test(
    'all private Happ documents keep their own fallback and native clock',
    () {
      final servers = parseXraySubscription(
        File(privateFixture!).readAsStringSync(),
      );
      expect(servers.length, 26);
      for (final item in servers) {
        expect(xrayHasPanelFallback(item.config), isTrue);
        expect(xrayPanelReserveBalancerTag(item.config), 'tier2');
        final child = jsonDecode(
          portalChildDocument(
            servers,
            selected: item.name,
            pingAlgorithm: PingAlgorithm.beautiful,
            probeInterval: const Duration(seconds: 600),
          ),
        );
        expect(child, item.config);
        expect(child['burstObservatory']['pingConfig']['interval'], '20s');
      }
      expect(measureConfig(servers).entries.length, 52);
    },
    skip: privateFixture == null,
  );
}
