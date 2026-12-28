import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/outbound.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/desktop/xray_child.dart';
import 'package:fl_clash/core/lib.dart';
import 'package:fl_clash/core/service.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/core/xray_subscription.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/plugins/portal_runtime.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/dashboard/portal_controls.dart';
import 'package:fl_clash/views/tutorial/tutorial_bus.dart';

import 'api.dart';

/// The desktop UI's synthetic Android-style Active/generation=1 projection is
/// intentionally not a source here. A warm core is not an active route.
class DesktopEvidence {
  const DesktopEvidence({
    required this.simple,
    required this.run,
    required this.suspended,
    required this.busy,
    required this.child,
    required this.ownerReady,
    required this.expectedPort,
    required this.confirmedPort,
  });
  final bool simple, run, suspended, busy, child, ownerReady;
  final int? expectedPort, confirmedPort;
  bool? get parked => run && suspended ? null : false;
  String get phase {
    if (busy || confirmedPort == null) return 'Unknown';
    if (!run && !child && confirmedPort == 0) return 'Off';
    if (run &&
        !suspended &&
        simple == child &&
        ownerReady &&
        expectedPort != null &&
        expectedPort! > 0 &&
        expectedPort == confirmedPort) {
      return 'Active';
    }
    return 'Unknown';
  }

  bool? get connected => phase == 'Unknown' ? null : phase == 'Active';
}

// A missing channel reply, an optimistic clock, or a stale owner must not
// authorize a write. Only forward known phases, never native diagnostic text.
String _androidPhase(PortalRuntimeStatus? status, bool simple, bool suspended) {
  if (status == null) return 'Unknown';
  if (status.busy || status.failed) return status.phase;
  if (status.phase == 'Off' &&
      status.owner == null &&
      !status.child &&
      !status.engine) {
    return 'Off';
  }
  if (!status.active || suspended || status.generation <= 0) return 'Unknown';
  final ready = simple
      ? status.owner == PortalOwner.xray && status.child && status.fdEpoch > 0
      : status.owner == PortalOwner.mihomo && status.engine && !status.child;
  return ready ? 'Active' : 'Unknown';
}

// Read totals (not the destructive rate sampler) and preserve missing replies.
Json? mihomoSample(Json? data, String generation, bool proxyOnly) {
  final up = data?['up'];
  final down = data?['down'];
  if (up is! int || down is! int || up < 0 || down < 0) return null;
  return {
    'counterEpoch': generation,
    'generation': generation,
    'fdEpoch': null,
    'source': 'mihomo',
    'coverage': proxyOnly ? 'proxied_only' : 'all_engine',
    'upBytes': '$up',
    'downBytes': '$down',
    'sampledAt': utcNow(),
    'quality': 'fresh',
    'upBytesPerSec': null,
    'downBytesPerSec': null,
  };
}

Json? desktopChildSample() {
  final at = DesktopXrayChild.sampledAt;
  if (at == null) return null;
  final totals = DesktopXrayChild.totalTraffic();
  return {
    'counterEpoch': '${DesktopXrayChild.incarnation}',
    'source': 'xray',
    'coverage': 'proxy_inlet',
    'upBytes': '${totals.up.toInt()}',
    'downBytes': '${totals.down.toInt()}',
    'upBytesPerSec': null,
    'downBytesPerSec': null,
    'sampledAt': at.toIso8601String(),
    'quality': DateTime.now().difference(at).inSeconds < 5 ? 'fresh' : 'stale',
  };
}

/// The key, provider names, paths, URLs, credentials and underlying DB IDs
/// never cross the pipe. A new access window invalidates all references.
class Projection {
  final _hash = Hmac(sha256, utf8.encode(opaqueId()));
  String id(List<Object?> parts) => base64Url.encode(
    _hash.convert(utf8.encode(jsonEncode(parts))).bytes.take(18).toList(),
  );
  Json format(
    Profile p,
    FormatKind kind,
    FormatHealth health,
    String revision, {
    String? variantId,
    bool exact = true,
  }) => {
    'format': kind.name,
    'variantId': variantId,
    'revision': revision,
    'lastFetch': null,
    'serverCount': health.serverCount,
    'preflight': switch (health.problem) {
      FormatProblem.noNodes => 'no_nodes',
      FormatProblem.noRules => 'no_rules',
      null => health.usable ? 'usable' : 'invalid',
      _ => health.problem!.name,
    },
    'coreVerdict': exact
        ? formatLaunchLedger.verdict(p.id, p.lastUpdateDate, kind)?.name ??
              'untested'
        : 'untested',
  };
  Json profile(
    Profile p,
    int number,
    List<String> modes,
    List<Json> formats,
    bool failed,
  ) => {
    'id': id(['profile', p.id]),
    'alias': 'Subscription $number',
    'revision': id([p.id, for (final f in formats) f['revision']]),
    'assignedModes': modes,
    'formats': formats,
    'refreshFailureMarked': failed,
    'previousWorking': null,
  };
  Json catalog(
    String rev,
    String name,
    List<Proxy> proxies, {
    required String? selected,
    required bool simple,
    required bool selectable,
    required bool measurable,
    bool auto = false,
    bool ping = false,
    Set<String> groups = const {},
  }) {
    final scope = id(['scope', rev, name]);
    final members = <String, Proxy>{};
    final duplicates = <String>{};
    for (final p in proxies) {
      if (p.name.trim().isEmpty || isBuiltinOutboundName(p.name)) continue;
      if (members.containsKey(p.name)) duplicates.add(p.name);
      members[p.name] = p;
    }
    for (final n in duplicates) {
      members.remove(n);
    }
    final catalog = id([
      scope,
      for (final p in members.values) [p.name, p.type],
    ]);
    String node(String n) => id([catalog, n]);
    const protocols = {
      'vless',
      'vmess',
      'trojan',
      'ss',
      'shadowsocks',
      'hysteria2',
      'hysteria',
      'tuic',
      'wireguard',
      'socks5',
      'http',
      'anytls',
      'ssh',
      'snell',
      'mieru',
    };
    return {
      'scopeId': scope,
      'catalogRevision': catalog,
      'source': simple ? 'saved' : 'live',
      'selectedId': selected != null && members.containsKey(selected)
          ? node(selected)
          : null,
      'effectiveId': null,
      'autoKind': simple ? 'portal' : 'none',
      'autoEnabled': auto,
      'pingEnabled': ping,
      'items': <Json>[
        for (final (index, p) in members.values.indexed)
          {
            'id': node(p.name),
            'alias': 'Portal ${index + 1}',
            'protocol': protocols.contains(p.type.toLowerCase())
                ? p.type.toLowerCase()
                : null,
            'kind': groups.contains(p.name) ? 'selector' : 'node',
            'selectable': selectable && !groups.contains(p.name),
            'measurable': measurable && !groups.contains(p.name),
            'delay': null,
            'autoEligible': null,
          },
      ],
    };
  }
}

typedef _Bank = ({
  List<Json> profiles,
  Json assignments,
  List<XrayServerConfig> servers,
  Set<String> usable,
});

class PortalAgent {
  PortalAgent(this.read, this.alive);
  final ProviderReader read;
  final bool Function() alive;
  final _p = Projection();
  Object? _owner, _context, _bankKey;
  int _generation = 0, _revision = 0;
  Future<_Bank>? _bank;

  /// Equality, not a string dump of provider objects: no secret-bearing state
  /// or per-second ticker values are serialized into a revision or a log.
  Object _stamp() {
    final setup = read(setupActionProvider.notifier);
    final picks = read(proxiesActionProvider.notifier);
    final owner = (
      setup.runIntent,
      setup.configEpoch,
      setup.pushes,
      system.isAndroid
          ? portalRuntime.status.value
          : (
              coreService?.desktopState,
              DesktopXrayChild.incarnation,
              DesktopXrayChild.readyPort.value,
              systemProxyQueue?.epoch,
              systemProxyQueue?.confirmedPort,
              read(desktopBridgeProvider),
            ),
      read(coreStatusProvider),
      read(runningVpnOptionsProvider),
      read(suspendProvider),
      read(isStartProvider),
    );
    if (_owner != owner) {
      _owner = owner;
      _generation++;
    }
    return (
      owner,
      read(currentProfileIdProvider),
      read(profilesProvider),
      read(portalProfileSlotsProvider),
      read(patchClashConfigProvider),
      read(appSettingProvider),
      read(networkSettingProvider),
      read(vpnSettingProvider),
      read(excludeSSIDsProvider),
      read(currentSSIDProvider),
      read(safeModeProvider),
      read(initProvider),
      setup.changingOwner,
      picks.selectionEpoch,
      picks.changingSelection,
      portalModeSwitching.value,
    );
  }

  Future<_Bank> _load(
    List<Profile> profiles,
    PortalProfileSlots slots,
    Set<int> failed,
  ) async {
    final result = <Json>[];
    final assignments = <String, dynamic>{'simple': null, 'network': null};
    final usable = <String>{};
    List<XrayServerConfig> servers = [];
    if (profiles.length > 64) throw unavailable;
    for (final (i, p) in profiles.indexed) {
      if (!alive()) throw unauthorized;
      final modes = [
        if (p.id == slots.networkProfileId) 'network',
        if (p.id == slots.simpleProfileId) 'simple',
      ];
      final formats = <Json>[];
      // One corrupt or unreadable subscription must not suppress all diagnostics.
      Future<({String? body, FormatHealth health})> saved(
        Future<String?> Function() load,
        FormatHealth Function(String?) inspect,
      ) async {
        try {
          final body = await load();
          return (body: body, health: inspect(body));
        } catch (_) {
          return (
            body: null,
            health: const FormatHealth(0, FormatProblem.invalid),
          );
        }
      }

      final main = await saved(() async {
        final file = File(await appPath.getProfilePath('${p.id}'));
        return await file.exists() ? await file.readAsString() : null;
      }, mihomoHealth);
      void add(
        FormatKind kind,
        String? text,
        FormatHealth health, {
        String? variant,
        bool chosen = false,
      }) {
        final mode = kind == FormatKind.mihomo ? 'network' : 'simple';
        final rev = _p.id([
          p.id,
          p.lastUpdateDate?.microsecondsSinceEpoch,
          kind.name,
          variant,
          text,
        ]);
        final v = variant == null ? null : _p.id([p.id, variant]);
        formats.add(
          _p.format(p, kind, health, rev, variantId: v, exact: variant == null),
        );
        if (!chosen) return;
        assignments[mode] = {
          'profileId': _p.id(['profile', p.id]),
          'format': kind.name,
          'variantId': v,
          'revision': rev,
        };
        if (health.usable) {
          usable.add(mode);
          if (mode == 'simple') servers = parseXraySubscription(text!);
        }
      }

      add(
        FormatKind.mihomo,
        main.body,
        main.health,
        chosen: modes.contains('network'),
      );
      final simple =
          modes.contains('simple') &&
          slots.simpleProfileFormat == SimplePortalFormat.xray;
      if (p.subscriptionVariants.isEmpty) {
        final body = await saved(p.readXrayFormat, xrayHealth);
        add(
          FormatKind.xray,
          body.body,
          body.health,
          chosen: simple && slots.simpleProfileVariantId == null,
        );
      } else {
        final selected = p.simpleVariantFor(slots.simpleProfileVariantId);
        for (final variant in p.subscriptionVariants.where(
          (v) => v.format == SimplePortalFormat.xray,
        )) {
          final body = await saved(
            () => p.readVariantFormat(variant),
            xrayHealth,
          );
          add(
            FormatKind.xray,
            body.body,
            body.health,
            variant: variant.id,
            chosen: simple && variant.id == selected?.id,
          );
        }
      }
      result.add(_p.profile(p, i + 1, modes, formats, failed.contains(p.id)));
    }
    return (
      profiles: result,
      assignments: assignments,
      servers: servers,
      usable: usable,
    );
  }

  Future<AgentView> snapshot() async {
    if (!alive()) throw unauthorized;
    final stamp = _stamp();
    void validate() {
      if (!alive()) throw unauthorized;
      if (_stamp() != stamp) throw stale;
    }

    final setup = read(setupActionProvider.notifier);
    final originalIntent = setup.runIntent;
    final picks = read(proxiesActionProvider.notifier);
    final slots = read(portalProfileSlotsProvider);
    final current = read(currentProfileIdProvider);
    final profiles = read(profilesProvider);
    final failed = read(subscriptionRefreshFailuresProvider);
    final bankKey = (profiles, slots, failed);
    if (bankKey != _bankKey) {
      _bankKey = bankKey;
      _bank = _load(profiles, slots, failed);
    }
    final bank = await _bank!;
    validate();
    final patch = read(patchClashConfigProvider);
    final settings = read(appSettingProvider);
    final simple = patch.mode == Mode.global;
    final mode = simple ? 'simple' : 'network';
    final engine = simple ? 'xray' : 'mihomo';
    final run = read(isStartProvider);
    final suspended = read(suspendProvider);
    final android = system.isAndroid;
    final native = android ? await portalRuntime.readStatus() : null;
    validate();
    final child = android ? null : DesktopXrayChild.readyPort.value;
    final childReady = android ? native?.child == true : child != null;
    final bridge = android ? null : read(desktopBridgeProvider);
    final bridged =
        !android && simple && read(simpleAccessRulesProvider).isNotEmpty;
    final coreReady =
        (android || coreService?.desktopState is DesktopCoreRunning) &&
        read(coreStatusProvider) == CoreStatus.connected;
    final busy =
        !read(initProvider) ||
        setup.changingOwner ||
        picks.changingSelection ||
        portalModeSwitching.value ||
        read(safeModeProvider) ||
        patch.mode == Mode.direct;
    final exact =
        current != null &&
        current == (simple ? slots.simpleProfileId : slots.networkProfileId) &&
        bank.usable.contains(mode);
    final applied =
        !simple && exact && coreReady && !busy && await setup.inputsApplied();
    validate();
    final pendingTun = android
        ? read(vpnSettingProvider).enable
        : patch.tun.enable;
    final options = read(runningVpnOptionsProvider);
    final acknowledged = android ? native?.active == true : options != null;
    final phase = android
        ? _androidPhase(native, simple, suspended)
        : DesktopEvidence(
            simple: simple,
            run: run,
            suspended: suspended,
            busy: busy || (!run && acknowledged),
            child: DesktopXrayChild.running,
            ownerReady:
                acknowledged &&
                exact &&
                (simple
                    ? child != null &&
                          (!bridged || coreReady && bridge?.inlet == child)
                    : applied && !pendingTun),
            expectedPort: simple
                ? (bridged ? bridge?.mixed : child)
                : patch.mixedPort,
            confirmedPort: systemProxyQueue?.confirmedPort,
          ).phase;
    final active = phase == 'Active';
    final off = phase == 'Off';
    final stable = (active || off) && !busy && run == active;
    final canAct =
        stable &&
        !suspended &&
        read(excludeSSIDsProvider).isEmpty &&
        read(delayBusyProvider).isEmpty &&
        (setup.requestedRunning == null || setup.requestedRunning == run);
    final traffic = active && simple && !android ? desktopChildSample() : null;
    // Android dispatches approved starts through the same coordinator and
    // system consent as the app button. Desktop stays system-proxy only.
    final canStart = android
        ? simple || applied
        : !pendingTun &&
              !bridged &&
              (simple || applied && read(networkSettingProvider).systemProxy);
    final available = {
      'doctor',
      if (traffic != null || active && (!simple || android)) 'traffic',
      if (off && canAct) 'mode',
      if (stable) 'disconnect',
      if (stable && active || canAct && exact && canStart) 'connect',
    };
    final catalogs = <String, Json>{};
    final filters = <Json>[];
    final targets = <String, ({String group, Proxy proxy})>{};
    final groups = <Group>[];
    final selectorNames = <String>{};
    if (applied) {
      final data = await read(coreHandlerProvider).getProxiesGroupsWithRaw(
        sortType: ProxiesSortType.none,
        delayMap: const {},
        selectedMap: const {},
        defaultTestUrl: defaultTestUrl,
      );
      validate();
      selectorNames.addAll(data.groups.map((group) => group.name));
      for (final g in portalGroups(data.groups)) {
        final raw = data.raw.proxies[g.name];
        if (raw is! Map) continue;
        groups.add(g.copyWith(now: raw['now'] is String ? raw['now'] : null));
      }
    }
    final catalogContext = _p.id([
      mode,
      bank.assignments[mode],
      setup.pushes,
      for (final g in groups)
        [g.name, g.type.name, for (final p in g.all) p.name],
    ]);
    void add(
      String group,
      List<Proxy> proxies,
      String? selected, {
      required bool writable,
    }) {
      final order = catalogs.length + 1;
      final cat = _p.catalog(
        catalogContext,
        group,
        proxies,
        selected: selected,
        simple: simple,
        selectable: writable && canAct,
        measurable:
            canAct &&
            settings.testUrl == defaultTestUrl &&
            (!simple ||
                settings.portalPingXrayAlgorithm == PingAlgorithm.native),
        auto: simple && settings.portalXrayAutoSelectEnabled,
        ping: simple
            ? settings.portalPingXrayEnabled
            : settings.portalPingRulesEnabled,
        groups: selectorNames,
      );
      final scope = cat['scopeId'] as String;
      catalogs[scope] = cat;
      final ids = {
        for (final p in proxies) _p.id([cat['catalogRevision'], p.name]): p,
      };
      for (final row in cat['items']) {
        targets[row['id']] = (group: group, proxy: ids[row['id']]!);
        if (row['selectable']) available.add('selection');
        if (row['measurable']) available.add('delay-tests');
      }
      if (!simple) {
        filters.add({
          'id': scope,
          'scopeId': scope,
          'alias': 'Filter $order',
          'order': order,
          'visible': true,
          'selectable': writable && canAct,
          'selectedId': cat['selectedId'],
          'effectiveId': null,
          'target': selected == 'DIRECT' ? 'direct' : 'unknown',
          'autoKind': cat['autoKind'],
        });
      }
    }

    if (simple && exact) {
      add(
        'simple',
        [for (final s in bank.servers) Proxy(name: s.name, type: s.protocol)],
        portalXrayPickFor(settings, current),
        writable: off,
      );
    } else if (!simple && groups.isNotEmpty) {
      available.add('filters');
      for (final g in groups) {
        add(
          g.name,
          g.all,
          g.now,
          writable:
              active &&
              g.type == GroupType.Selector &&
              g.now != null &&
              !isBuiltinOutboundName(g.now!),
        );
      }
    }
    if (catalogs.isNotEmpty) available.add('servers');
    final context = (
      stamp,
      phase,
      native?.generation,
      native?.fdEpoch,
      native?.owner,
      jsonEncode([
        for (final c in catalogs.values)
          [c['catalogRevision'], c['selectedId']],
      ]),
    );
    if (_context != context) {
      _context = context;
      _revision++;
    }
    final revision = _p.id(['revision', _revision]);
    final generation = '${native?.generation ?? _generation}';
    final fdEpoch = native?.fdEpoch;
    final capture = android
        ? ((fdEpoch ?? 0) > 0 && (simple || options?.enable == true)
              ? 'tun'
              : 'unknown')
        : (bridged ? 'access_bridge' : 'system_proxy');
    final state = <String, dynamic>{
      'mode': mode,
      'desiredEngine': engine,
      'engine': active ? engine : null,
      'controlRevision': revision,
      'phase': phase,
      'connected': active || off ? active : null,
      'generation': generation,
      'fdEpoch': fdEpoch,
      'runRequested': setup.requestedRunning ?? run,
      'capture': active
          ? capture
          : off
          ? 'none'
          : 'unknown',
      'reachability': 'unknown',
      'assignments': bank.assignments,
      'applied': active && applied ? bank.assignments[mode] : null,
      'park': {
        'suspended': suspended,
        'parked': run && suspended ? null : false,
        'reasons': [if (suspended) 'excluded_ssid'],
        'autoResume': null,
        'ssidMatch': null,
      },
      'failureCode': setup.lastConfigError.isNotEmpty
          ? 'config_failed'
          : setup.lastPortalFailure.isNotEmpty
          ? 'child_failed'
          : null,
      'evidence': {
        'ipcReady': coreReady,
        'childReady': childReady,
        'listenerAcknowledged': acknowledged,
        'proxyAcknowledged':
            !android && (systemProxyQueue?.confirmedPort ?? 0) > 0,
        'tunRequested': pendingTun,
        'configApplied': simple ? null : applied,
        'transitionPending': busy || native?.busy == true,
      },
      if (simple && catalogs.isNotEmpty)
        'selection': {
          'scopeId': catalogs.keys.first,
          'selectedId': catalogs.values.first['selectedId'],
          'effectiveId': null,
        },
    };
    return AgentView(
      state: state,
      engines: {
        'mihomo': {
          'mode': 'network',
          'installed': coreReady ? true : null,
          'usable': bank.usable.contains('network'),
        },
        'xray': {
          'mode': 'simple',
          'installed': childReady ? true : null,
          'usable': bank.usable.contains('simple'),
        },
      },
      available: available,
      catalogs: catalogs,
      profiles: bank.profiles,
      filters: filters,
      version: appVersionDefine,
      foreground: !android || read(appVisibleProvider),
      traffic: traffic == null
          ? null
          : {...traffic, 'generation': generation, 'fdEpoch': null},
      readTotals: !active || (simple && !android)
          ? null
          : () async {
              if (simple) {
                final sample = await portalRuntime.readTraffic();
                validate();
                if (sample == null ||
                    sample.generation != native?.generation ||
                    sample.fdEpoch != fdEpoch) {
                  return null;
                }
                return {
                  'counterEpoch': '$generation:$fdEpoch',
                  'generation': generation,
                  'fdEpoch': fdEpoch,
                  'source': 'xray',
                  'coverage': 'tun_inbound',
                  'upBytes': '${sample.up}',
                  'downBytes': '${sample.down}',
                  'upBytesPerSec': null,
                  'downBytesPerSec': null,
                  'sampledAt': utcNow(),
                  'quality': 'fresh',
                };
              }
              final only = settings.onlyStatisticsProxy;
              Json? data;
              try {
                final core = android ? coreLib : coreService;
                data = await core?.invokeMethod<Json>(
                  method: CoreMethod.getTotalTraffic,
                  arguments: only,
                  timeout: const Duration(seconds: 2),
                );
              } catch (_) {
                throw unavailable;
              }
              validate();
              final sample = mihomoSample(data, generation, only);
              if (sample != null) sample['fdEpoch'] = fdEpoch;
              return sample;
            },
      commit: (action, body, guard) async {
        void check() {
          guard();
          validate();
          if (_context != context) throw stale;
        }

        check();
        if (action == 'mode') {
          final newMode = body['mode'] == 'simple' ? Mode.global : Mode.rule;
          if (!bank.usable.contains(body['mode']) ||
              !read(availableModesProvider).contains(newMode)) {
            throw const AgentFailure(422, 'format_unusable');
          }
          if (patch.mode != newMode) {
            read(tcpDelayProvider.notifier).cancelSweep();
            read(engineDelayProvider.notifier).cancelSweep();
            final result = await setup.pickMode(newMode);
            if (!result.ok ||
                read(patchClashConfigProvider).mode != newMode ||
                read(isStartProvider)) {
              throw stale;
            }
          }
          return {
            'mode': body['mode'],
            'changed': patch.mode != newMode,
            'phase': 'Off',
            'connected': false,
            'runRequested': false,
          };
        }
        if (action == 'connect' || action == 'disconnect') {
          final start = action == 'connect';
          if (run != start) {
            final ok = await setup
                .setGuardedRunning(start, check)
                .timeout(const Duration(seconds: 45));
            if (!ok) throw const AgentFailure(502, 'core_refused');
          }
          final intent = setup.runIntent;
          for (var attempt = 0; attempt < 15; attempt++) {
            if (!alive()) throw unavailable;
            if (read(isStartProvider) != start ||
                setup.runIntent != intent ||
                read(currentProfileIdProvider) != current ||
                read(patchClashConfigProvider).mode != patch.mode) {
              throw stale;
            }
            final after = await snapshot();
            if (after.state['connected'] == start) {
              return {
                'changed': run != start,
                'connected': start,
                'phase': after.state['phase'],
                'generation': after.state['generation'],
                'runRequested': start,
              };
            }
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
          throw unavailable;
        }
        final target = targets[body['serverId']]!;
        final name = target.proxy.name;
        final cat = catalogs[body['scopeId']]!;
        if (action == 'selection') {
          final changed = cat['selectedId'] != body['serverId'];
          if (simple) {
            read(appSettingProvider.notifier).update(
              (s) => withPortalXrayPick(s, current, name).copyWith(
                portalXrayManualPicks: {
                  ...s.portalXrayManualPicks,
                  portalProfileKey(current): name,
                },
              ),
            );
            if (portalXrayPickFor(read(appSettingProvider), current) != name) {
              throw unavailable;
            }
          } else {
            if (changed) {
              await picks.changeProxy(
                groupName: target.group,
                proxyName: name,
                reportFailure: false,
              );
            }
            final answer = await read(
              coreHandlerProvider,
            ).groupPick(target.group);
            if (!alive() ||
                read(currentProfileIdProvider) != current ||
                setup.runIntent != originalIntent ||
                read(patchClashConfigProvider).mode != Mode.rule) {
              throw stale;
            }
            if (answer != name) throw const AgentFailure(502, 'core_refused');
            read(portalSelectionProvider.notifier).pickRule(target.group, name);
          }
          return {
            'changed': changed,
            'scopeId': body['scopeId'],
            'selectedId': body['serverId'],
            'effectiveId': null,
            'applied': !simple,
            'autoEnabled': cat['autoEnabled'],
            'generation': generation,
          };
        }
        if (action != 'delay-tests') throw unsupported;
        int? ms;
        String? record;
        if (simple) {
          final result = await testDelayWithChild(
            read,
            [bank.servers.singleWhere((s) => s.name == name)],
            wasRunning: run,
            force: true,
            allowAutoPick: false,
            stillAuthorized: () {
              try {
                check();
                return true;
              } catch (_) {
                return false;
              }
            },
            onMeasurement: (n) => ms = n,
          );
          if (result.cancelled) throw stale;
        } else {
          final busy = read(delayBusyProvider.notifier);
          busy.addAll([name]);
          try {
            final measured = await read(
              coreHandlerProvider,
            ).getDelay(defaultTestUrl, name, const Duration(seconds: 8));
            validate();
            if (measured != null && measured.recordId?.isNotEmpty == true) {
              ms = measured.value;
              record = _p.id([generation, measured.recordId]);
              if (read(portalDelayReportsProvider.notifier).report(measured)) {
                picks.setDelay(measured);
              }
            }
          } finally {
            busy.remove(name);
          }
        }
        validate();
        final ok = (ms ?? 0) > 0;
        return {
          'selectedId': cat['selectedId'],
          'row': {
            'serverId': body['serverId'],
            'status': ok
                ? 'ok'
                : ms == -1
                ? 'timeout'
                : 'failed',
            'ms': ok ? ms : null,
            'measuredAt': utcNow(),
            'method': 'native',
            'recordId': record ?? (ok ? opaqueId() : null),
          },
        };
      },
    );
  }
}
