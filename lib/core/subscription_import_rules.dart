import 'package:yaml/yaml.dart';

import 'subscription_availability.dart' show parseShareLinks;
import 'subscription_formats.dart'
    show SubscriptionFormat, detectFormat, isClientConfig;

/// A generated Mihomo document for the same Xray links is not an independent
/// Network subscription. Compare its default route and every endpoint before
/// assigning the Network slot; panel-provided Mihomo documents stay distinct.
bool isPlainXrayLinkList(String networkBody, String? simpleBody) {
  if (simpleBody == null ||
      detectFormat(simpleBody) != SubscriptionFormat.xray ||
      isClientConfig(simpleBody)) {
    return false;
  }
  try {
    final document = loadYaml(networkBody);
    if (document is! Map ||
        document.keys.toSet().difference({
          'proxies',
          'proxy-groups',
          'rules',
        }).isNotEmpty) {
      return false;
    }
    final proxies = document['proxies'];
    final groups = document['proxy-groups'];
    final rules = document['rules'];
    if (proxies is! List ||
        proxies.isEmpty ||
        groups is! List ||
        groups.length != 1 ||
        groups.single is! Map ||
        rules is! List ||
        rules.length != 1) {
      return false;
    }
    final group = groups.single as Map;
    if (group['type'] != 'select' ||
        group['name'] is! String ||
        rules.single != 'MATCH,${group['name']}' ||
        group['proxies'] is! List ||
        (group['proxies'] as List).join('\u0000') !=
            proxies
                .map((node) => node is Map ? node['name'] : null)
                .join('\u0000')) {
      return false;
    }
    final links = parseShareLinks(simpleBody);
    if (links.length != proxies.length) return false;
    String endpoint(Map node) => '${node['server']}:${node['port']}';
    final fromLinks = [for (final node in links) endpoint(node)]..sort();
    final fromNetwork = [
      for (final node in proxies)
        if (node is Map) endpoint(node),
    ]..sort();
    return fromNetwork.length == proxies.length &&
        fromLinks.join('\u0000') == fromNetwork.join('\u0000');
  } catch (_) {
    return false;
  }
}

/// A link list has nodes but no routing policy. Give its Mihomo conversion
/// one explicit default group/rule; never use this for a panel-owned YAML or
/// Xray client document (those policies belong to the subscription).
Map<String, dynamic> shareLinksMihomoDocument(
  List<Map<String, dynamic>> proxies,
) {
  final names = [for (final node in proxies) '${node['name'] ?? ''}'];
  var group = 'PORTAL';
  var suffix = 2;
  while (names.contains(group)) {
    group = 'PORTAL $suffix';
    suffix++;
  }
  return {
    'proxies': proxies,
    'proxy-groups': [
      {'name': group, 'type': 'select', 'proxies': names},
    ],
    'rules': ['MATCH,$group'],
  };
}

/// Legacy service-specific Mihomo selections remain readable on existing
/// profiles. New imports leave this unset and keep every panel rule by default.
/// Only optional named-group rules are omitted from a legacy applied copy.
List<String> subscriptionServiceGroups(Map<String, dynamic> document) {
  final groups = document['proxy-groups'];
  final rules = document['rules'];
  if (groups is! List || rules is! List) return const [];
  final targets = <String>{};
  final defaults = <String>{};
  for (final rule in rules) {
    if (rule is! String) continue;
    final parts = rule.split(',');
    if (parts.length < 2) continue;
    final target = parts[0] == 'MATCH' || parts[0] == 'FINAL'
        ? parts[1].trim()
        : parts.length >= 3
        ? parts[2].trim()
        : '';
    if (parts[0] == 'MATCH' || parts[0] == 'FINAL') {
      defaults.add(target);
    } else {
      targets.add(target);
    }
  }
  return [
    for (final group in groups)
      if (group is Map &&
          group['name'] is String &&
          targets.contains(group['name']) &&
          !defaults.contains(group['name']))
        group['name'] as String,
  ];
}

/// Removes only rules targeting declined service groups from a runtime copy.
/// Does not rewrite the provider's source, Xray reserve policy, or any fallback.
Map<String, dynamic> applyImportedServiceGroups(
  Map<String, dynamic> document,
  Set<String> selected,
) {
  final optional = subscriptionServiceGroups(document).toSet();
  if (optional.isEmpty || selected.containsAll(optional)) return document;
  final rules = document['rules'];
  if (rules is! List) return document;
  return {
    ...document,
    'rules': [
      for (final rule in rules)
        if (rule is! String ||
            !optional.contains(_ruleTarget(rule)) ||
            selected.contains(_ruleTarget(rule)))
          rule,
    ],
  };
}

String _ruleTarget(String rule) {
  final parts = rule.split(',');
  if (parts.length < 3) return '';
  return parts[2].trim();
}
