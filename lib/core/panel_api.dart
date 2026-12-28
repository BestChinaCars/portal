import 'dart:convert';

/// Optional, subscriber-scoped information from the public panel endpoint.
class PanelApi {
  const PanelApi({required this.subscriptionUrl, required this.get});

  /// The subscription link the owner added; the panel resolves its own client request from
  /// the same link, so nothing else has to be configured.
  final String subscriptionUrl;

  /// A GET that returns the body as text, or null when the request failed.
  final Future<String?> Function(String url, Map<String, String> headers) get;

  // The host-wide resolver contains no subscription identifier. Use the
  // subscriber-facing Remnawave /sub/{id}/info route (also reverse-proxied
  // as /{id}/info), never an admin endpoint or a provider-supplied link.
  Uri? get endpoint {
    final uri = Uri.tryParse(subscriptionUrl);
    if (uri == null ||
        !uri.isScheme('https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery) {
      return null;
    }
    final parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(parts.last)) {
      return null;
    }
    if (parts.length > 1 &&
        !{'sub', 'subscription'}.contains(parts[parts.length - 2])) {
      return null;
    }
    return uri.removeFragment().replace(pathSegments: [...parts, 'info']);
  }

  Future<PanelSubscription?> fetch({
    String userAgent = 'Incy/3.9.9',
    Map<String, String> headers = const {},
  }) async {
    final uri = endpoint;
    if (uri == null) return null;
    final body = await get(uri.toString(), {
      ...headers,
      'User-Agent': userAgent,
      'Accept': 'application/json',
    });
    if (body == null || body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      // A reverse proxy may return generic site metadata on unknown routes.
      // Do not mistake its status or webmaster email for a subscriber.
      final data = decoded['response'] ?? decoded['data'] ?? decoded;
      if (data is! Map<String, dynamic> ||
          data['user'] is! Map<String, dynamic>) {
        return null;
      }
      final panel = PanelSubscription.fromJson(decoded);
      return panel.isEmpty ? null : panel;
    } on FormatException {
      return null;
    }
  }
}

/// Only account facts are retained. Never copy raw JSON, short UUIDs, server
/// credentials, subscription URLs, device IDs or administrative fields.
class PanelSubscription {
  const PanelSubscription({
    required this.servers,
    this.trafficLimit,
    this.trafficUsed,
    this.upload,
    this.download,
    this.expiresAt,
    this.details = const {},
  });

  final List<PanelServer> servers;
  final int? trafficLimit;
  final int? trafficUsed;
  final int? upload;
  final int? download;
  final DateTime? expiresAt;
  final Map<String, String> details;

  static PanelSubscription fromJson(Map<String, dynamic> json) {
    final envelope = json['response'] ?? json['data'];
    final data = envelope is Map<String, dynamic> ? envelope : json;
    if (data['isFound'] == false || json['success'] == false) {
      return const PanelSubscription(servers: []);
    }
    final user = data['user'];
    final account = user is Map<String, dynamic> ? user : data;
    final traffic = account['userTraffic'];
    final list = _firstList(data, ['servers', 'SERVERS', 'nodes', 'data']);
    final details = <String, String>{};
    void field(String key, List<String> names) {
      final value = _firstString(account, names);
      if (value != null && value.length <= 256 && !value.contains('://')) {
        details[key] = value;
      }
    }

    void count(String key, List<String> names) {
      final value = _firstInt(account, names) ?? _firstInt(data, names);
      if (value != null && value >= 0) details[key] = '$value';
    }

    field('subscription-username', ['username', 'userName']);
    field('subscription-name', ['subscriptionName', 'planName']);
    field('profile-email', ['email']);
    field('subscription-status', ['userStatus', 'status']);
    field('subscription-reset', ['trafficLimitStrategy', 'resetStrategy']);
    count('subscription-devices', [
      'devicesCount',
      'hwidDeviceCount',
      'devicesUsed',
    ]);
    count('subscription-device-limit', ['hwidDeviceLimit', 'deviceLimit']);
    count('subscription-lifetime-used', [
      'lifetimeTrafficUsedBytes',
      'lifetimeUsedTrafficBytes',
    ]);
    for (final (key, names) in [
      ('subscription-reset-at', ['nextTrafficResetAt', 'resetAt']),
      ('subscription-last-reset', ['lastTrafficResetAt']),
      ('subscription-created', ['createdAt']),
    ]) {
      final date = _firstDate(account, names);
      if (date != null) details[key] = date.toUtc().toIso8601String();
    }
    return PanelSubscription(
      servers: [
        for (final item in list)
          if (item is Map<String, dynamic>) PanelServer.fromJson(item),
      ],
      upload: _firstInt(account, ['upload', 'uploadBytes']),
      download: _firstInt(account, ['download', 'downloadBytes']),
      trafficLimit: _firstInt(account, [
        'trafficLimitBytes',
        'trafficLimit',
        'total',
        'limit',
        'TRAFFIC_LIMIT',
      ]),
      trafficUsed:
          _firstInt(account, [
            'trafficUsedBytes',
            'usedTrafficBytes',
            'trafficUsed',
            'used',
            'TRAFFIC_USED',
          ]) ??
          (traffic is Map<String, dynamic>
              ? _firstInt(traffic, ['usedTrafficBytes'])
              : null),
      expiresAt: _firstDate(account, [
        'expiresAt',
        'expireAt',
        'expires',
        'expire',
        'Expires',
      ]),
      details: details,
    );
  }

  bool get isEmpty =>
      servers.isEmpty &&
      details.isEmpty &&
      expiresAt == null &&
      trafficLimit == null &&
      trafficUsed == null &&
      upload == null &&
      download == null;
}

/// One server as the panel names it.
class PanelServer {
  const PanelServer({
    required this.name,
    this.flag = '',
    this.description = '',
    this.address = '',
    this.port,
  });

  final String name;

  /// The emoji the panel puts in front of the name.
  final String flag;

  /// What the server is for: `Максимальная скорость`, `Глобальный ютуб`.
  final String description;
  final String address;
  final int? port;

  static PanelServer fromJson(Map<String, dynamic> json) => PanelServer(
    name:
        _firstString(json, ['serverName', 'SERVER_NAME', 'name', 'title']) ??
        '',
    flag:
        _firstString(json, ['serverFlag', 'SERVER_FLAG', 'flag', 'emoji']) ??
        '',
    description:
        _firstString(json, ['description', 'desc', 'subtitle', 'note']) ?? '',
    address: _firstString(json, ['address', 'host', 'server']) ?? '',
    port: _firstInt(json, ['port']),
  );

  /// `🇪🇪 Эстония · Максимальная скорость`, the row the owner reads.
  String get label {
    final head = flag.isEmpty ? name : '$flag $name';
    return description.isEmpty ? head : '$head · $description';
  }
}

List<Object?> _firstList(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is List) return value;
  }
  return const [];
}

int? _firstInt(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is int) return value;
    if (value is String) {
      final parsed = int.tryParse(value);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

DateTime? _firstDate(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    final stamp = int.tryParse('$value');
    if (stamp != null) {
      if (stamp <= 0 || stamp > 8640000000000000) continue;
      final millis = stamp > 100000000000 ? stamp : stamp * 1000;
      return DateTime.fromMillisecondsSinceEpoch(millis);
    }
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

String? _firstString(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}
