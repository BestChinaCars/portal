import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/pairing_transport.dart';
import 'package:fl_clash/common/subscription_pairing.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/scan.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

final pairingTransportProvider = Provider<PairingTransport>(
  (ref) => LanPairingTransport(),
);

/// Desktop platforms without camera support use the existing image QR decoder.
final subscriptionScannerProvider =
    Provider<Future<String?> Function(BuildContext)>((ref) {
      return (context) => system.isTV
          ? Future<String?>.value()
          : system.isWindows || system.isLinux
          ? globalState.safeRun<String?>(
              () => picker.pickerConfigQRCode(acceptPairing: true),
            )
          : BaseNavigator.push<String>(context, const ScanPage());
    });

/// One dispatch path for the camera, image picker and every subscription page.
Future<void> scanSubscription(
  BuildContext context,
  WidgetRef ref, {
  String? link,
  VoidCallback? onImported,
}) async {
  final raw = await ref.read(subscriptionScannerProvider)(context);
  if (!context.mounted || raw == null) return;
  final code = SubscriptionQr.parse(raw);
  final l10n = context.appLocalizations;
  if (code == null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l10n.invalidProfileQrcode)));
    return;
  }
  if (code.pairing case final invitation?) {
    final profiles = ref
        .read(profilesProvider)
        .where((p) => p.url.isNotEmpty)
        .toList();
    final selected = await showDialog<List<String>>(
      context: context,
      builder: (_) => _SendSubscriptionDialog(
        invitation: invitation,
        profiles: profiles,
        currentId: ref.read(currentProfileIdProvider),
        link: link,
      ),
    );
    if (!context.mounted || selected == null) return;
    final sent = await ref
        .read(pairingTransportProvider)
        .send(invitation, selected);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(sent ? l10n.pairingSent : l10n.pairingFailed)),
    );
    return;
  }
  final profile = await ref
      .read(profilesActionProvider.notifier)
      .addProfileFromLink(code.link!, navigateToProfiles: false);
  if (context.mounted && profile != null) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l10n.pairingReceived)));
    onImported?.call();
  }
}

class ReceiveSubscriptionPanel extends ConsumerStatefulWidget {
  const ReceiveSubscriptionPanel({super.key, this.onImported, this.onScan});
  final VoidCallback? onImported;
  final Future<void> Function()? onScan;

  @override
  ConsumerState<ReceiveSubscriptionPanel> createState() =>
      _ReceiveSubscriptionPanelState();
}

class _ReceiveSubscriptionPanelState
    extends ConsumerState<ReceiveSubscriptionPanel>
    with WidgetsBindingObserver {
  PairingSession? _session;
  int _generation = 0;
  bool _active = false;
  bool _available = true;
  bool _scanning = false;
  bool _importing = false;
  bool? _received;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null ||
        state == AppLifecycleState.resumed ||
        (system.isDesktop && state == AppLifecycleState.inactive);
  }

  void _sync() {
    final active =
        _foreground &&
        PageActivityScope.isActiveOf(context) &&
        ModalRoute.isCurrentOf(context) != false;
    if (_active == active) return;
    _active = active;
    if (active && !_importing) {
      unawaited(_start());
    } else if (!_importing) {
      _stop();
    }
  }

  void _stop() {
    _generation++;
    final session = _session;
    _session = null;
    unawaited(session?.close());
  }

  Future<void> _start() async {
    _stop();
    final generation = _generation;
    _received = null;
    _available = true;
    PairingSession? session;
    try {
      session = await ref.read(pairingTransportProvider).receive((link) async {
        if (!mounted || !_active || generation != _generation || _importing) {
          return false;
        }
        setState(() => _importing = true);
        try {
          final profile = await ref
              .read(profilesActionProvider.notifier)
              .addProfileFromLink(
                link,
                navigateToProfiles: false,
                interactive: false,
              );
          return profile != null;
        } finally {
          if (mounted) setState(() => _importing = false);
        }
      });
    } on Exception {
      session = null;
    }
    if (!mounted || !_active || generation != _generation) {
      unawaited(session?.close());
      return;
    }
    setState(() {
      _session = session;
      _available = session != null;
    });
    if (session == null) return;
    final received = await session.completed;
    if (!mounted || generation != _generation) return;
    setState(() => _received = received);
    if (received && _active) widget.onImported?.call();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _sync();
    if (mounted) setState(() {});
  }

  Future<void> _scan() async {
    if (_scanning || _importing) return;
    setState(() => _scanning = true);
    try {
      if (widget.onScan case final scan?) {
        await scan();
      } else {
        await scanSubscription(context, ref, onImported: widget.onImported);
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final session = _session;
    return Card(
      margin: EdgeInsets.zero,
      shape: AppShape.lg,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.pairingReceiveHint,
              style: AppTextStyle.headline.of(context),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            if (session != null && _received == null)
              Center(
                child: Focus(
                  onFocusChange: (value) => setState(() => _focused = value),
                  child: Semantics(
                    label: l10n.pairingReceive,
                    image: true,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: AppShape.md.copyWith(
                          side: BorderSide(
                            width: 3,
                            color: _focused
                                ? context.colorScheme.primary
                                : Colors.transparent,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: ExcludeSemantics(
                          child: QrCodeView(
                            key: const ValueKey('receive-subscription-qr'),
                            data: session.invitation.payload,
                            size: system.isTV ? 280 : 200,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else
              Text(
                !_available
                    ? l10n.sendFromPhoneNoNetwork
                    : _received == true
                    ? l10n.pairingReceived
                    : _received == false
                    ? (session != null &&
                              DateTime.now().isBefore(
                                session.invitation.expires,
                              )
                          ? l10n.pairingFailed
                          : l10n.pairingExpired)
                    : l10n.pairingReceiveNote,
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote.of(context),
              ),
            if (!system.isTV) ...[
              const SizedBox(height: 12),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: FilledButton.icon(
                    key: const ValueKey('scan-subscription-qr'),
                    onPressed: _scanning || _importing ? null : _scan,
                    icon: const GlyphIcon(AppGlyphs.qrCode, fill: 1),
                    label: Text(l10n.pairingScan),
                  ),
                ),
              ),
            ],
            if (session != null && _received == null) ...[
              const SizedBox(height: 8),
              Text(
                l10n.pairingReceiveNote,
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote.of(context),
              ),
            ],
            if (!_available || _received != null)
              TextButton(onPressed: _start, child: Text(l10n.pairingRenew)),
          ],
        ),
      ),
    );
  }
}

/// The same brand mark used on About, without the About screen's tap actions.
class SubscriptionBrandMark extends StatelessWidget {
  const SubscriptionBrandMark({super.key});

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ClipRSuperellipse(
        borderRadius: AppRadius.all(22),
        child: Image.asset(
          'assets/images/icon.png',
          key: const ValueKey('subscriptions-brand-mark'),
          width: 92,
          height: 92,
          fit: BoxFit.cover,
        ),
      ),
      const SizedBox(height: 8),
      Text(
        appName,
        textAlign: TextAlign.center,
        style: AppTextStyle.title2.of(context, emphasized: true),
      ),
    ],
  );
}

/// Keep the brand above the list and the receiving card below it. On short
/// viewports the bottom card scrolls inside its own bounded region.
class SubscriptionShareLayout extends StatelessWidget {
  const SubscriptionShareLayout({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) => Column(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Center(child: SubscriptionBrandMark()),
        ),
        Expanded(child: child),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: size.maxHeight * (size.maxHeight < 700 ? 0.35 : 0.45),
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 8 + context.bottomInset),
              child: const ReceiveSubscriptionPanel(),
            ),
          ),
        ),
      ],
    ),
  );
}

class _SendSubscriptionDialog extends StatefulWidget {
  const _SendSubscriptionDialog({
    required this.invitation,
    required this.profiles,
    required this.currentId,
    this.link,
  });
  final PairingInvitation invitation;
  final List<Profile> profiles;
  final int? currentId;
  final String? link;
  @override
  State<_SendSubscriptionDialog> createState() =>
      _SendSubscriptionDialogState();
}

class _SendSubscriptionDialogState extends State<_SendSubscriptionDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.link,
  );
  final _selected = <int>{};
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.profiles.isNotEmpty) {
      final current = widget.profiles.indexWhere(
        (profile) => profile.id == widget.currentId,
      );
      _selected.add(current < 0 ? 0 : current);
    }
  }

  void _send() {
    final manual = _controller.text.trim();
    if (manual.isNotEmpty) {
      final link = profileUrlFromQrCodes([manual]);
      if (link == null) {
        setState(() => _error = context.appLocalizations.invalidLinkTip);
        return;
      }
      Navigator.of(context).pop(<String>[link]);
      return;
    }
    if (_selected.isEmpty) return;
    Navigator.of(context).pop([
      for (final index in _selected.toList()..sort())
        widget.profiles[index].url,
    ]);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return AlertDialog(
      title: Text(l10n.pairingSendTitle),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.pairingSendHint(widget.invitation.host)),
              const SizedBox(height: 16),
              for (final (index, profile) in widget.profiles.indexed)
                if (widget.profiles.length == 1)
                  ListTile(title: Text(profile.realLabel))
                else
                  CheckboxListTile(
                    title: Text(profile.realLabel),
                    value: _selected.contains(index),
                    onChanged:
                        !_selected.contains(index) &&
                            _selected.length >= LanPairingTransport.maxLinks
                        ? null
                        : (value) => setState(() {
                            if (value == true) {
                              _selected.add(index);
                            } else {
                              _selected.remove(index);
                            }
                          }),
                  ),
              TextField(
                controller: _controller,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: l10n.insertSubscriptionLink,
                  errorText: _error,
                ),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _send(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _selected.isEmpty && _controller.text.trim().isEmpty
              ? null
              : _send,
          child: Text(l10n.send),
        ),
      ],
    );
  }
}
