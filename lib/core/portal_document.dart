/// Simple runs the selected panel policy intact. Only node-only subscriptions
/// and documents without a usable default proxy need an app-owned selector.
/// Notification measurements use a separate catalog, never injected into the
/// active panel configuration.
library;

import 'dart:convert';

import 'xray_subscription.dart';
import 'xray_ping.dart';
import '../enum/enum.dart';

/// The tag prefix every node's outbound carries. The observatory selects by it.
const portalNodeTagPrefix = 'node:';

/// The outbound the selected node's traffic goes to before the core starts.
const portalSelectedTag = 'portal-selected';

/// The document for [servers] with [selected] as the node the tunnel uses.
///
/// Panel routing, DNS, transports and observatories belong to this server.
/// [probeInterval] and [probeUrl] apply only to app-generated documents.
String portalChildDocument(
  List<XrayServerConfig> servers, {
  required String selected,

  /// How often the core re-times every node. Null means no schedule at all: the document then
  /// carries no observatory, because a placeholder period would be a schedule nobody asked for.
  Duration? probeInterval,
  String probeUrl = 'https://www.gstatic.com/generate_204',
  PingAlgorithm pingAlgorithm = PingAlgorithm.native,
}) {
  final chosen = xrayServerFor(servers, selected);
  if (chosen != null && xrayHasPanelRoute(chosen.config)) {
    return const JsonEncoder.withIndent(' ').convert(chosen.config);
  }
  if (pingAlgorithm == PingAlgorithm.native || probeInterval == null) {
    return _nativePortalChildDocument(
      servers,
      selected: selected,
      probeInterval: probeInterval,
      probeUrl: probeUrl,
    );
  }
  final outbounds = <Map<String, Object?>>[];
  final names = <String, int>{};
  for (final server in servers) {
    names.update(server.name, (n) => n + 1, ifAbsent: () => 1);
  }
  for (final server in servers) {
    if (names[server.name] != 1) continue;
    final balancer = xrayBalancerTag(server.config);
    final node = _nodeOutbound(server.config);
    final members = balancer != null
        ? balancerMembers(server.config, balancer)
        : [?node];
    for (var i = 0; i < members.length; i++) {
      final tag =
          '$portalNodeTagPrefix${server.name}${balancer != null ? '#$i' : ''}';
      // HTTPing uses the real outbound, including its transport and mux.
      outbounds.add({...members[i], 'tag': tag});
    }
    if (server.name == selected && node != null) {
      outbounds.add({...node, 'tag': portalSelectedTag});
    }
  }
  final document = _selectedDocument(outbounds);
  document['burstObservatory'] = {
    'subjectSelector': [portalNodeTagPrefix],
    'pingConfig': {
      'destination': xrayPingUrl(pingAlgorithm, probeUrl, outbounds),
      'interval': '${probeInterval.inSeconds}s',
      'timeout': '5s',
      'sampling': 1,
      'httpMethod': 'HEAD',
    },
  };
  return const JsonEncoder.withIndent(' ').convert(document);
}

Map<String, Object?> _selectedDocument(List<Map<String, Object?>> outbounds) {
  if (outbounds.isNotEmpty &&
      !outbounds.any((item) => item['tag'] == portalSelectedTag)) {
    outbounds.add({...outbounds.first, 'tag': portalSelectedTag});
  }
  outbounds.add({'tag': 'portal-direct', 'protocol': 'freedom'});
  outbounds.add({'tag': 'portal-blocked', 'protocol': 'blackhole'});
  return {
    'log': {'loglevel': 'warning'},
    'outbounds': outbounds,
    'routing': {
      'domainStrategy': 'AsIs',
      'rules': [
        {
          'type': 'field',
          'network': 'tcp,udp',
          'outboundTag': portalSelectedTag,
        },
      ],
    },
  };
}

/// The restart path requires the current probe URL explicitly. Keeping it required prevents
/// a node switch from silently reverting the balancer observatory to the default endpoint.
String portalRestartChildDocument(
  List<XrayServerConfig> servers, {
  required String selected,
  required String probeUrl,
  PingAlgorithm pingAlgorithm = PingAlgorithm.native,
  Duration? probeInterval,
}) => portalChildDocument(
  servers,
  selected: selected,
  probeUrl: probeUrl,
  pingAlgorithm: pingAlgorithm,
  probeInterval: probeInterval,
);

/// The name [tag] belongs to in a document built by [portalChildDocument], or null.
///
/// The order of the tag indexes is the order of the subscription, so the list the app keeps and
/// the list the core runs name the same nodes — this is the one place that mapping is written.
String? portalNameForTag(List<XrayServerConfig> servers, String tag) {
  final name = portalNameOfTag(tag);
  if (name == null) return null;
  // Checked against the list rather than trusted: a tag from a document built on an older
  // subscription must not put its figure on a row of the newer one.
  // The visible delay map is keyed by name; attributing either of two equal names would
  // put one node's RTT on both rows. Wait for an identity-aware row model instead.
  return servers.where((server) => server.name == name).length == 1
      ? name
      : null;
}

/// The name a tag carries, with no list to check it against.
String? portalNameOfTag(String tag) {
  if (!tag.startsWith(portalNodeTagPrefix)) return null;
  var name = tag.substring(portalNodeTagPrefix.length);
  final repeat = name.lastIndexOf('#');
  if (repeat > 0) {
    final suffix = name.substring(repeat + 1);
    if (int.tryParse(suffix) != null) name = name.substring(0, repeat);
  }
  return name.isEmpty ? null : name;
}

/// The tag of the first node called [name] in a document built by [portalChildDocument].
String? portalTagOf(List<XrayServerConfig> servers, String name) {
  for (final server in servers) {
    if (server.name == name) return '$portalNodeTagPrefix$name';
  }
  return null;
}

/// The node outbound of one server's document, without the tag it was given there.
Map<String, Object?>? _nodeOutbound(Object? config) {
  Object? document = config;
  if (config is String) {
    try {
      document = jsonDecode(config);
    } catch (_) {
      return null;
    }
  }
  if (document is! Map) return null;
  final outbounds = document['outbounds'];
  if (outbounds is! List) return null;
  for (final item in outbounds) {
    if (item is! Map || !xrayProxyOutbound(item)) continue;
    return Map<String, Object?>.from(item);
  }
  return null;
}

String _nativePortalChildDocument(
  List<XrayServerConfig> servers, {
  required String selected,

  /// How often the core re-times every node. Null means no schedule at all: the document then
  /// carries no observatory, because a placeholder period would be a schedule nobody asked for.
  Duration? probeInterval,
  String probeUrl = 'https://www.gstatic.com/generate_204',
}) {
  final outbounds = <Map<String, Object?>>[];
  final seen = <String, int>{};
  for (var index = 0; index < servers.length; index++) {
    final server = servers[index];
    final node = _nodeOutbound(server.config);
    if (node == null) continue;
    // The tag carries the name, not the position. Two lists of the same subscription can
    // differ in order — one has the auto-select group, the other does not — and a tag that
    // means "the third node" then names the wrong row. The name is the only thing both
    // sides agree on, so it is what the tag says.
    final repeat = seen.update(
      server.name,
      (count) => count + 1,
      ifAbsent: () => 0,
    );
    final tag = repeat == 0
        ? '$portalNodeTagPrefix${server.name}'
        : '$portalNodeTagPrefix${server.name}#$repeat';
    outbounds.add({...node, 'tag': tag});
    if (server.name == selected) {
      // The selected node keeps a second handle with a stable tag, so the routing rule below
      // does not have to name an index that changes when the subscription is re-read.
      outbounds.add({...node, 'tag': portalSelectedTag});
    }
  }
  final document = _selectedDocument(outbounds);
  if (probeInterval != null) {
    // The core times every node itself, on this period, and keeps the results. Nothing of the
    // app runs for this: no sweep, no second core, no map to fill.
    document['burstObservatory'] = {
      'subjectSelector': [portalNodeTagPrefix],
      // Interval and timeout are Go duration strings, not numbers: Xray parses them with
      // time.ParseDuration and rejects anything else.
      'pingConfig': {
        'destination': probeUrl,
        'interval': '${probeInterval.inSeconds}s',
        'timeout': '5s',
        'sampling': 3,
        'httpMethod': 'HEAD',
      },
    };
  }
  return const JsonEncoder.withIndent(' ').convert(document);
}
