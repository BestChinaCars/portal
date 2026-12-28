import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/pairing_transport.dart';
import 'package:fl_clash/common/subscription_pairing.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/scan.dart';
import 'package:fl_clash/providers/portal_window_visual.dart';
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
  final imported = await ref
      .read(profilesActionProvider.notifier)
      .addProfilesFromLinks(code.links, navigateToProfiles: false);
  if (context.mounted && imported) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l10n.pairingReceived)));
    onImported?.call();
  }
}

class ReceiveSubscriptionPanel extends ConsumerStatefulWidget {
  const ReceiveSubscriptionPanel({
    super.key,
    this.onImported,
    this.onScan,
    this.qrSize = 200,
  });

  final double qrSize;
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
    if (isDesktopTargetPlatform) {
      _windowVisible = ref.read(portalWindowVisualProvider).visible;
      ref.listenManual(portalWindowVisualProvider.select((s) => s.visible), (
        _,
        visible,
      ) {
        _windowVisible = visible;
        _sync();
        setState(() {});
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  Timer? _timer;
  final _remaining = ValueNotifier<int>(0);
  bool _windowVisible = true;

  bool get _foreground => isDesktopTargetPlatform
      ? _windowVisible
      : WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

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
    _timer?.cancel();
    final session = _session;
    _session = null;
    unawaited(session?.close());
  }

  void _retry(Duration delay) {
    _timer?.cancel();
    if (!_active) return;
    _timer = Timer(delay, () {
      if (mounted && _active && !_importing) unawaited(_start());
    });
  }

  void _countDown(PairingSession session) {
    final expires = session.invitation.expires;
    int secondsLeft() =>
        (expires.difference(DateTime.now()).inMilliseconds / 1000).ceil();
    final initial = secondsLeft();
    _remaining.value = initial;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      // Both an expired wall clock and a delayed timer can end the cycle.
      final elapsed = initial - timer.tick;
      _remaining.value = elapsed <= 0 ? 0 : secondsLeft().clamp(0, elapsed);
      if (_remaining.value > 0) return;
      timer.cancel();
      // A claimed multi-link transfer owns its HTTP acknowledgement. Its
      // completion, not the clock, starts the next session in that case.
      if (!_importing) unawaited(_start());
    });
  }

  Future<void> _start() async {
    // Remove an expired image even if opening the next socket takes time.
    final replacing = _session != null || !_available;
    _stop();
    final generation = _generation;
    _received = null;
    _available = true;
    if (replacing) setState(() {});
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
    if (session == null) {
      _retry(const Duration(seconds: 15));
      return;
    }
    _countDown(session);
    final received = await session.completed;
    if (!mounted || generation != _generation) return;
    _timer?.cancel();
    if (!_active) {
      _stop();
      return;
    }
    if (!received && !DateTime.now().isBefore(session.invitation.expires)) {
      unawaited(_start());
      return;
    }
    setState(() => _received = received);
    _retry(const Duration(seconds: 3));
    if (received) widget.onImported?.call();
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
    _remaining.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final session = _session;
    // Reserve the QR and countdown while binding. Otherwise scrolling back
    // to a folded header could immediately clip its shorter loading state.
    final pending = _active && _available && session == null;
    final viewport = MediaQuery.sizeOf(context);
    final phone = !system.isTV && viewport.shortestSide < 600;
    final compact = phone || viewport.height < 800;
    // Shrink the phone panel, not the quiet zone or TV scan target.
    final size = system.isTV
        ? 280.0
        : phone
        ? widget.qrSize.clamp(0.0, 132.0)
        : widget.qrSize;
    return Card(
      margin: EdgeInsets.zero,
      shape: AppShape.lg,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: phone ? 8 : 16,
          vertical: system.isTV
              ? (compact ? 4 : 8)
              : phone
              ? 6
              : (compact ? 12 : 16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.pairingReceiveHint,
              style: phone
                  ? AppTextStyle.footnote.of(context, emphasized: true)
                  : AppTextStyle.headline.of(context),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: compact ? 4 : 12),
            if (pending)
              SizedBox(height: size + 8)
            else if (session != null && _received == null)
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
                            size: size,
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
            if (pending)
              Text(
                '—',
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote.of(context, emphasized: true),
              )
            else if (session != null && _received == null)
              ValueListenableBuilder<int>(
                valueListenable: _remaining,
                builder: (context, seconds, _) {
                  final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
                  final rest = (seconds % 60).toString().padLeft(2, '0');
                  return Text(
                    '${l10n.pairingCountdown} $minutes:$rest',
                    key: const ValueKey('pairing-countdown'),
                    style: AppTextStyle.footnote.of(context, emphasized: true),
                    textAlign: TextAlign.center,
                  );
                },
              ),
            if (!system.isTV) ...[
              SizedBox(height: phone ? 4 : 12),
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
            if (pending || session != null && _received == null) ...[
              SizedBox(height: compact ? 4 : 8),
              Text(
                l10n.pairingReceiveNote,
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote.of(context),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shrink the available space, never keep an outgoing credential, socket or
/// countdown alive just for the animation.
class SubscriptionReceiver extends StatelessWidget {
  const SubscriptionReceiver({
    super.key,
    required this.expanded,
    required this.qrSize,
    this.onEnd,
  });

  final bool expanded;
  final double qrSize;
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    final content = expanded
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: ReceiveSubscriptionPanel(qrSize: qrSize),
          )
        : const SizedBox(width: double.infinity, height: 0);
    if (MediaQuery.disableAnimationsOf(context)) return content;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      onEnd: onEnd,
      child: content,
    );
  }
}

/// The empty-library layout has no ticket list to host the receiver sliver.
/// Keep it scrollable on short screens or with enlarged text.
class SubscriptionShareLayout extends StatelessWidget {
  const SubscriptionShareLayout({
    super.key,
    required this.child,
    this.expanded = true,
  });

  final bool expanded;

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: context.contentTopPadding),
    child: LayoutBuilder(
      builder: (context, size) {
        final maxPanelHeight = size.maxHeight * .65;
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxPanelHeight),
              child: SingleChildScrollView(
                child: SubscriptionReceiver(
                  expanded: expanded,
                  // Leave room for the scan action and the Wi-Fi note on
                  // shorter phones without shrinking the TV code.
                  qrSize: (maxPanelHeight - 224).clamp(144.0, 200.0),
                ),
              ),
            ),
            Expanded(child: child),
          ],
        );
      },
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
