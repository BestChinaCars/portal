import 'dart:async';

import 'package:url_launcher/url_launcher.dart';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart' show routedOutbound;
import 'package:fl_clash/enum/enum.dart' show Mode, PageLabel;
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/add.dart';
import 'package:fl_clash/views/access.dart';
import 'package:fl_clash/views/tutorial/portal_tutorial.dart';
import 'package:fl_clash/views/tutorial/tutorial_bus.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/connection/connection_feeds.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'portal_controls.dart';
import 'portal_direct_bus.dart';
import 'portal_filter_circuit.dart';
import 'portal_filter_flow.dart';
import 'portal_gateway.dart';
import 'portal_visual_focus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fl_clash/common/outbound.dart';
import 'package:fl_clash/ui/haptics.dart';

/// Test-only counters for the hidden-window energy contract on the two header
/// controls: a blurred or minimized dashboard must not rebuild the DIRECT hub
/// or the portal connect button on provider traffic. The increments live
/// inside asserts, so release builds compile them out.
@visibleForTesting
class PortalHeroProbe {
  int hubBuilds = 0;
  int connectBuilds = 0;

  void reset() {
    hubBuilds = 0;
    connectBuilds = 0;
  }
}

/// The process-wide [PortalHeroProbe] the widget test reads.
@visibleForTesting
final portalHeroProbe = PortalHeroProbe();

const heroMaxWidth = 520.0;

const _gap = 12.0;

/// Horizontal inset of the dashboard body. The header is exempt: its corner
/// buttons sit flush at the screen's own edges.
const _heroSide = 16.0;

/// The hero home page: the service's logo and name over the plan, the
/// server and one connect button, the way the fork drew it.
/// True while the tour is up: the working screen does not scroll under it.
///
/// The tour measures its target every frame, so a frame cannot lag behind a scroll — but a page the
/// owner scrolls by accident still moves the control out from under the card he is reading. With
/// the list frozen, nothing moves unless the tour moves it.
final tourScrollLocked = ValueNotifier<bool>(false);

class HeroDashboard extends ConsumerStatefulWidget {
  const HeroDashboard({super.key});

  @override
  ConsumerState<HeroDashboard> createState() => _HeroDashboardState();
}

class _HeroDashboardState extends ConsumerState<HeroDashboard>
    with PortalVisualGateAware<HeroDashboard> {
  late final OutboundIpProbe _probe;

  /// Measured button edges anchor the two independent side buses.
  final _hubKey = GlobalKey();
  final _settingsKey = GlobalKey();
  final _appsKey = GlobalKey();
  final _connectionsKey = GlobalKey();
  final _subscriptionsKey = GlobalKey();
  final _circuitKey = GlobalKey();
  final _gatewayFocusNode = FocusNode(debugLabel: 'Portal gateway');

  /// Guards against the tour being pushed twice when the profile list and the first frame
  /// both qualify in the same launch.
  bool _tourRequested = false;

  /// Profiles whose broken-subscription recovery already ran this session.
  final Set<int> _recoveredBroken = {};

  @override
  void initState() {
    super.initState();
    _probe = ref.read(outboundIpProbeProvider.notifier)..watch(routedOutbound);
    // The lock changes what the list does, so the page has to be built again when the tour opens
    // or closes: a physics argument is read at build time and nowhere else.
    tourScrollLocked.addListener(_onLockChanged);
    // The tour runs once, on the first screen a person can act on: a subscription is loaded
    // and there is something to point at. It is drawn after the frame, because it measures
    // the widgets underneath and they have to be laid out first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeShowTutorial();
    });
  }

  /// Shows the tour once a profile exists to point at, but only on the first
  /// launch before the owner has completed it, and only in the network mode:
  /// the simple portal's first run belongs to its own intro. Called on the
  /// first frame, whenever the profile list changes — a subscription imported
  /// after launch (the normal first run: install, then import) still starts the
  /// tour instead of being missed by a one-shot check that ran before the list
  /// was populated — and whenever the mode changes, so a first run that began
  /// in the simple portal still starts the walk the moment the owner switches
  /// to the network himself.
  ///
  /// A completed tour is never auto-started again, neither on later startups
  /// nor after an upgrade; the Settings item remains the manual replay entry.
  void _maybeShowTutorial() {
    if (!mounted || _tourRequested) return;
    final setting = ref.read(appSettingProvider);
    if (setting.tutorialSeen) return;
    // A desktop never opens the first-run tour on its own; it stays manual in Settings.
    if (!system.isMobile) return;
    if (ref.read(profilesProvider).isEmpty) return;
    // Each mode teaches itself: the simple portal's intro owns the simple mode's first run,
    // and the walk owns the network mode's. In the simple mode the walk is not opened — it
    // would force the simple portal back just to teach the switch.
    if (ref.read(patchClashConfigProvider).mode != Mode.rule) return;
    // There is nothing to teach without a network subscription: the tour is about the mode
    // switch, the filter strip and the tile layout, and those are the engine's. A user who only
    // has an xray subscription keeps `tutorialSeen` false, so if a network subscription arrives
    // later the tour starts then — exactly when the mode becomes teachable.
    final engineReady = ref.watch(
      portalAvailabilityProvider.select((state) => state.engine.available),
    );
    if (!engineReady) return;
    // A fresh tour starts from the beginning; an interrupted first-run tour of
    // the current version resumes where it stopped.
    final visibleSteps = tutorialStepsFor(
      isAndroid: system.isAndroid,
      engineAvailable: engineReady,
    );
    final resume = tutorialStartStep(
      seen: setting.tutorialSeen,
      version: setting.tutorialVersion,
      step: setting.tutorialStep,
      visibleSteps: visibleSteps.length,
    );
    // The simple-mode simulation itself lives in `showPortalTutorial`, the one shared entry
    // point, so it holds for the settings item too.
    _tourRequested = true;
    showPortalTutorial(context, fromStep: resume);
  }

  /// A subscription whose engine file reads as corrupt is updated once; a failed update
  /// removes the profile, which drops the owner on the add-subscription screen.
  void _recoverBrokenProfile() {
    final profile = ref.read(currentProfileProvider);
    if (profile == null || !_recoveredBroken.add(profile.id)) return;
    unawaited(() async {
      try {
        await ref.read(profilesActionProvider.notifier).updateProfile(profile);
      } catch (_) {
        await ref
            .read(profilesActionProvider.notifier)
            .deleteProfile(profile.id);
      }
    }());
  }

  void _onLockChanged() {
    if (mounted && portalGateOpen) setState(() {});
  }

  /// The listeners below are registered with `ref.listen`, which Riverpod
  /// does not pause under `TickerMode(false)`. They are UI-only: while the
  /// gate is closed they do nothing, and on return the latest state is
  /// re-read once instead of replaying hidden-time events.
  @override
  void onPortalVisualPaused() {}

  @override
  void onPortalVisualResumed() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeShowTutorial();
    });
    if (ref.read(engineFormatStatusProvider).value?.status ==
        EngineFormatStatus.parseFailed) {
      _recoverBrokenProfile();
    }
  }

  @override
  void dispose() {
    _gatewayFocusNode.dispose();
    tourScrollLocked.removeListener(_onLockChanged);
    _probe.unwatch(routedOutbound);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The profile list can arrive after the first frame (import after install): listen for it
    // so the tour still starts when the first profile lands.
    ref.listen(profilesProvider, (_, _) {
      if (!portalGateOpen) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeShowTutorial();
      });
    });
    // The engine's document is parsed after the profile lands: on the very first frame it is not
    // ready yet and the tour would be turned away. When it becomes available, try again.
    ref.listen(
      portalAvailabilityProvider.select((state) => state.engine.available),
      (_, _) {
        if (!portalGateOpen) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _maybeShowTutorial();
        });
      },
    );
    // The walk belongs to the network mode: a first run that began in the simple portal starts
    // it the moment the owner switches to the network, instead of having been turned away once
    // and never offered again.
    ref.listen(
      patchClashConfigProvider.select((config) => config.mode),
      (_, _) {
        if (!portalGateOpen) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _maybeShowTutorial();
        });
      },
    );
    // A subscription whose engine file reads as corrupt (a half-written download, or a panel
    // that answered an error page) is not shown a dead switch: it is updated once, and if the
    // update fails the profile is removed — which drops the owner on the add-subscription screen.
    ref.listen(engineFormatStatusProvider, (previous, next) {
      if (!portalGateOpen) return;
      if (next.value?.status != EngineFormatStatus.parseFailed) return;
      _recoverBrokenProfile();
    });
    return _buildBody(context);
  }

  Widget _buildBody(BuildContext context) {
    // The header can show a remaining subscription without choosing it for the core.
    // Mode entry still requires the matching slot and a usable document.
    final profiles = ref.watch(profilesProvider);
    final slots = ref.watch(portalProfileSlotsProvider);
    final mode = ref.watch(
      patchClashConfigProvider.select((config) => config.mode),
    );
    final selectedId = mode == Mode.global
        ? slots.simpleProfileId
        : slots.networkProfileId;
    final profile = profiles.getProfile(selectedId) ?? profiles.firstOrNull;
    final padding = EdgeInsets.fromLTRB(
      _heroSide,
      MediaQuery.paddingOf(context).top + 8,
      _heroSide,
      16 + context.bottomInset,
    );
    if (profile == null) {
      return Padding(
        padding: padding,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: heroMaxWidth),
            child: const _EmptyHero(),
          ),
        ),
      );
    }
    // The DIRECT hub rate and the bus overlay need the same subscription
    // names the circuit consumes; they are computed once, before the header.
    final networkOn =
        ref.watch(patchClashConfigProvider.select((s) => s.mode)) == Mode.rule &&
        ref.watch(isStartProvider);
    final engineGroups = networkOn ? ref.watch(groupsProvider) : const <Group>[];
    final subscriptionGroups = engineGroups.isNotEmpty
        ? engineGroups
        : (networkOn
            ? ref.watch(profilePortalGroupsProvider).value ?? const <Group>[]
            : const <Group>[]);
    final subscriptionNames = [
      for (final group in portalGroups(subscriptionGroups)) group.name,
    ];
    final headers = profile.headers;
    final header = Stack(
      alignment: Alignment.center,
      children: [
        // Leave the DIRECT knee readout clear of the title on narrow
        // screens. In simple mode the original centred title remains.
        Padding(
          padding: EdgeInsets.only(
            left: mode == Mode.global ? 112 : 96,
            right: mode == Mode.global ? 112 : 168,
          ),
          child: Consumer(
            // The working screen says the same two facts the list does:
            // name, then traffic, then expiry, in one column.
            builder: (context, ref, _) {
              // Only the name lives in the header. Traffic, expiry and the
              // state mark belong to the subscription card, which is where a
              // person looks for them.
              return EmojiText(
                headers.displayName ?? headers.serviceName ?? 'portal-connect',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.title3.of(context, emphasized: true),
              );
            },
          ),
        ),
        Row(
          children: [
            SizedBox(
              width: 96,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: _settingsKey,
                    tooltip: context.appLocalizations.tools,
                    // Desktop shortcuts reuse their tab; phones keep route history.

                    onPressed: () => openRootDestination(
                      context,
                      ref,
                      PageLabel.tools,
                      (_) => const ToolsView(),
                    ),
                    icon: const GlyphIcon(AppGlyphs.settings, size: 22),
                  ),
                  KeyedSubtree(
                    key: _appsKey,
                    child: IconButton(
                      // Shortcut to the per-app bypass list: the one setting a
                      // user reaches for while looking at the server list.
                      tooltip: context.appLocalizations.accessControl,
                      key: tutorialKeys[TutorialTarget.accessControl],
                      onPressed: () {
                        // The tour hides while the apps list is up and advances only
                        // when the owner closes that screen.
                        tutorialScreenPushed(
                          closeRootDestination(context, ref, PageLabel.access),
                        );
                        unawaited(
                          openRootDestination(
                            context,
                            ref,
                            PageLabel.access,
                            (_) => const AccessView(),
                          ).whenComplete(tutorialScreenPopped),
                        );
                      },
                      icon: const GlyphIcon(AppGlyphs.appsList, size: 22),
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            // The connections list is the engine's answer, and in the simple
            // portal no engine runs: the page could only ever be empty. The
            // button exists exactly where its data exists — in the network.
            // The connections icon keeps its original button and destination.
            // DIRECT's live rate sits beside the Connections outlet knee;
            // the side bus itself enters the Subscriptions button from below.
            if (mode != Mode.global)
              _DirectHubButton(
                readoutKey: _hubKey,
                connectionsKey: _connectionsKey,
                subscriptionFilters: subscriptionNames,
                onPressed: () => openRootDestination(
                  context,
                  ref,
                  PageLabel.connections,
                  (_) => const ConnectionFeedsView(),
                ),
                onDoubleTap: () => ref
                    .read(portalConnectionsBadgeProvider.notifier)
                    .toggle(),
              ),
            GestureDetector(
              onDoubleTap: () =>
                  ref.read(portalProfilesBadgeProvider.notifier).toggle(),
              child: IconButton(
                key: _subscriptionsKey,
                tooltip: context.appLocalizations.profiles,
                onPressed: () => openRootDestination(
                  context,
                  ref,
                  PageLabel.profiles,
                  (_) => const ProfilesView(),
                ),
                icon: Badge(
                  backgroundColor: const Color(0xFF00F5A0),
                  textColor: const Color(0xFF07110C),
                  isLabelVisible: ref.watch(portalProfilesBadgeProvider),
                  label: Text('${ref.watch(profilesProvider).length}'),
                  child: const GlyphIcon(AppGlyphs.profiles, size: 22),
                ),
              ),
            ),
          ],
        ),
      ],
    );
    // One shared gate for the whole dashboard motion: the gateway, the
    // Corner Rows circuit and the header bus overlay receive the exact same
    // foreground/window/route/ticker/reduced-motion condition and share one
    // native window listener. The scope sits above the overlay so the bus
    // painter can subscribe to the same gate.
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        networkOn
            ? PortalFilterCircuit(
                key: _circuitKey,
                subscriptionFilters: subscriptionNames,
                // One clock for every corner-row consumer: the circuit, the
                // header hub and the bus overlay all age against it.
                clock: () => ref.read(portalFilterClockProvider)(),
                // The one on-demand seam: each card resolves its own
                // detail facts through the filter ledger's tooltip
                // contract. Connection hosts inside are display-only
                // private URLs and must never be logged anywhere.
                detailsLoader: (flow) async {
                  final tooltip = await ref
                      .read(portalFlowProvider.notifier)
                      .tooltipFor(
                        flow.name,
                        subscriptionNames,
                        target: flow.target,
                      );
                  if (tooltip == null) return null;
                  return PortalFilterDetails(
                    name: tooltip.name,
                    uploadBytesPerSecond: tooltip.uploadBytesPerSecond,
                    downloadBytesPerSecond:
                        tooltip.downloadBytesPerSecond,
                    openConnections: tooltip.openConnections,
                    fromSnapshot: tooltip.fromSnapshot,
                    connections: [
                      for (final connection in tooltip.connections)
                        PortalConnectionDetails(
                          uploadBytesPerSecond:
                              connection.uploadBytesPerSecond,
                          downloadBytesPerSecond:
                              connection.downloadBytesPerSecond,
                          active: connection.active,
                          host: connection.host,
                        ),
                    ],
                  );
                },
                child: _ConnectButton(
                  key: tutorialKeys[TutorialTarget.start],
                  focusNode: _gatewayFocusNode,
                ),
              )
            : _ConnectButton(
                key: tutorialKeys[TutorialTarget.start],
                focusNode: _gatewayFocusNode,
              ),
        const SizedBox(height: 12),
        PortalPlanCard(key: portalPlanCardKey),
        const SizedBox(height: _gap),
        if (system.isTV)
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent ||
                  event.logicalKey != LogicalKeyboardKey.arrowUp) {
                return KeyEventResult.ignored;
              }
              // The narrow mode controls sit left of the centred gateway;
              // default vertical traversal jumps over it to the header.
              _gatewayFocusNode.requestFocus();
              return KeyEventResult.handled;
            },
            child: const PortalModeSwitch(),
          )
        else
          const PortalModeSwitch(),
      ],
    );
    final physics = tourScrollLocked.value
        ? const NeverScrollableScrollPhysics()
        : const AlwaysScrollableScrollPhysics();
    // One shared gate for the whole dashboard motion: the gateway, the
    // circuit and the header bus overlay follow the exact same condition,
    // mounted by the page shell above DashboardView.
    // The overlay spans the full visible body: independent edge traces
    // enter Settings/Subscriptions from below; their header chains leave
    // Apps/Connections toward the top of the interface.
    return PortalDirectBusOverlay(
        settingsKey: _settingsKey,
        appsKey: _appsKey,
        connectionsKey: _connectionsKey,
        subscriptionsKey: _subscriptionsKey,
        circuitKey: _circuitKey,
        subscriptionFilters: subscriptionNames,
        // Tapping anywhere blank clears only the visual filter focus; the
        // underlying group/server-list selection never moves. A tap that
        // lands on a corner card is not blank space and keeps the focus, so
        // the selected filter's icon never reappears in the portal centre.
        onBlankTapUp: (details) {
          final circuitBox =
              _circuitKey.currentContext?.findRenderObject() as RenderBox?;
          if (circuitBox != null && circuitBox.attached && circuitBox.hasSize) {
            final local = circuitBox.globalToLocal(details.globalPosition);
            final flows = ref
                .read(portalFlowProvider.notifier)
                .visible(
                  subscriptionNames,
                  ref.read(portalFilterClockProvider)(),
                );
            final layout = PortalCircuitLayout(
              width: circuitBox.size.width,
              flows: flows,
            );
            if (layout.slots.any((slot) => slot.rect.contains(local))) {
              return;
            }
          }
          ref.read(portalFilterFocusProvider.notifier).clear();
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                getProfilesColumns(
                  constraints.maxWidth - padding.horizontal,
                  spacing: 16,
                  minItemWidth: 320,
                ) >
                1;
            final servers = PortalServerList(
              key: tutorialKeys[TutorialTarget.autoPingColumn],
              showFilterStrip: !wide,
            );
            if (wide) {
              // The connection, plan, mode and horizontal filter tiles remain fixed.
              // Only server rows have a vertical scroll position. The header is
              // full-bleed: the Settings and Subscriptions buttons sit in the
              // screen's own corners, so the side-bus wires below can enter
              // them vertically at their own x.
              return Padding(
                padding: EdgeInsets.only(top: padding.top),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          _heroSide,
                          0,
                          _heroSide,
                          padding.bottom,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SizedBox(height: 8),
                            controls,
                            const SizedBox(height: 4),
                            const PortalFilterStrip(),
                            Expanded(
                              child: SingleChildScrollView(
                                controller: heroScroll,
                                physics: physics,
                                child: servers,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }
            // The narrow layout still scrolls as one page, but it must fill the window
            // instead of sticking to the phone-sized 520 px cap until the wide breakpoint.
            // Header again stays full-bleed for the corner buttons.
            return SingleChildScrollView(
              controller: heroScroll,
              physics: physics,
              padding: EdgeInsets.only(top: padding.top, bottom: _gap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: _heroSide),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 8),
                        controls,
                        const SizedBox(height: 4),
                        servers,
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
    );
  }
}

class _EmptyHero extends StatelessWidget {
  const _EmptyHero();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The same portal the working screen draws, in its closed state: the start screen
        // is the product's face, not a stretched logo strip.
        LayoutBuilder(
          builder: (context, constraints) {
            final side = (constraints.maxWidth * 0.62).clamp(150.0, 300.0);
            return Center(
              child: PortalGatewayCore(
                isStart: false,
                suspended: false,
                runTime: null,
                size: side,
              ),
            );
          },
        ),
        const SizedBox(height: 18),
        Text(
          appName,
          textAlign: TextAlign.center,
          style: AppTextStyle.title2.of(context, emphasized: true),
        ),
        const SizedBox(height: 24),
        // No "Add profile" gate: the field, the paste key, the file picker, the scanner and
        // its Add button are on the screen from the first launch.
        const AddProfileForm(),
        const SizedBox(height: 40),
        const _GetSubscriptionLink(),
      ],
    );
  }
}

/// The quiet way to get a subscription, under the form.
///
/// It is deliberately small and low-contrast: the screen's job is to take the link a person
/// already has, and only to mention where one comes from.
class _GetSubscriptionLink extends StatelessWidget {
  const _GetSubscriptionLink();

  static const _botUrl = 'https://t.me/portalconnect_bot';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: TextButton(
        onPressed: () => unawaited(
          launchUrl(Uri.parse(_botUrl), mode: LaunchMode.externalApplication),
        ),
        style: TextButton.styleFrom(
          foregroundColor: theme.colorScheme.onSurfaceVariant,
          minimumSize: Size.zero,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(
          context.appLocalizations.getSubscriptionHere,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            decoration: TextDecoration.underline,
            decorationColor: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// When the portal was switched off, in wall-clock milliseconds. Top-level because the
/// closing iris outlives the widget that started it.
final ValueNotifier<int?> portalClosedAtMs = ValueNotifier<int?>(null);

/// When the portal was switched on. The ignition runs from the press, not from the
/// moment the engine reports a tunnel — the picture leads, the task follows.
final ValueNotifier<int?> portalOpenedAtMs = ValueNotifier<int?>(null);

/// The working screen's own scroll, so the tour can show the owner what is further down.
final heroScroll = ScrollController();

class _ConnectButton extends ConsumerStatefulWidget {
  const _ConnectButton({super.key, required this.focusNode});

  final FocusNode focusNode;

  @override
  ConsumerState<_ConnectButton> createState() => _ConnectButtonState();
}

class _ConnectButtonState extends ConsumerState<_ConnectButton> {
  bool _hasSnapshot = false;
  bool _isStart = false;
  bool _suspended = false;
  int? _runTime;
  PortalLive _live = (connections: 0, down: 0, up: 0);
  Traffic _sessionTraffic = const Traffic();
  Widget? _mark;

  /// The press answers with its own rhythm: opening is a heavier double beat, closing a
  /// softer pair — the hand should feel which way the portal is going.
  void _portalHaptics({required bool starting}) {
    // One rhythm per direction: opening swells like a door giving way, closing is the three short
    // knocks of a latch — the hand knows which way the portal went before the screen says it.
    if (starting) {
      unawaited(AppHaptics.opened());
    } else {
      unawaited(AppHaptics.closed());
    }
  }

  /// Only Simple mode shows its connected group's real icon. In Network
  /// mode the centre stays visually empty, while retaining the gateway's
  /// session and live-rate counters (its centre branch owns both).
  Widget? _connectedMark({required bool watch}) {
    final mode = watch
        ? ref.watch(patchClashConfigProvider.select((config) => config.mode))
        : ref.read(patchClashConfigProvider).mode;
    if (mode != Mode.global) return const SizedBox.shrink();
    final groups = watch ? ref.watch(groupsProvider) : ref.read(groupsProvider);
    if (groups.isEmpty) return null;
    final current = watch
        ? ref.watch(
            currentProfileProvider.select(
              (profile) => profile?.currentGroupName,
            ),
          )
        : ref.read(currentProfileProvider)?.currentGroupName;
    final group =
        groups.where((g) => g.name == current).firstOrNull ??
        groups.firstWhere(
          (g) => !isBuiltinOutboundName(g.name),
          orElse: () => groups.first,
        );
    // Only a real icon from the panel: a monogram letter inside the portal reads as a
    // stray glyph, not as a server.
    if (group.icon.isEmpty) return null;
    return SizedBox.square(
      dimension: 56,
      child: CommonTargetIcon(
        src: group.icon,
        fallback: const SizedBox.shrink(),
      ),
    );
  }

  /// Captures everything the button paints. While the gate is open the
  /// providers are watched; while it is closed the last active snapshot is
  /// reused, so hidden traffic cannot rebuild the button. A widget mounted
  /// already hidden takes one read-only snapshot so its first paint matches
  /// the current data.
  void _captureSnapshot({required bool watch}) {
    final isStart = watch
        ? ref.watch(isStartProvider)
        : ref.read(isStartProvider);
    final suspend = watch
        ? ref.watch(suspendProvider)
        : ref.read(suspendProvider);
    _isStart = isStart;
    _suspended = isStart && suspend;
    _runTime = watch ? ref.watch(runTimeProvider) : ref.read(runTimeProvider);
    _live = watch ? ref.watch(portalLiveProvider) : ref.read(portalLiveProvider);
    _sessionTraffic = watch
        ? ref.watch(totalTrafficProvider)
        : ref.read(totalTrafficProvider);
    _mark = _connectedMark(watch: watch);
    _hasSnapshot = true;
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      portalHeroProbe.connectBuilds++;
      return true;
    }());
    // Keep the animation-eligibility dependency registered; data visibility
    // is separate so reduced motion still follows fresh rates/session bytes.
    PortalVisualFocusScope.isActiveOf(context);
    final active = PortalVisualFocusScope.dataVisibleOf(context);
    if (active) {
      _captureSnapshot(watch: true);
    } else if (!_hasSnapshot) {
      _captureSnapshot(watch: false);
    }
    final appLocalizations = context.appLocalizations;
    final isStart = _isStart;
    final suspended = _suspended;
    final runTime = _runTime;
    // Live traffic sets how busy the portal looks: 2 MB/s and above is a full flow.
    final live = _live;
    final rate = (live.up + live.down).toDouble();
    // No connections, no motion: the animation is the wire, not a loop.
    final intensity = live.connections == 0
        ? 0.0
        : (rate / (2 * 1024 * 1024)).clamp(0.08, 1.0);
    // The session's transferred bytes, straight from the core's own total
    // counters: they reset with every stop and every new session, and the
    // existing one-second runtime ticker refreshes them — no new timer.
    final sessionTraffic = _sessionTraffic;
    final sessionText = '↓ ${sessionTraffic.down.traffic.show}'
        ' · ↑ ${sessionTraffic.up.traffic.show}';
    final label = suspended
        ? appLocalizations.suspended
        : isStart
        ? appLocalizations.closePortal
        : appLocalizations.openPortal;
    void toggle() => ref.read(commonActionProvider.notifier).toggleRunning();
    // The portal is the one control a remote must never lose: it wears a ring while focused.
    return FocusRing(
      shape: const CircleBorder(),
      standsOff: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: label,
            child: Semantics(
              button: true,
              label: label,
              child: RisingHold(
                enabled: system.isAndroid,
                onHeld: () {
                  _portalHaptics(starting: !isStart);
                  if (isStart) {
                    portalClosedAtMs.value =
                        DateTime.now().millisecondsSinceEpoch;
                  } else {
                    portalOpenedAtMs.value =
                        DateTime.now().millisecondsSinceEpoch;
                  }
                  toggle();
                },
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    focusNode: widget.focusNode,
                    customBorder: const CircleBorder(),
                    onTap: () {
                      _portalHaptics(starting: !isStart);
                      if (isStart) {
                        portalClosedAtMs.value =
                            DateTime.now().millisecondsSinceEpoch;
                      } else {
                        portalOpenedAtMs.value =
                            DateTime.now().millisecondsSinceEpoch;
                        TutorialBus.fire(TutorialEvent.started);
                      }
                      toggle();
                    },
                    child: PortalGatewayCore(
                      isStart: isStart,
                      closedAtMs: portalClosedAtMs.value,
                      openedAtMs: portalOpenedAtMs.value,
                      suspended: suspended,
                      runTime: runTime,
                      topText: sessionText,
                      center: _mark,
                      intensity: intensity,
                      connections: live.connections,
                      rateText: live.connections == 0
                          ? null
                          : context.appLocalizations.speedKilobytes(
                              (rate / 1024).toStringAsFixed(0),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            getTimeText(runTime),
            style: AppTextStyle.headline.of(context, emphasized: true)
                .copyWith(color: isStart ? Colors.white : const Color(0xFFADB4BD)),
          ),
        ],
      ),
    );
  }
}

/// The DIRECT readout and the original connections icon button share a header
/// row, but are separate surfaces: the passive readout labels the outlet knee;
/// the icon opens connections and keeps its double-tap badge shortcut.
class _DirectHubButton extends ConsumerStatefulWidget {
  const _DirectHubButton({
    required this.readoutKey,
    required this.connectionsKey,
    required this.subscriptionFilters,
    required this.onPressed,
    required this.onDoubleTap,
  });

  final GlobalKey readoutKey;
  final GlobalKey connectionsKey;
  final List<String> subscriptionFilters;
  final VoidCallback onPressed;
  final VoidCallback onDoubleTap;

  @override
  ConsumerState<_DirectHubButton> createState() => _DirectHubButtonState();
}

class _DirectHubButtonState extends ConsumerState<_DirectHubButton> {
  bool _hasSnapshot = false;
  String _rate = '0.0 KB/s';
  bool _directActive = false;
  bool _badgeVisible = false;
  int _requestCount = 0;

  /// Captures the hub rate and badge once per gate state. While the gate is
  /// open the flow and refresh providers are watched; while it is closed the
  /// cached snapshot is reused, so hidden traffic cannot rebuild the hub. A
  /// widget mounted already hidden takes one read-only snapshot so its first
  /// paint matches the current data.
  void _captureSnapshot({required bool watch}) {
    final List<PortalFilterFlow> flows;
    if (watch) {
      ref.watch(portalFlowProvider);
      // The circuit's one-second gate-driven refresh and the shared clock:
      // the hub expires stale DIRECT rates on the same cadence, with no
      // timer of its own.
      ref.watch(portalRowsRefreshProvider);
      final clock = ref.watch(portalFilterClockProvider);
      flows = ref
          .read(portalFlowProvider.notifier)
          .visible(widget.subscriptionFilters, clock());
      _badgeVisible = ref.watch(portalConnectionsBadgeProvider);
      _requestCount = ref.watch(requestsProvider).list.length;
    } else {
      final clock = ref.read(portalFilterClockProvider);
      flows = ref
          .read(portalFlowProvider.notifier)
          .visible(widget.subscriptionFilters, clock());
      _badgeVisible = ref.read(portalConnectionsBadgeProvider);
      _requestCount = ref.read(requestsProvider).list.length;
    }
    PortalFilterFlow? direct;
    for (final flow in flows) {
      if (flow.name == 'DIRECT' && flow.isDirect) {
        direct = flow;
        break;
      }
    }
    _rate = direct == null || direct.reserved
        ? '0.0 KB/s'
        : '${(direct.bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
    _directActive = direct != null && direct.active;
    _hasSnapshot = true;
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      portalHeroProbe.hubBuilds++;
      return true;
    }());
    PortalVisualFocusScope.isActiveOf(context);
    final active = PortalVisualFocusScope.dataVisibleOf(context);
    if (active) {
      _captureSnapshot(watch: true);
    } else if (!_hasSnapshot) {
      _captureSnapshot(watch: false);
    }
    final appLocalizations = context.appLocalizations;
    final rate = _rate;
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Transform.translate(
          offset: const Offset(0, -8),
          child: SizedBox(
            key: widget.readoutKey,
            width: 52,
            height: 48,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    appLocalizations.portalDirectHub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.custom(
                      context,
                      size: 10,
                      leading: 13,
                      weight: FontWeight.w600,
                    ).copyWith(color: theme.colorScheme.onSurface),
                  ),
                  Text(
                    rate,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.custom(context, size: 8, leading: 11)
                        .copyWith(
                          color: _directActive
                              ? (theme.brightness == Brightness.dark
                                    ? laneColor(0)
                                    : const Color(0xFF007A52))
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
        GestureDetector(
          onDoubleTap: widget.onDoubleTap,
          child: IconButton(
            key: widget.connectionsKey,
            tooltip: appLocalizations.connections,
            onPressed: widget.onPressed,
            icon: Badge(
              backgroundColor: const Color(0xFF00F5A0),
              textColor: const Color(0xFF07110C),
              isLabelVisible: _badgeVisible,
              label: Text('$_requestCount'),
              child: const GlyphIcon(AppGlyphs.connections, size: 22),
            ),
          ),
        ),
      ],
    );
  }
}