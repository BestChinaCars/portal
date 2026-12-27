import 'package:fl_clash/core/subscription_import_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = <String, dynamic>{
    'proxies': [
      {'name': 'Node', 'type': 'vless'},
    ],
    'proxy-groups': [
      {
        'name': 'Main',
        'type': 'select',
        'proxies': ['Node'],
      },
      {
        'name': 'Video',
        'type': 'select',
        'proxies': ['Main'],
      },
      {
        'name': 'Banking',
        'type': 'select',
        'proxies': ['DIRECT', 'Main'],
      },
    ],
    'rules': [
      'DOMAIN-SUFFIX,video.example,Video',
      'DOMAIN,bank.example,Banking,no-resolve',
      'MATCH,Main',
    ],
  };

  test('lists optional service rules but never the default route', () {
    expect(subscriptionServiceGroups(source), ['Video', 'Banking']);
  });

  test('converted link nodes get a usable Network default route', () {
    final result = shareLinksMihomoDocument([
      {'name': 'Node', 'type': 'vless', 'server': 'node.example', 'port': 443},
    ]);
    expect(result['proxy-groups'], [
      {
        'name': 'PORTAL',
        'type': 'select',
        'proxies': ['Node'],
      },
    ]);
    expect(result['rules'], ['MATCH,PORTAL']);
  });

  test('a generated link-list body is not an independent Network format', () {
    const yaml = '''proxies:
  - name: Node
    type: vless
    server: node.example
    port: 443
proxy-groups:
  - name: PORTAL
    type: select
    proxies: [Node]
rules:
  - MATCH,PORTAL
''';
    const links =
        'vless://00000000-0000-4000-8000-000000000001@node.example:443#Node';
    expect(isPlainXrayLinkList(yaml, links), isTrue);
    expect(
      isPlainXrayLinkList(
        yaml,
        links.replaceAll('node.example', 'other.example'),
      ),
      isFalse,
    );
    expect(isPlainXrayLinkList(yaml, null), isFalse);
    expect(isPlainXrayLinkList('$yaml\nport: 1', links), isFalse);
  });

  test('chosen rules apply without modifying the source or proxy groups', () {
    final applied = applyImportedServiceGroups(source, {'Video'});
    expect(applied['rules'], [
      'DOMAIN-SUFFIX,video.example,Video',
      'MATCH,Main',
    ]);
    expect(applied['proxy-groups'], same(source['proxy-groups']));
    expect(source['rules'], hasLength(3));
  });
}
