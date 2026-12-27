import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/provider_reader.dart';
import 'package:fl_clash/common/app_ports.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import 'access.dart';
import 'api.dart';
import 'desktop.dart';

// Only the packaged sibling is trusted, never PATH or the privileged Helper.
Future<Process> startAgentGateway() => Process.start(
  path.join(
    path.dirname(Platform.resolvedExecutable),
    Platform.isWindows ? 'portalctl.exe' : 'portalctl',
  ),
  const ['gateway'],
);

final agentGatewayProvider = Provider<AgentGateway>((ref) {
  final gateway = AgentGateway(ref.read);
  ref.listen(appSettingProvider.select((s) => s.agentAccessEnabled), (
    _,
    enabled,
  ) {
    if (enabled) {
      unawaited(gateway.start());
    } else {
      gateway.stop();
    }
  });
  ref.onDispose(gateway.dispose);
  return gateway;
});

/// App-owned process and grant state. Closing a route never revokes authority.
class AgentGateway extends ChangeNotifier {
  AgentGateway(this.read);
  final ProviderReader read;
  Future<Process> Function() startProcess = startAgentGateway;
  Process? _process;
  AgentApi? _api;
  bool starting = false, failed = false;
  Json? card, pending;
  String? approved;
  final scopes = <String>{'observe'};
  BuildContext? _dialogContext;
  BuildContext? _hostContext;
  void Function()? _dismissApproval;
  bool _disposed = false;

  bool get running => _process != null;
  bool get enabled => read(appSettingProvider).agentAccessEnabled;
  bool get _alive => !_disposed && enabled && _process != null;

  void attachHost(BuildContext context) => _hostContext = context;
  void detachHost(BuildContext context) {
    if (_hostContext == context) _hostContext = null;
  }

  void attach(BuildContext context) => _dialogContext = context;
  void detach(BuildContext context) {
    if (_dialogContext == context) _dialogContext = null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void stop() {
    _dismissApproval?.call();
    _dismissApproval = null;
    _api?.dispose();
    _api = null;
    final p = _process;
    _process = null;
    if (p != null) {
      unawaited(p.stdin.close().catchError((_) {}));
      p.kill();
    }
    starting = false;
    card = null;
    pending = null;
    approved = null;
    scopes
      ..clear()
      ..add('observe');
    _changed();
  }

  @override
  void dispose() {
    stop();
    _disposed = true;
    super.dispose();
  }

  void send(Json data) {
    try {
      _process?.stdin.writeln(jsonEncode(data));
    } catch (_) {
      _failed();
    }
  }

  void _failed() {
    if (!_alive && !starting) return;
    stop();
    failed = true;
    _changed();
  }

  void _bringWindowForward() {
    unawaited(windowPort?.show().catchError((_) {}) ?? Future<void>.value());
  }

  Future<void> _surfacePairing() async {
    if (_dialogContext?.mounted == true) return;
    _bringWindowForward();
    final context = _hostContext;
    if (!_alive ||
        context == null ||
        !context.mounted ||
        _dialogContext?.mounted == true) {
      return;
    }
    unawaited(
      showDialog<void>(context: context, builder: (_) => const AgentAccess()),
    );
  }

  Future<bool> ask(String action, Json body) async {
    if (!_alive) return false;
    _bringWindowForward();
    final context = _hostContext ?? _dialogContext;
    if (!_alive || context == null || !context.mounted) return false;
    // Exactly one prompt at a time, including while a dialog is already open.
    if (_dismissApproval != null) return false;
    final text = [
      action,
      if (body['mode'] != null) body['mode'],
      if (body['scopeId'] != null) body['scopeId'],
      if (body['serverId'] != null) body['serverId'],
    ].join(' · ');
    final result = showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        _dismissApproval = () {
          if (dialogContext.mounted) Navigator.of(dialogContext).pop(false);
        };
        final l = AppLocalizations.of(dialogContext);
        return AlertDialog(
          title: Text(l.agentAccess),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [SelectableText(text), Text(l.agentImpact)],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(l.confirm),
            ),
          ],
        );
      },
    );
    final timer = Timer(
      const Duration(seconds: 60),
      () => _dismissApproval?.call(),
    );
    try {
      return await result == true && _alive;
    } finally {
      timer.cancel();
      _dismissApproval = null;
    }
  }

  Future<void> start() async {
    if (_disposed || !enabled || starting || running) return;
    starting = true;
    failed = false;
    _changed();
    Process? current;
    var cleanExit = false;
    try {
      final p = await startProcess();
      current = p;
      if (_disposed || !enabled || !starting) {
        p.kill();
        return;
      }
      _process = p;
      starting = false;
      _changed();
      bool alive() => _alive && _process == p;
      final desktop = DesktopAgent(read, alive);
      final api = AgentApi(snapshot: desktop.snapshot, approve: ask);
      _api = api;
      unawaited(p.stderr.drain<void>());
      unawaited(
        p.stdin.done.catchError((_) {
          if (_process == p) _failed();
        }),
      );
      await for (final line
          in utf8.decoder.bind(p.stdout).transform(const LineSplitter())) {
        if (!alive()) break;
        final event = jsonDecode(line) as Json;
        switch (event['event']) {
          case 'card':
            card = event['card'];
            _changed();
          case 'pending':
            card = null;
            pending = event;
            _changed();
            unawaited(_surfacePairing());
          case 'approved':
            approved = event['expiresAt'];
            _changed();
          case 'renewed':
            api.replaceSession();
          case 'revoked':
          // The helper closes stdout immediately after self-revocation.
          case 'request':
            if (approved == null) throw unauthorized;
            unawaited(
              api.handle(event).then((answer) {
                if (alive()) send({'id': event['id'], ...answer});
              }),
            );
          default:
            throw const FormatException('unknown gateway event');
        }
      }
      cleanExit = true;
    } catch (_) {
      // Gateway errors may contain paths or credentials; never render them.
    }
    if (cleanExit && current != null && _process == current && enabled) {
      // PIN or grant expiry ends the helper, not the opt-in setting. A new
      // helper gets fresh credentials; never carry a grant across rotations.
      stop();
      unawaited(start());
    } else {
      _failed();
    }
  }
}

/// Keeps the process subscribed to the setting even when Settings is closed.
class AgentAccessHost extends ConsumerStatefulWidget {
  const AgentAccessHost({required this.child, this.start, super.key});
  final Widget child;
  final Future<Process> Function()? start;

  @override
  ConsumerState<AgentAccessHost> createState() => _AgentAccessHostState();
}

class _AgentAccessHostState extends ConsumerState<AgentAccessHost> {
  AgentGateway? _gateway;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final gateway = ref.read(agentGatewayProvider);
      _gateway = gateway;
      if (widget.start != null) gateway.startProcess = widget.start!;
      unawaited(gateway.start());
    });
  }

  @override
  void dispose() {
    if (_gateway != null) {
      _gateway!.detachHost(context);
      _gateway!.stop();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gateway = ref.watch(agentGatewayProvider);
    gateway.attachHost(context);
    return widget.child;
  }
}
