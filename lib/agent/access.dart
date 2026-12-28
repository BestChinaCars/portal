import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/cursor.dart';
import 'package:fl_clash/ui/typography.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'gateway.dart';

/// The dialog displays app-owned access; it never owns the listener or grants.
class AgentAccess extends ConsumerStatefulWidget {
  const AgentAccess({super.key, this.start});
  final Future<Process> Function()? start;

  @override
  ConsumerState<AgentAccess> createState() => _AccessState();
}

class _AccessState extends ConsumerState<AgentAccess> {
  AgentGateway? _gateway;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final gateway = ref.read(agentGatewayProvider);
    if (widget.start != null) gateway.startProcess = widget.start!;
    gateway.attach(context);
    _gateway = gateway;
  }

  @override
  void dispose() {
    _gateway?.detach(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gateway = ref.watch(agentGatewayProvider);
    final enabled = ref.watch(
      appSettingProvider.select((s) => s.agentAccessEnabled),
    );
    return ListenableBuilder(
      listenable: gateway,
      builder: (context, _) => _content(context, gateway, enabled),
    );
  }

  List<Widget> _permissionRows(BuildContext context, AgentGateway gateway) {
    final l = AppLocalizations.of(context);
    final requested = gateway.pending!['scopes'] as List;
    final labels = _permissions(l);
    final optional = labels.keys
        .where((id) => id != 'observe' && requested.contains(id))
        .toList();
    final selected = gateway.scopes;
    final all = optional.every(selected.contains);
    final some = optional.any(selected.contains);
    void toggle(Iterable<String> ids, bool enabled) {
      if (gateway.approving || gateway.approved) return;
      setState(() {
        if (enabled) {
          selected.addAll(ids);
        } else {
          selected.removeAll(ids);
        }
      });
    }

    return [
      if (optional.any(
        (id) => id.endsWith('.write') || id.startsWith('tunnel.'),
      ))
        Text(l.agentChanges, style: AppTextStyle.footnote.of(context)),
      CheckboxListTile(
        key: const Key('agent-all'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(l.agentAll, style: AppTextStyle.headline.of(context)),
        subtitle: optional.isEmpty ? Text(l.agentBasicOnly) : null,
        tristate: true,
        value: all
            ? true
            : some
            ? null
            : false,
        onChanged: optional.isEmpty || gateway.approving
            ? null
            : (_) => toggle(optional, !all),
      ),
      for (final id in ['observe', ...optional])
        CheckboxListTile(
          key: ValueKey('agent-scope-$id'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(labels[id]!),
          value: selected.contains(id),
          onChanged: id == 'observe' || gateway.approving
              ? null
              : (yes) => toggle([id], yes == true),
        ),
    ];
  }

  Widget _content(BuildContext context, AgentGateway gateway, bool enabled) {
    final l = AppLocalizations.of(context);
    final phase = gateway.phase;
    final card = gateway.card;
    final pending = gateway.pending;
    void toggle(bool value) {
      ref
          .read(appSettingProvider.notifier)
          .update((s) => s.copyWith(agentAccessEnabled: value));
      if (!value) Navigator.of(context).pop();
    }

    return AlertDialog(
      key: ValueKey(phase),
      title: Text(switch (phase) {
        AgentPhase.waiting => l.agentWaiting,
        AgentPhase.pending => l.agentPermissions,
        AgentPhase.approved => l.agentGranted,
        _ => l.agentAccess,
      }),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      scrollable: true,
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!enabled ||
                (phase == AgentPhase.stopped && !gateway.failed)) ...[
              Text(l.agentIntro),
              const SizedBox(height: 12),
              Text(system.isAndroid ? l.agentAndroidPairHint : l.agentLocal),
              const SizedBox(height: 12),
              Text(l.agentActive, style: AppTextStyle.footnote.of(context)),
            ],
            if (phase == AgentPhase.starting) Text(l.agentStarting),
            if (phase == AgentPhase.stopped && gateway.failed)
              Text(l.agentStopped, key: const Key('agent-error')),
            if (card != null)
              _PairingCard(key: ValueKey(card['pairingId']), card: card),
            if (pending != null) ...[
              Text(
                pending['clientName'] as String,
                style: AppTextStyle.headline.of(context),
              ),
              const SizedBox(height: 8),
              if (gateway.approved) ...[
                Text(l.agentActive),
                const SizedBox(height: 16),
                Text(l.agentAllowed, style: AppTextStyle.headline.of(context)),
                for (final entry in _permissions(l).entries)
                  if (gateway.scopes.contains(entry.key))
                    Text('• ${entry.value}'),
              ] else ...[
                Text(l.agentConsent),
                const SizedBox(height: 6),
                SelectableText(
                  pending['fingerprint'] as String,
                  style: AppTextStyle.footnote.of(context),
                ),
                const SizedBox(height: 8),
                ..._permissionRows(context, gateway),
              ],
            ],
          ],
        ),
      ),
      actions: [
        if (phase != AgentPhase.pending && !gateway.approved)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.close),
          ),
        if (enabled)
          TextButton(
            key: const Key('agent-stop'),
            onPressed: () => toggle(false),
            child: Text(
              phase == AgentPhase.pending ? l.agentDecline : l.agentStop,
            ),
          ),
        if (!enabled || phase == AgentPhase.stopped)
          FilledButton(
            key: const Key('agent-enable'),
            onPressed: enabled
                ? () => unawaited(gateway.start())
                : () => toggle(true),
            child: Text(enabled ? l.retry : l.agentEnable),
          ),
        if (phase == AgentPhase.pending)
          FilledButton(
            key: const Key('agent-grant'),
            onPressed: gateway.approving ? null : () => gateway.grant(pending!),
            child: Text(l.agentGrant),
          ),
        if (gateway.approved)
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.done),
          ),
      ],
    );
  }
}

// Use the same order for terminal setup, consent and the granted summary.
Map<String, String> _permissions(AppLocalizations l) => {
  'observe': l.agentObserve,
  'logs.read': l.agentLogs,
  'profiles.read': l.agentProfiles,
  'diagnostics': l.agentDiagnostics,
  'probe': l.agentProbe,
  'route.write': l.agentRoute,
  'mode.write': l.agentMode,
  'tunnel.start': l.agentStartVpn,
  'tunnel.stop': l.agentStopVpn,
};

class _PairingCard extends StatefulWidget {
  const _PairingCard({required this.card, required super.key});
  final Map<String, dynamic> card;

  @override
  State<_PairingCard> createState() => _PairingCardState();
}

class _PairingCardState extends State<_PairingCard> {
  String? _copied;
  bool _failed = false;

  Future<void> _copy(String target, String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      setState(() {
        _copied = target;
        _failed = false;
      });
    } on PlatformException {
      if (!mounted) return;
      setState(() {
        _copied = null;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final card = widget.card;
    final address = card['app'] as String;
    final line = "${card['fingerprint']} ${card['pairingId']}";
    final pin = card['code'] as String;
    final expiry = DateTime.tryParse(card['expiresAt'] as String)?.toLocal();
    const forward = 'adb forward tcp:19444 tcp:19444';
    // Only the public pin (certificate fingerprint) and pairing ID go to chat.
    // portalctl reads the private PIN separately from the operator's terminal.
    final instructions = [
      if (system.isAndroid) ...[l.agentAndroidPrompt, forward],
      l.agentPrompt,
      address,
      line,
    ].join('\n');
    final note = AppTextStyle.footnote.of(context);
    Widget label(String target, String text) => Semantics(
      liveRegion: true,
      child: Text(_copied == target ? l.copySuccess : text),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (system.isAndroid) ...[
          Text(l.agentAndroidPairHint),
          const SizedBox(height: 8),
        ],
        Text(l.agentPairHint),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('agent-share'),
          onPressed: () => _copy('instructions', instructions),
          child: label('instructions', l.agentShare),
        ),
        const SizedBox(height: 12),
        if (_failed) Text(l.clipboardWriteFailed),
        Text(l.agentPinHint, style: note),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SelectableText(
              '${pin.substring(0, 4)} ${pin.substring(4)}',
              style: AppTextStyle.title2.of(context, emphasized: true),
            ),
            TextButton(
              key: const Key('agent-pin-copy'),
              onPressed: () => _copy('pin', pin),
              child: label('pin', l.agentCopyPin),
            ),
          ],
        ),
        if (expiry != null)
          Text(
            '${l.agentRefresh} ${DateFormat.Hms().format(expiry)}',
            style: note,
          ),
        ExpansionTile(
          key: const Key('agent-terminal'),
          tilePadding: EdgeInsets.zero,
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          title: Text(
            l.agentTerminal,
            style: AppTextStyle.subheadline.of(context),
          ),
          children: [
            if (system.isAndroid) const SelectableText(forward),
            Text(l.agentTerminalHint, style: note),
            TextButton(
              key: const Key('agent-line-copy'),
              onPressed: () => _copy('line', line),
              child: label('line', l.agentCopyLine),
            ),
            TextButton(
              key: const Key('agent-scopes-copy'),
              onPressed: () =>
                  _copy('scopes', _permissions(l).keys.skip(1).join(' ')),
              child: label('scopes', l.agentCopyScopes),
            ),
            Tooltip(
              message: l.copyLink,
              child: InkWell(
                mouseCursor: clickableCursor,
                key: const Key('agent-short-link'),
                onTap: () => _copy('address', address),
                child: Text(
                  _copied == 'address' ? l.copySuccess : address,
                  style: note.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
            SelectableText(line, style: note),
          ],
        ),
      ],
    );
  }
}
