import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/context.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/core/subscription_health.dart';
import 'package:fl_clash/core/profile_restore.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/models/provider_headers.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/haptics.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/shape.dart';
import 'package:fl_clash/ui/typography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/ui/cursor.dart';
import 'package:material_ui/material_ui.dart';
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

/// Saved format presence. A checked box does not claim the tunnel is online.
class SubscriptionFormatsLights extends ConsumerStatefulWidget {
  const SubscriptionFormatsLights({
    super.key,
    required this.profile,
    this.readHealth = readSubscriptionHealth,
    this.readVariantBody = readProfileVariantBody,
    this.ticketMode = false,
    this.restoreMode = false,
  });
  final Profile profile;
  final SubscriptionHealthReader readHealth;
  final VariantBodyReader readVariantBody;

  /// Allow the release selector and its actions to wrap beside the QR.
  final bool ticketMode;
  final bool restoreMode;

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
      await _load();
    }
  }

  /// The small secondary line under a variant row's core label: the exact
  /// client name that produced this answer, then the persisted server count.
  /// The agent string is sanitized and length-limited; it is the panel's own
  /// value, never rendered raw or unbounded.
  String _variantClientLabel(SubscriptionVariant variant) {
    final ua = variant.userAgent
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
        .trim();
    final uaText = ua.length > 32 ? '${ua.substring(0, 32)}…' : ua;
    if (widget.ticketMode) {
      final client = uaText.contains('/')
          ? uaText.split(RegExp(r'\s+')).first
          : uaText;
      final label = client.isEmpty ? variant.format.name : client;
      if (widget.restoreMode) return label;
      return '$label, ${context.appLocalizations.subscriptionTicketNodes(variant.serverCount)}';
    }
    final count = context.appLocalizations.subscriptionFormatCount(
      variant.serverCount,
    );
    return uaText.isEmpty ? count : '$uaText · $count';
  }

  /// Each mode has its own checkbox; one subscription can serve both modes.
  /// A discovered subscription carries one row per Simple variant, so two
  /// Xray answers from the same panel are two distinct choices.
  Widget _formatOption({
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
    final theme = Theme.of(context);
    final verdict = formatLaunchLedger.verdict(
      widget.profile.id,
      widget.profile.lastUpdateDate,
      kind,
    );
    final enabled = formatReady(health, verdict);
    final busy = ref.watch(isUpdatingProvider(widget.profile.updatingKey));
    final canToggle = !busy && (enabled || selected);

    final labelColor = enabled
        ? (selected
              ? theme.colorScheme.onSurface
              : theme.colorScheme.onSurfaceVariant)
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.45);
    final subtitle = widget.ticketMode
        ? (variantLabel ??
              '$coreLabel, ${context.appLocalizations.subscriptionTicketNodes(health.serverCount)}')
        : coreLabel;
    if (widget.ticketMode && widget.restoreMode) {
      final backup = ref.watch(
        _ticketBackupProvider((
          id: widget.profile.id,
          updated: widget.profile.lastUpdateDate,
          config: restoreKey,
          member: restoreMember,
        )),
      );
      return _BackupRow(
        kind: kind,
        client: variantLabel ?? coreLabel,
        suffix: keySuffix,
        backup: backup,
        restore: busy
            ? null
            : (target) => unawaited(
                _restoreConfig(
                  restoreKey,
                  restoreMember,
                  variantLabel ?? coreLabel,
                  target,
                ),
              ),
      );
    }
    void toggle() {
      unawaited(AppHaptics.tap());
      onToggle(!selected);
    }

    final ticket = widget.ticketMode;
    final failed = verdict == LaunchVerdict.failed;
    final colors = Theme.of(context).colorScheme;
    final accent = failed ? _failedModeColor : _selectedModeColor;
    final check = Checkbox(
      value: selected,
      onChanged: canToggle ? (_) => toggle() : null,
      activeColor: accent,
      side: ticket && !selected
          ? BorderSide(color: colors.onSurfaceVariant, width: 1.5)
          : null,
      materialTapTargetSize: ticket
          ? MaterialTapTargetSize.padded
          : MaterialTapTargetSize.shrinkWrap,
      visualDensity: ticket ? VisualDensity.standard : VisualDensity.compact,
    );
    final selector = Semantics(
      key: Key('format-option-$keySuffix'),
      container: true,
      button: true,
      enabled: canToggle,
      selected: selected,
      checked: selected,
      // Simple formats share one slot; Network is an independent choice.
      inMutuallyExclusiveGroup: kind != FormatKind.mihomo,
      label: modeLabel,
      value: subtitle,
      hint: enabled ? null : _reason(context, health),
      onTap: canToggle ? toggle : null,
      child: ExcludeSemantics(
        child: InkWell(
          mouseCursor: clickableCursor,
          key: Key('format-select-$keySuffix'),
          onTap: canToggle ? toggle : null,
          customBorder: ticket ? AppShape.sm : AppShape.md,
          child: ticket
              ? _TicketRow(
                  kind: kind,
                  title: modeLabel,
                  subtitle: subtitle,
                  selected: selected,
                  enabled: enabled,
                  failed: failed,
                  trailing: check,
                )
              : DecoratedBox(
                  decoration: ShapeDecoration(
                    color: selected
                        ? accent.withValues(alpha: .12)
                        : Colors.transparent,
                    shape: AppShape.md,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          check,
                          const SizedBox(width: 6),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  modeLabel,
                                  style: AppTextStyle.caption1
                                      .of(context, emphasized: selected)
                                      .copyWith(color: labelColor, height: 1.1),
                                ),
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.caption2
                                      .of(context)
                                      .copyWith(
                                        color: enabled
                                            ? theme.colorScheme.onSurfaceVariant
                                            : labelColor,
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
                                              .withValues(alpha: .55),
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
    );
    if (ticket) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: selector,
      );
    }
    const actionSize = BoxConstraints(minWidth: 44, minHeight: 44);
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: Key('format-info-$keySuffix'),
          tooltip: context.appLocalizations.details(coreLabel),
          constraints: actionSize,
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          padding: const EdgeInsets.all(8),
          icon: const GlyphIcon(AppGlyphs.info, size: 16),
          onPressed: busy
              ? null
              : () => unawaited(_showDetails(coreLabel, health, kind)),
        ),
        FutureBuilder<ConfigRestoreTarget?>(
          future: _restoreTarget(restoreKey, restoreMember),
          builder: (context, result) => IconButton(
            key: Key('format-restore-$keySuffix'),
            tooltip: result.data == null
                ? context.appLocalizations.subscriptionRestoreUnavailable
                : context.appLocalizations.restore,
            constraints: actionSize,
            padding: const EdgeInsets.all(8),
            icon: const GlyphIcon(AppGlyphs.undo, size: 16),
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
        ),
      ],
    );
    Widget inline() => Row(
      children: [
        Expanded(child: selector),
        const SizedBox(width: 4),
        actions,
      ],
    );
    return inline();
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
    if (!widget.restoreMode &&
        !hasMihomo &&
        !hasLegacyXray &&
        simpleVariants.isEmpty &&
        !hasLegacyWireGuard) {
      return const SizedBox.shrink();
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

    final rows = [
      if (hasMihomo)
        _formatOption(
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
        ),
      if (hasLegacyXray)
        _formatOption(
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
    // Use the very same targets as the arrows. Do not claim that a backup is
    // missing while a row is still reading its history or another can restore.
    if (widget.ticketMode &&
        widget.restoreMode &&
        _loaded &&
        rows.every((row) => row is _BackupRow && row.missing)) {
      rows.add(
        Text(
          l10n.ticketBackupHint,
          style: AppTextStyle.footnote
              .of(context)
              .copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

typedef _TicketBackup = ({ConfigRestoreTarget target, DateTime? written});

// Read once per visible restore row, including after a file-only rollback.
final _ticketBackupProvider = FutureProvider.autoDispose
    .family<
      _TicketBackup?,
      ({int id, DateTime? updated, String config, String member})
    >((ref, row) async {
      ref.watch(
        profileDocumentChangesProvider.select((changes) => changes[row.id]),
      );
      final path = await appPath.getProfilePath(row.id.toString());
      DateTime? written;
      final target = await readConfigRestoreTarget(
        path,
        row.config,
        row.member,
        onSnapshotWritten: (date) => written = date.toLocal(),
      );
      return target == null ? null : (target: target, written: written);
    }, retry: (_, _) => null);

/// Assignment and restore use the same leading glyph, text column and 48 dp
/// trailing slot. Only the two lines and the action change in restore mode.
class _TicketRow extends StatelessWidget {
  const _TicketRow({
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.selected = false,
    this.enabled = true,
    this.failed = false,
  });

  final FormatKind kind;
  final String title, subtitle;
  final Widget trailing;
  final bool selected, enabled, failed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = failed ? _failedModeColor : _selectedModeColor;
    final caption = AppTextStyle.caption2
        .of(context)
        .copyWith(color: colors.onSurfaceVariant, height: 1.1);
    return Ink(
      decoration: ShapeDecoration(
        shape: AppShape.sm.copyWith(
          side: selected
              ? BorderSide(
                  color: accent,
                  strokeAlign: BorderSide.strokeAlignOutside,
                )
              : BorderSide.none,
        ),
        color: selected ? accent.withValues(alpha: .12) : Colors.transparent,
      ),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: GlyphIcon(
              kind == FormatKind.mihomo
                  ? AppGlyphs.portalLetter
                  : AppGlyphs.globe,
              size: 17,
              color: failed
                  ? colors.error
                  : selected
                  ? colors.primary
                  : colors.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTextStyle.caption1
                        .of(context, emphasized: true)
                        .copyWith(
                          color: enabled
                              ? colors.onSurface
                              : colors.onSurfaceVariant,
                          height: 1.1,
                        ),
                  ),
                  Text(subtitle, style: caption),
                  if (failed)
                    Text(
                      context.appLocalizations.subscriptionFormatStartFailed,
                      style: caption.copyWith(color: colors.error),
                    ),
                ],
              ),
            ),
          ),
          SizedBox.square(dimension: 48, child: trailing),
        ],
      ),
    );
  }
}

class _BackupRow extends StatelessWidget {
  const _BackupRow({
    required this.kind,
    required this.client,
    required this.suffix,
    required this.backup,
    required this.restore,
  });
  final FormatKind kind;
  final String client, suffix;
  final AsyncValue<_TicketBackup?> backup;
  final ValueChanged<ConfigRestoreTarget>? restore;

  bool get missing =>
      !backup.isLoading && !backup.hasError && backup.value == null;

  String stamp(DateTime date) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}.${two(date.month)}.${date.year} ${two(date.hour)}:${two(date.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final value = backup.isLoading || backup.hasError
        ? null
        : backup.value?.target;
    final date = backup.value?.written;
    final detail = backup.isLoading
        ? '…'
        : backup.hasError
        ? strings.subscriptionRestoreUnavailable
        : value == null
        ? strings.ticketNoBackup
        : '${strings.ticketLastBackup}\n${date == null ? '—' : stamp(date)}';
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: _TicketRow(
        kind: kind,
        title: client,
        subtitle: detail,
        trailing: IconButton(
          key: Key('format-restore-$suffix'),
          tooltip: value == null
              ? strings.subscriptionRestoreUnavailable
              : strings.restore,
          style: IconButton.styleFrom(
            foregroundColor: colors.primary,
            disabledForegroundColor: colors.onSurfaceVariant.withValues(
              alpha: .6,
            ),
          ),
          icon: const GlyphIcon(AppGlyphs.undo, size: 19),
          onPressed: value == null || restore == null
              ? null
              : () => restore!(value),
        ),
      ),
    );
  }
}
