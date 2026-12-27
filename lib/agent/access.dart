import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import 'api.dart';
import 'desktop.dart';

// Only the packaged sibling is trusted. Never resolve a PATH entry, download
// a binary or ask the privileged Helper to start a gateway.
Future<Process> _start() => Process.start(
  path.join(
    path.dirname(Platform.resolvedExecutable),
    Platform.isWindows ? 'portalctl.exe' : 'portalctl',
  ),
  const ['gateway'],
);

/// Persist only permission to pair. The dialog owns the short-lived listener;
/// restoring the checkbox never restores a session or opens a port.
class AgentAccess extends ConsumerStatefulWidget {
  const AgentAccess({super.key, this.start = _start});
  final Future<Process> Function() start;
  @override
  ConsumerState<AgentAccess> createState() => _AccessState();
}

class _AccessState extends ConsumerState<AgentAccess>
    with WidgetsBindingObserver {
  Process? _process;
  AgentApi? _api;
  bool _starting = false, _failed = false, _stopped = false;
  Json? _card, _pending;
  String? _approved;
  final _scopes = {'observe'};
  Completer<bool>? _decision;
  String? _action;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        state != AppLifecycleState.inactive) {
      _lost();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  void _stop() {
    _stopped = true;
    _api?.dispose();
    _api = null;
    _answer(false);
    final p = _process;
    _process = null;
    if (p != null) {
      unawaited(p.stdin.close().catchError((_) {}));
      p.kill();
    }
    _card = null;
    _pending = null;
  }

  void _lost() {
    if (!mounted || _stopped) return;
    _stop();
    setState(() {
      _failed = true;
      _starting = false;
    });
  }

  void _answer(bool yes) {
    final decision = _decision;
    if (decision != null && !decision.isCompleted) decision.complete(yes);
  }

  Future<bool> _ask(String action, Json body) async {
    if (!mounted || _stopped || ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    final decision = Completer<bool>();
    setState(() {
      _decision = decision;
      _action = [
        action,
        if (body['mode'] != null) body['mode'],
        if (body['scopeId'] != null) body['scopeId'],
        if (body['serverId'] != null) body['serverId'],
      ].join(' · ');
    });
    final result = await decision.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () => false,
    );
    if (!mounted || _stopped) return false;
    setState(() {
      _decision = null;
      _action = null;
    });
    return result && ModalRoute.of(context)?.isCurrent == true;
  }

  void _send(Json data) {
    try {
      _process?.stdin.writeln(jsonEncode(data));
    } catch (_) {
      _lost();
    }
  }

  bool get _enabled => ref.read(appSettingProvider).agentAccessEnabled;

  Future<void> _enable() async {
    if (_starting ||
        _stopped ||
        !_enabled ||
        !ref.read(portalWindowVisualProvider).visible) {
      return;
    }
    setState(() => _starting = true);
    try {
      final p = await widget.start();
      if (!mounted || _stopped || !_enabled) {
        p.kill();
        return;
      }
      _process = p;
      bool alive() =>
          mounted &&
          !_stopped &&
          _process == p &&
          _enabled &&
          ref.read(portalWindowVisualProvider).visible;
      final desktop = DesktopAgent(
        ProviderScope.containerOf(context, listen: false).read,
        alive,
      );
      final api = AgentApi(snapshot: desktop.snapshot, approve: _ask);
      _api = api;
      unawaited(p.stderr.drain<void>());
      unawaited(
        p.stdin.done.catchError((_) {
          _lost();
        }),
      );
      await for (final line
          in utf8.decoder.bind(p.stdout).transform(const LineSplitter())) {
        if (!alive()) break;
        final event = jsonDecode(line) as Json;
        switch (event['event']) {
          case 'card':
            setState(() => _card = event['card']);
          case 'pending':
            setState(() {
              _card = null;
              _pending = event;
            });
          case 'approved':
            setState(() => _approved = event['expiresAt']);
          case 'renewed':
            api.replaceSession();
            _answer(false);
          case 'request':
            if (_approved == null) throw unauthorized;
            unawaited(
              api.handle(event).then((answer) {
                if (alive()) _send({'id': event['id'], ...answer});
              }),
            );
          default:
            _lost();
            return;
        }
      }
    } catch (_) {
      /* Errors can include a private path. */
    }
    _lost();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(portalWindowVisualProvider, (_, next) {
      if (!next.visible) _lost();
    });
    final setting = appSettingProvider.select((s) => s.agentAccessEnabled);
    ref.listen(setting, (_, enabled) {
      if (!enabled) _lost();
    });
    final enabled = ref.watch(setting);
    final l = AppLocalizations.of(context);
    final card = _card;
    final pending = _pending;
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
                    _stop();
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
            Text(l.agentPairHint),
            const SizedBox(height: 12),
            if (_failed) Text(l.agentStopped, key: const Key('agent-error')),
            if (card != null) ...[
              Text('${card['expiresAt']}'),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Tooltip(
                    message: l.copyLink,
                    child: InkWell(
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
                            '${card['app']}\n${card['fingerprint']} ${card['pairingId']}',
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
                    style: Theme.of(context).textTheme.headlineSmall,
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
            ],
            if (pending != null) ...[
              Text("${pending['clientName']} · 127.0.0.1"),
              SelectableText(pending['fingerprint']),
              if (_approved == null) ...[
                Text(l.agentConsent),
                for (final String scope in pending['scopes'])
                  CheckboxListTile(
                    title: Text(scope),
                    value: _scopes.contains(scope),
                    onChanged: scope == 'observe'
                        ? null
                        : (yes) => setState(() {
                            if (yes == true) {
                              _scopes.add(scope);
                            } else {
                              _scopes.remove(scope);
                            }
                          }),
                  ),
              ] else ...[
                Text(_scopes.join(', ')),
                Text(_approved!),
                if (_action != null) ...[
                  const Divider(),
                  SelectableText(_action!),
                  Text(l.agentImpact),
                ],
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _stop();
            Navigator.of(context).pop();
          },
          child: Text(_starting ? l.agentStop : l.close),
        ),
        if (enabled && !_starting && !_stopped)
          FilledButton(
            key: const Key('agent-enable'),
            onPressed: _enable,
            child: Text(l.agentEnable),
          ),
        if (pending != null && _approved == null)
          FilledButton(
            onPressed: () => _send({
              'grantId': pending['grantId'],
              'scopes': _scopes.toList(),
            }),
            child: Text(l.confirm),
          ),
        if (_decision != null) ...[
          TextButton(onPressed: () => _answer(false), child: Text(l.cancel)),
          FilledButton(onPressed: () => _answer(true), child: Text(l.confirm)),
        ],
      ],
    );
  }
}
