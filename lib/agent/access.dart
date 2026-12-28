import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/cursor.dart';
import 'package:fl_clash/ui/typography.dart';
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

  Widget _content(BuildContext context, AgentGateway gateway, bool enabled) {
    final l = AppLocalizations.of(context);
    final card = gateway.card;
    final pending = gateway.pending;
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(l.agentAccess)),
          Checkbox(
            key: const Key('agent-dialog-checkbox'),
            semanticLabel: l.agentAccess,
            value: enabled,
            onChanged: !enabled
                ? null
                : (_) {
                    ref
                        .read(appSettingProvider.notifier)
                        .update((s) => s.copyWith(agentAccessEnabled: false));
                    Navigator.of(context).pop();
                  },
          ),
        ],
      ),
      scrollable: true,
      content: SizedBox(
        width: 470,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(system.isAndroid ? l.agentAndroidPairHint : l.agentPairHint),
            const SizedBox(height: 12),
            if (gateway.failed)
              Text(l.agentStopped, key: const Key('agent-error')),
            if (card != null) ...[
              Text('${card['expiresAt']}'),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tooltip(
                    message: l.copyLink,
                    child: InkWell(
                      mouseCursor: clickableCursor,
                      key: const Key('agent-short-link'),
                      onTap: () => Clipboard.setData(
                        ClipboardData(text: card['app'] as String),
                      ),
                      child: Text(
                        card['app'] as String,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('agent-share'),
                    onPressed: () => Clipboard.setData(
                      ClipboardData(
                        text:
                            '${card['app']}\n${card['fingerprint']} ${card['pairingId']}\nPIN ${card['code']}',
                      ),
                    ),
                    child: Text(l.agentShare),
                  ),
                ],
              ),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('PIN'),
                  SelectableText(
                    card['code'] as String,
                    style: AppTextStyle.title2.of(context),
                  ),
                  TextButton(
                    key: const Key('agent-pin-copy'),
                    onPressed: () => Clipboard.setData(
                      ClipboardData(text: card['code'] as String),
                    ),
                    child: Text(l.copy),
                  ),
                ],
              ),
              if (system.isAndroid)
                SelectableText("${card['fingerprint']} ${card['pairingId']}"),
            ],
            if (pending != null) ...[
              Text("${pending['clientName']} · 127.0.0.1"),
              SelectableText(pending['fingerprint']),
              if (!gateway.approved) ...[
                Text(l.agentConsent),
                for (final String scope in pending['scopes'])
                  CheckboxListTile(
                    title: Text(scope),
                    value: gateway.scopes.contains(scope),
                    onChanged: scope == 'observe'
                        ? null
                        : (yes) {
                            if (yes == true) {
                              gateway.scopes.add(scope);
                            } else {
                              gateway.scopes.remove(scope);
                            }
                            setState(() {});
                          },
                  ),
              ] else ...[
                Text(gateway.scopes.join(', ')),
                Text(l.agentActive),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.close),
        ),
        if (gateway.running || gateway.starting)
          TextButton(
            key: const Key('agent-stop'),
            onPressed: () {
              ref
                  .read(appSettingProvider.notifier)
                  .update((s) => s.copyWith(agentAccessEnabled: false));
              Navigator.of(context).pop();
            },
            child: Text(l.agentStop),
          ),
        if (enabled && !gateway.running && !gateway.starting)
          FilledButton(
            key: const Key('agent-enable'),
            onPressed: () => unawaited(gateway.start()),
            child: Text(l.agentEnable),
          ),
        if (pending != null && !gateway.approved)
          FilledButton(
            onPressed: () => gateway.send({
              'grantId': pending['grantId'],
              'scopes': gateway.scopes.toList(),
            }),
            child: Text(l.confirm),
          ),
      ],
    );
  }
}
