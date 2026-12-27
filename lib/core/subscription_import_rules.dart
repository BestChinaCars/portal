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

/// Service-specific Mihomo rules are opt-in at import; the panel's original
/// document, groups, providers and default route remain unchanged on disk.
/// Only optional named-group rules are omitted from the applied copy.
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
