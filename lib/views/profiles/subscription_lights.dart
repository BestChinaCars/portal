import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/context.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/core/profile_restore.dart';
import 'package:fl_clash/core/profile_rollback_working.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/models/provider_headers.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/shape.dart';
import 'package:fl_clash/ui/typography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:yaml/yaml.dart';

const _selectedModeColor = Color(0xFF00CFA8);
const _failedModeColor = Color(0xFFE06464);

typedef SubscriptionHealth = ({
  FormatHealth mihomo,
  FormatHealth xray,
  FormatHealth wireguard,
  bool amnezia,
});
typedef SubscriptionHealthReader =
    Future<SubscriptionHealth> Function(Profile profile);
typedef VariantBodyReader =
    Future<String?> Function(Profile profile, SubscriptionVariant variant);

/// The saved body a variant keeps, read for the renderer's health check.
Future<String?> readProfileVariantBody(
  Profile profile,
  SubscriptionVariant variant,
) => profile.readVariantFormat(variant);

/// Read the saved files without creating a missing profile file.
Future<SubscriptionHealth> readSubscriptionHealth(Profile profile) async {
  FormatHealth engine;
  FormatHealth child;
  FormatHealth wireGuard;
  var amnezia = false;
  try {
    final file = File(await appPath.getProfilePath(profile.id.toString()));
    final source = await file.exists() ? await file.readAsString() : null;
    engine = mihomoHealth(source);
    wireGuard = wireGuardHealth(source);
    if (wireGuard.usable) {
      final proxies = (loadYaml(source!) as Map)['proxies'] as List;
      amnezia = proxies.any(
        (node) => node is Map && node['amnezia-wg-option'] != null,
      );
    }
  } catch (_) {
    engine = const FormatHealth(0, FormatProblem.invalid);
    wireGuard = const FormatHealth(0, FormatProblem.invalid);
  }
  try {
    child = xrayHealth(await profile.readXrayFormat());
  } catch (_) {
    child = const FormatHealth(0, FormatProblem.invalid);
  }
  return (mihomo: engine, xray: child, wireguard: wireGuard, amnezia: amnezia);
}

typedef TicketConnectionReader =
    Future<DateTime?> Function(Profile profile, String key, String member);

Future<DateTime?> readTicketConnection(
  Profile profile,
  String key,
  String member,
) async {
  try {
    final path = await appPath.getProfilePath(profile.id.toString());
    final live = await readLiveConfigWorkingRecord(path, key, member);
    if (live?.connectedAt case final at?) return at;
    return (await readConfigRestoreTarget(path, key, member))?.connectedAt;
  } catch (_) {
    return null;
  }
}

/// Saved format presence. A checked box does not claim the tunnel is online.
class SubscriptionFormatsLights extends ConsumerStatefulWidget {
  const SubscriptionFormatsLights({
    super.key,
    required this.profile,
    this.readHealth = readSubscriptionHealth,
    this.readVariantBody = readProfileVariantBody,
    this.ticketMode = false,
    this.ticketLayout,
    this.editMode = false,
    this.readConnectedAt = readTicketConnection,
  });
  final Profile profile;
  final SubscriptionHealthReader readHealth;
  final VariantBodyReader readVariantBody;
  final bool ticketMode;

  /// The card supplies the QR stub and leaves a lane for the open gear menu.
  final Widget Function(bool editing, Widget formats)? ticketLayout;
  final bool editMode;
  final TicketConnectionReader readConnectedAt;

  @override
  ConsumerState<SubscriptionFormatsLights> createState() =>
      _SubscriptionFormatsLightsState();
}

class _SubscriptionFormatsLightsState
    extends ConsumerState<SubscriptionFormatsLights> {
  FormatHealth _mihomo = const FormatHealth(0, FormatProblem.missing);
  FormatHealth _xray = const FormatHealth(0, FormatProblem.missing);
  FormatHealth _wireGuard = const FormatHealth(0, FormatProblem.missing);
  bool _amnezia = false;
  bool _loaded = false;
  Map<String, FormatHealth> _variantHealths = {};
  Set<FormatKind> _restorableKinds = {};
  final Map<String, Future<DateTime?>> _connectionFutures = {};
  final Map<String, Future<ConfigRestoreTarget?>> _ticketRestoreFutures = {};

  @override
  void initState() {
    super.initState();
    formatLaunchLedger.addListener(_refreshLaunchResult);
    unawaited(_load());
  }

  void _refreshLaunchResult() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    formatLaunchLedger.removeListener(_refreshLaunchResult);
    super.dispose();
  }

  @override
  void didUpdateWidget(SubscriptionFormatsLights oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.id != widget.profile.id ||
        oldWidget.profile.lastUpdateDate != widget.profile.lastUpdateDate) {
      _loaded = false;
      _restorableKinds = {};
      _connectionFutures.clear();
      _ticketRestoreFutures.clear();
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final profile = widget.profile;
    final result = await widget.readHealth(profile);
    // A variant's health is its saved body, not its persisted server count: a
    // chosen secondary whose file is absent or corrupt must not read as usable.
    final variantHealths = <String, FormatHealth>{};
    for (final variant in profile.subscriptionVariants) {
      FormatHealth health;
      try {
        final body = await widget.readVariantBody(profile, variant);
        health = variant.format == SimplePortalFormat.xray
            ? xrayHealth(body)
            : wireGuardHealth(body);
      } catch (_) {
        health = const FormatHealth(0, FormatProblem.invalid);
      }
      variantHealths[variant.id] = health;
    }
    if (!mounted ||
        profile.id != widget.profile.id ||
        profile.lastUpdateDate != widget.profile.lastUpdateDate) {
      return;
    }
    setState(() {
      _mihomo = result.mihomo;
      _xray = result.xray;
      _wireGuard = result.wireguard;
      _amnezia = result.amnezia;
      _variantHealths = variantHealths;
      _loaded = true;
    });
    // A broken update must not hide the only route back to a working legacy
    // format. Keep health rendering immediate while history is read from disk.
    final restorable = <FormatKind>{};
    var restoreAmnezia = false;
    try {
      final path = await appPath.getProfilePath(profile.id.toString());
      for (final entry in [
        (FormatKind.mihomo, 'network:mihomo', 'main'),
        (FormatKind.xray, 'simple:xray:legacy', 'xray'),
        (FormatKind.wireguard, 'simple:wireguard:legacy', 'main'),
        (FormatKind.wireguard, 'simple:amneziawg:legacy', 'main'),
      ]) {
        if (await readConfigRestoreTarget(path, entry.$2, entry.$3) != null) {
          restorable.add(entry.$1);
          if (entry.$2 == 'simple:amneziawg:legacy') restoreAmnezia = true;
        }
      }
    } catch (_) {
      // An unavailable history cannot offer a restore.
    }
    if (!mounted ||
        profile.id != widget.profile.id ||
        profile.lastUpdateDate != widget.profile.lastUpdateDate) {
      return;
    }
    if (restorable.isEmpty && _restorableKinds.isEmpty) return;
    setState(() {
      _restorableKinds = restorable;
      if (!_wireGuard.usable && restoreAmnezia) _amnezia = true;
    });
  }

  String _reason(BuildContext context, FormatHealth health) {
    final l10n = context.appLocalizations;
    return switch (health.problem) {
      null => l10n.subscriptionFormatCached,
      FormatProblem.missing => l10n.subscriptionFormatMissing,
      FormatProblem.noRules => l10n.subscriptionFormatNoRules,
      FormatProblem.placeholder => l10n.subscriptionFormatPlaceholder,
      FormatProblem.unsupported => l10n.subscriptionFormatUnsupported,
      FormatProblem.invalid => l10n.subscriptionFormatInvalid,
      FormatProblem.noNodes => l10n.subscriptionFormatNoNodes,
    };
  }

  Future<void> _showDetails(
    String label,
    FormatHealth health,
    FormatKind kind,
  ) async {
    final l10n = context.appLocalizations;
    final updated = widget.profile.lastUpdateDate;
    final verdict = formatLaunchLedger.verdict(
      widget.profile.id,
      updated,
      kind,
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(label),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (health.serverCount > 0)
              Text(l10n.subscriptionFormatCount(health.serverCount))
            else if (health.problem == FormatProblem.missing)
              Text(l10n.subscriptionFormatUnavailable(label)),
            const SizedBox(height: 8),
            if (verdict != LaunchVerdict.accepted && health.problem != null)
              Text(_reason(dialogContext, health)),
            if (verdict == LaunchVerdict.accepted)
              Text(l10n.subscriptionFormatLaunched)
            else if (verdict == LaunchVerdict.failed)
              Text(l10n.subscriptionFormatStartFailed)
            else if (health.usable)
              Text(l10n.subscriptionFormatCached),
            if (updated != null) ...[
              const SizedBox(height: 8),
              Text(
                '${l10n.lastUpdated}: ${MaterialLocalizations.of(dialogContext).formatMediumDate(updated.toLocal())} ${TimeOfDay.fromDateTime(updated.toLocal()).format(dialogContext)}',
              ),
            ],
            if (widget.profile.headers.deviceLimitReached) ...[
              const SizedBox(height: 8),
              Text(l10n.deviceLimitReached),
            ] else if (widget.profile.headers.deviceIdUnsupported) ...[
              const SizedBox(height: 8),
              Text(l10n.deviceIdUnsupported),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.confirm),
          ),
        ],
      ),
    );
  }

  bool _present(FormatHealth health, FormatKind kind) {
    final verdict = formatLaunchLedger.verdict(
      widget.profile.id,
      widget.profile.lastUpdateDate,
      kind,
    );
    return _loaded &&
        (health.usable ||
            verdict == LaunchVerdict.accepted ||
            _restorableKinds.contains(kind));
  }

  Future<ConfigRestoreTarget?> _restoreTarget(String key, String member) async {
    final path = await appPath.getProfilePath(widget.profile.id.toString());
    return readConfigRestoreTarget(path, key, member);
  }

  Future<void> _restoreConfig(
    String key,
    String member,
    String label,
    ConfigRestoreTarget expected,
  ) async {
    final l10n = context.appLocalizations;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.subscriptionRestoreQuestion),
        content: Text(
          [
            label,
            expected.configSha256.substring(0, 12),
            if (expected.connectedAt case final at?)
              ('${l10n.subscriptionConnectedSuccessfully}: '
                  '${MaterialLocalizations.of(dialogContext).formatShortDate(at.toLocal())} '
                  '${TimeOfDay.fromDateTime(at.toLocal()).format(dialogContext)}'),
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.restore),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final restored = await ref
        .read(profilesActionProvider.notifier)
        .rollbackConfig(
          widget.profile.id,
          key: key,
          member: member,
          expected: expected,
        );
    if (!restored && mounted) {
      context.showNotifier(
        l10n.subscriptionRestoreFailed,
        level: MessageLevel.error,
      );
    } else if (restored && mounted) {
      _connectionFutures.clear();
      _ticketRestoreFutures.clear();
      await _load();
    }
  }

  /// The small secondary line under a variant row's core label: the exact
  /// client name that produced this answer, then the persisted server count.
  /// The agent string is sanitized and length-limited; it is the panel's own
  /// value, never rendered raw or unbounded.
  String? _variantClientLabel(SubscriptionVariant variant) {
    final ua = variant.userAgent
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
        .trim();
    final uaText = ua.length > 32 ? '${ua.substring(0, 32)}…' : ua;
    if (widget.ticketMode) {
      // A ticket already shows the count verified from this variant's file.
      return uaText.isEmpty
          ? null
          : uaText.replaceFirst(RegExp(r'/(?=\d)'), ' ');
    }
    final count = context.appLocalizations.subscriptionFormatCount(
      variant.serverCount,
    );
    return uaText.isEmpty ? count : '$uaText · $count';
  }

  Future<DateTime?> _lastConnected(String key, String member) =>
      _connectionFutures.putIfAbsent(
        '$key/$member',
        () => widget.readConnectedAt(widget.profile, key, member),
      );

  String _ticketFormatDescription(FormatHealth health, String coreLabel) {
    final l10n = context.appLocalizations;
    if (health.serverCount > 0) {
      return l10n.subscriptionTicketNodes(health.serverCount);
    }
    if (health.problem == FormatProblem.missing) {
      return l10n.subscriptionFormatUnavailable(coreLabel);
    }
    return _reason(context, health);
  }

  // Keep the text column and its leading controls together on tablets. The
  // ink response still spans the full row. Use the same axis for the mode,
  // its node count, the client name and (in edit mode) the connection time.
  Widget _ticketLine(Widget child) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 232),
      child: child,
    ),
  );

  double _ticketInset(bool editing, double width) => !editing
      ? 48
      : width < 126
      ? 26
      : 36;

  Widget _ticketOption({
    required bool editing,
    required String keySuffix,
    required String modeLabel,
    required String coreLabel,
    String? variantLabel,
    required FormatKind kind,
    required FormatHealth health,
    required bool selected,
    required void Function(bool checked) onToggle,
    required String restoreKey,
    required String restoreMember,
  }) {
    final l10n = context.appLocalizations;
    final busy = ref.watch(isUpdatingProvider(widget.profile.updatingKey));
    final verdict = formatLaunchLedger.verdict(
      widget.profile.id,
      widget.profile.lastUpdateDate,
      kind,
    );
    final canToggle = !busy && (formatReady(health, verdict) || selected);
    final onTap = canToggle ? () => onToggle(!selected) : null;
    final secondary = AppTextStyle.caption2
        .of(context)
        .copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          height: 1.1,
        );
    final leading = editing
        ? FutureBuilder<ConfigRestoreTarget?>(
            future: !widget.editMode
                ? null
                : _ticketRestoreFutures.putIfAbsent(
                    '$restoreKey/$restoreMember',
                    () => _restoreTarget(restoreKey, restoreMember),
                  ),
            builder: (context, result) => IconButton(
              key: Key('format-restore-$keySuffix'),
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 4),
              tooltip: result.data == null
                  ? l10n.subscriptionRestoreUnavailable
                  : l10n.restore,
              icon: const GlyphIcon(AppGlyphs.undo, size: 18),
              onPressed: busy || result.data == null
                  ? null
                  : () => unawaited(
                      _restoreConfig(
                        restoreKey,
                        restoreMember,
                        coreLabel,
                        result.data!,
                      ),
                    ),
            ),
          )
        : Checkbox(
            value: selected,
            onChanged: canToggle
                ? (checked) => onToggle(checked ?? false)
                : null,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            activeColor: verdict == LaunchVerdict.failed
                ? _failedModeColor
                : _selectedModeColor,
          );
    final control = SizedBox.square(dimension: 48, child: leading);
    if (editing) {
      return _ticketLine(
        LayoutBuilder(
          key: Key('format-option-$keySuffix'),
          builder: (context, constraints) {
            final timestamp = FutureBuilder<DateTime?>(
              future: _lastConnected(restoreKey, restoreMember),
              builder: (context, snapshot) {
                final date = snapshot.data?.toLocal();
                final time = date == null
                    ? '—'
                    : DateFormat('dd.MM.yyyy HH:mm').format(date);
                return Text(
                  '${l10n.subscriptionLastConnected}:\n$time',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: secondary.color),
                  textAlign: TextAlign.center,
                );
              },
            );
            final description = Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (variantLabel != null &&
                    widget.profile.subscriptionVariants.length > 1)
                  Text(
                    variantLabel,
                    style: secondary,
                    textAlign: TextAlign.center,
                  ),
                timestamp,
              ],
            );
            // A 48 dp button with a small leading glyph. Let the non-interactive
            // text use the empty part of its padding on narrow tickets.
            final inset = _ticketInset(editing, constraints.maxWidth);
            return Stack(
              alignment: Alignment.centerLeft,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: EdgeInsets.only(left: inset),
                    child: Center(child: description),
                  ),
                ),
                control,
              ],
            );
          },
        ),
      );
    }
    final protocol = kind == FormatKind.xray ? l10n.ticketXray : coreLabel;
    final count = _ticketFormatDescription(health, coreLabel);
    final label = kind == FormatKind.mihomo || health.serverCount == 0
        ? count
        : '$count $protocol';
    return Semantics(
      key: Key('format-option-$keySuffix'),
      container: true,
      button: true,
      enabled: canToggle,
      selected: selected,
      checked: selected,
      inMutuallyExclusiveGroup: kind != FormatKind.mihomo,
      label: modeLabel,
      value: coreLabel,
      onTap: onTap,
      child: InkWell(
        key: Key('format-select-$keySuffix'),
        onTap: onTap,
        onLongPress: busy
            ? null
            : () => unawaited(_showDetails(coreLabel, health, kind)),
        borderRadius: AppRadius.md,
        child: _ticketLine(
          Row(
            children: [
              control,
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      style: AppTextStyle.footnote
                          .of(context, emphasized: selected)
                          .copyWith(
                            color: verdict == LaunchVerdict.failed
                                ? _failedModeColor
                                : null,
                          ),
                    ),
                    if (variantLabel != null)
                      Text(
                        variantLabel,
                        style: secondary,
                        textAlign: TextAlign.center,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Each mode has its own checkbox; one subscription can serve both modes.
  /// A discovered subscription carries one row per Simple variant, so two
  /// Xray answers from the same panel are two distinct choices.
  Widget _formatOption({
    required bool editing,
    required String keySuffix,
    required FormatKind kind,
    required String modeLabel,
    required String coreLabel,
    required FormatHealth health,
    required bool selected,
    required void Function(bool checked) onToggle,
    String? variantLabel,
    required String restoreKey,
    required String restoreMember,
  }) {
    if (widget.ticketMode) {
      return _ticketOption(
        editing: editing,
        keySuffix: keySuffix,
        modeLabel: modeLabel,
        coreLabel: coreLabel,
        variantLabel: variantLabel,
        kind: kind,
        health: health,
        selected: selected,
        onToggle: onToggle,
        restoreKey: restoreKey,
        restoreMember: restoreMember,
      );
    }
    final theme = Theme.of(context);
    final verdict = formatLaunchLedger.verdict(
      widget.profile.id,
      widget.profile.lastUpdateDate,
      kind,
    );
    final enabled = formatReady(health, verdict);
    final canToggle = enabled || selected;

    final labelColor = enabled
        ? (selected
              ? theme.colorScheme.onSurface
              : theme.colorScheme.onSurfaceVariant)
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.45);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            key: Key('format-option-$keySuffix'),
            container: true,
            button: true,
            enabled: canToggle,
            selected: selected,
            checked: selected,
            // Simple formats share one slot; Network is an independent choice.
            inMutuallyExclusiveGroup: kind != FormatKind.mihomo,
            label: modeLabel,
            value: coreLabel,
            hint: enabled ? null : _reason(context, health),
            onTap: canToggle ? () => onToggle(!selected) : null,
            child: ExcludeSemantics(
              // A tint and a genuine checkbox make each assignment visible.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: selected
                      ? (verdict == LaunchVerdict.failed
                                ? _failedModeColor
                                : _selectedModeColor)
                            .withValues(alpha: 0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: InkWell(
                  key: Key('format-select-$keySuffix'),
                  onTap: canToggle ? () => onToggle(!selected) : null,
                  borderRadius: BorderRadius.circular(12),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          Checkbox(
                            value: selected,
                            onChanged: canToggle
                                ? (value) => onToggle(value ?? false)
                                : null,
                            activeColor: verdict == LaunchVerdict.failed
                                ? _failedModeColor
                                : _selectedModeColor,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Tight leading on purpose: two rows of a labelled
                                // control have to fit the row a ListTile lends them.
                                Text(
                                  modeLabel,
                                  softWrap: true,
                                  style: AppTextStyle.caption1
                                      .of(context, emphasized: selected)
                                      .copyWith(color: labelColor, height: 1.1),
                                ),
                                Text(
                                  coreLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.caption2
                                      .of(context)
                                      .copyWith(
                                        color: enabled
                                            ? theme.colorScheme.onSurfaceVariant
                                            : theme.colorScheme.onSurfaceVariant
                                                  .withValues(alpha: 0.45),
                                        height: 1.1,
                                      ),
                                ),
                                if (variantLabel != null)
                                  Text(
                                    variantLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.caption2
                                        .of(context)
                                        .copyWith(
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant
                                              .withValues(alpha: 0.55),
                                          height: 1.1,
                                        ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          key: Key('format-info-$keySuffix'),
          tooltip: context.appLocalizations.details(coreLabel),
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          padding: const EdgeInsets.all(8),
          icon: const GlyphIcon(AppGlyphs.info, size: 16),
          onPressed: () => unawaited(_showDetails(coreLabel, health, kind)),
        ),
        FutureBuilder<ConfigRestoreTarget?>(
          future: _restoreTarget(restoreKey, restoreMember),
          builder: (context, result) => IconButton(
            key: Key('format-restore-$keySuffix'),
            tooltip: result.data == null
                ? context.appLocalizations.subscriptionRestoreUnavailable
                : context.appLocalizations.restore,
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            padding: const EdgeInsets.all(8),
            icon: const GlyphIcon(AppGlyphs.undo, size: 16),
            onPressed: result.data == null
                ? null
                : () => unawaited(
                    _restoreConfig(
                      restoreKey,
                      restoreMember,
                      coreLabel,
                      result.data!,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.profile.type != ProfileType.url && !_wireGuard.usable) {
      return const SizedBox.shrink();
    }
    final l10n = context.appLocalizations;
    final slots = ref.watch(portalProfileSlotsProvider);
    final hasMihomo =
        !_wireGuard.usable && _present(_mihomo, FormatKind.mihomo);
    // One saved response is one row, regardless of Simple protocol. Profiles
    // imported before variant metadata retain their original single rows.
    final simpleVariants = widget.profile.subscriptionVariants;
    final hasLegacyXray =
        simpleVariants.isEmpty && _present(_xray, FormatKind.xray);
    final hasLegacyWireGuard =
        !simpleVariants.any(
          (variant) =>
              variant.format == SimplePortalFormat.wireguard ||
              variant.format == SimplePortalFormat.amneziawg,
        ) &&
        _present(_wireGuard, FormatKind.wireguard);
    if (!hasMihomo &&
        !hasLegacyXray &&
        simpleVariants.isEmpty &&
        !hasLegacyWireGuard) {
      const empty = SizedBox.shrink();
      return widget.ticketLayout?.call(widget.editMode, empty) ?? empty;
    }

    void toggleSimple({
      required SimplePortalFormat format,
      String? variantId,
      required bool checked,
    }) {
      final notifier = ref.read(portalProfileSlotsProvider.notifier);
      if (checked) {
        notifier.selectSimple(widget.profile.id, format, variantId: variantId);
      } else {
        notifier.clearSimple(widget.profile.id, format);
      }
    }

    Widget rows(bool editing) {
      final network = !hasMihomo
          ? null
          : _formatOption(
              editing: editing,
              keySuffix: FormatKind.mihomo.name,
              restoreKey: 'network:mihomo',
              restoreMember: 'main',
              kind: FormatKind.mihomo,
              modeLabel: l10n.formatModeNetwork,
              coreLabel: 'Mihomo',
              health: _mihomo,
              selected: slots.networkProfileId == widget.profile.id,
              onToggle: (checked) {
                final notifier = ref.read(portalProfileSlotsProvider.notifier);
                if (checked) {
                  notifier.selectNetwork(widget.profile.id);
                } else {
                  notifier.clearNetwork(widget.profile.id);
                }
              },
            );
      final simple = <Widget>[
        if (hasLegacyXray)
          _formatOption(
            editing: editing,
            keySuffix: FormatKind.xray.name,
            restoreKey: 'simple:xray:legacy',
            restoreMember: 'xray',
            kind: FormatKind.xray,
            modeLabel: l10n.formatModeSimple,
            coreLabel: 'Xray',
            health: _xray,
            selected:
                slots.simpleProfileId == widget.profile.id &&
                slots.simpleProfileFormat == SimplePortalFormat.xray &&
                slots.simpleProfileVariantId == null,
            onToggle: (checked) =>
                toggleSimple(format: SimplePortalFormat.xray, checked: checked),
          ),
        for (final variant in simpleVariants)
          _formatOption(
            editing: editing,
            keySuffix: variant.id,
            restoreKey: 'simple:${variant.format.name}:${variant.id}',
            restoreMember: variant.id == ProfileExtension.primaryXrayVariantId
                ? 'xray'
                : 'simple.${variant.id}.txt',
            kind: variant.format == SimplePortalFormat.xray
                ? FormatKind.xray
                : FormatKind.wireguard,
            modeLabel: l10n.formatModeSimple,
            coreLabel: switch (variant.format) {
              SimplePortalFormat.xray => 'Xray',
              SimplePortalFormat.wireguard => 'WireGuard',
              SimplePortalFormat.amneziawg => 'AmneziaWG',
            },
            health:
                _variantHealths[variant.id] ??
                const FormatHealth(0, FormatProblem.missing),
            variantLabel: _variantClientLabel(variant),
            selected:
                slots.simpleProfileId == widget.profile.id &&
                slots.simpleProfileFormat == variant.format &&
                slots.simpleProfileVariantId == variant.id,
            onToggle: (checked) => toggleSimple(
              format: variant.format,
              variantId: variant.id,
              checked: checked,
            ),
          ),
        if (hasLegacyWireGuard)
          _formatOption(
            editing: editing,
            keySuffix: FormatKind.wireguard.name,
            restoreKey: 'simple:${_amnezia ? 'amneziawg' : 'wireguard'}:legacy',
            restoreMember: 'main',
            kind: FormatKind.wireguard,
            modeLabel: l10n.formatModeSimple,
            coreLabel: _amnezia ? 'AmneziaWG' : 'WireGuard',
            health: _wireGuard,
            selected:
                slots.simpleProfileId == widget.profile.id &&
                (slots.simpleProfileFormat == SimplePortalFormat.wireguard ||
                    slots.simpleProfileFormat == SimplePortalFormat.amneziawg),
            onToggle: (checked) => toggleSimple(
              format: _amnezia
                  ? SimplePortalFormat.amneziawg
                  : SimplePortalFormat.wireguard,
              checked: checked,
            ),
          ),
      ];
      Widget heading(String text, bool selected) => _ticketLine(
        LayoutBuilder(
          builder: (context, constraints) => Padding(
            padding: EdgeInsets.only(
              left: _ticketInset(editing, constraints.maxWidth),
            ),
            child: Center(
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: AppTextStyle.caption1
                    .of(context, emphasized: selected)
                    .copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      height: 1.1,
                    ),
              ),
            ),
          ),
        ),
      );
      final formats = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.ticketMode) ?network,
          if (widget.ticketMode && simple.isNotEmpty)
            heading(
              l10n.ticketSimple,
              slots.simpleProfileId == widget.profile.id,
            ),
          ...simple,
          if (widget.ticketMode && network != null) ...[
            if (simple.isNotEmpty) const SizedBox(height: 8),
            heading(
              l10n.ticketNetwork,
              slots.networkProfileId == widget.profile.id,
            ),
            network,
          ],
        ],
      );
      return widget.ticketLayout?.call(editing, formats) ?? formats;
    }

    if (!widget.ticketMode || widget.ticketLayout == null) {
      return rows(widget.editMode);
    }
    // Both sets of labels must wrap at their real available widths. Only the
    // selected set is painted, focusable and exposed to accessibility.
    return IndexedStack(
      index: widget.editMode ? 1 : 0,
      alignment: Alignment.center,
      children: [rows(false), rows(true)],
    );
  }
}
