import 'dart:async';

import 'package:url_launcher/url_launcher.dart';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart' show routedOutbound;
import 'package:fl_clash/enum/enum.dart' show Mode, PageLabel;
import 'package:fl_clash/manager/theme_manager.dart';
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
import 'portal_stage.dart';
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

/// True while the tour is up: the working screen does not scroll under it.
///
/// The tour measures its target every frame, so a frame cannot lag behind a scroll — but a page the
/// owner scrolls by accident still moves the control out from under the card he is reading. With
/// the list frozen, nothing moves unless the tour moves it.
final tourScrollLocked = ValueNotifier<bool>(false);

class HeroDashboard extends ConsumerStatefulWidget {
  const HeroDashboard({super.key, this.space = false});

  final bool space;

  @override
  ConsumerState<HeroDashboard> createState() => _HeroDashboardState();
}

class _HeroDashboardState extends ConsumerState<HeroDashboard>
    with PortalVisualGateAware<HeroDashboard> {
  late final OutboundIpProbe _probe;

  /// Header buttons remain independent of the screen-edge wires.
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
    ref.listen(patchClashConfigProvider.select((config) => config.mode), (
      _,
      _,
    ) {
      if (!portalGateOpen) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeShowTutorial();
      });
    });
    // A subscription whose engine file reads as corrupt (a half-written download, or a panel
    // that answered an error page) is not shown a dead switch: it is updated once, and if the
    // update fails the profile is removed — which drops the owner on the add-subscription screen.
    ref.listen(engineFormatStatusProvider, (previous, next) {
      if (!portalGateOpen) return;
      if (next.value?.status != EngineFormatStatus.parseFailed) return;
      _recoverBrokenProfile();
    });
    final body = _buildBody(context);
    if (!widget.space) return body;
    return PortalSpaceScope(
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // Cover the status bar above the dashboard's SafeArea as well.
        sized: false,
        value: const SystemUiOverlayStyle(
          statusBarBrightness: Brightness.dark,
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
        child: Theme(
          data: watchAppTheme(ref, Brightness.dark, spaceDashboard: true),
          child: Material(
            color: PortalPalette.page,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -.2),
                  radius: 1.15,
                  colors: [Color(0xff290961), PortalPalette.page],
                ),
              ),
              child: body,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, Mode mode, Profile? profile) {
    final space = widget.space;
    final settings = IconButton(
      key: _settingsKey,
      tooltip: context.appLocalizations.tools,
      // Desktop shortcuts reuse their tab; phones keep route history.
      onPressed: () => openRootDestination(
        context,
        ref,
        PageLabel.tools,
        (_) => const ToolsView(),
      ),
      icon: GlyphIcon(
        AppGlyphs.settings,
        size: 22,
        color: space ? Colors.white : null,
      ),
    );
    final apps = KeyedSubtree(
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
        icon: GlyphIcon(
          AppGlyphs.appsList,
          size: 22,
          color: space ? Colors.white : null,
        ),
      ),
    );
    final connections = _DirectHubButton(
      connectionsKey: _connectionsKey,
      onPressed: () => openRootDestination(
        context,
        ref,
        PageLabel.connections,
        (_) => const ConnectionFeedsView(),
      ),
      onDoubleTap: () =>
          ref.read(portalConnectionsBadgeProvider.notifier).toggle(),
    );
    final profiles = GestureDetector(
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
          backgroundColor: space ? PortalPalette.cyan : const Color(0xFF00F5A0),
          textColor: space ? PortalPalette.page : const Color(0xFF07110C),
          isLabelVisible: ref.watch(portalProfilesBadgeProvider),
          label: Text('${ref.watch(profilesProvider).length}'),
          child: GlyphIcon(
            AppGlyphs.profiles,
            size: 22,
            color: space ? Colors.white : null,
          ),
        ),
      ),
    );
    if (space) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            settings,
            apps,
            const Expanded(
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    PortalPalette.brand,
                    maxLines: 1,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w500,
                      letterSpacing: .25,
                    ),
                  ),
                ),
              ),
            ),
            connections,
            profiles,
          ],
        ),
      );
    }
    final headers = profile?.headers;
    return Stack(
      alignment: Alignment.center,
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: mode == Mode.global ? 112 : 96,
            right: mode == Mode.global ? 112 : 168,
          ),
          child: EmojiText(
            headers?.displayName ?? headers?.serviceName ?? PortalPalette.brand,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.title3.of(context, emphasized: true),
          ),
        ),
        Row(
          children: [
            SizedBox(
              width: 96,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [settings, apps],
              ),
            ),
            const Spacer(),
            if (mode != Mode.global) connections,
            profiles,
          ],
        ),
      ],
    );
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
      MediaQuery.paddingOf(context).top + (widget.space ? 14 : 8),
      _heroSide,
      16 + context.bottomInset,
    );
    final vertical = EdgeInsets.only(top: padding.top, bottom: padding.bottom);
    if (profile == null) {
      if (widget.space) {
        return SingleChildScrollView(
          padding: vertical,
          child: Column(
            children: [
              _buildHeader(context, mode, profile),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: _heroSide),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: heroMaxWidth),
                  child: const _EmptyHero(),
                ),
              ),
            ],
          ),
        );
      }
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
    final header = _buildHeader(context, mode, profile);
    final running =
        (widget.space || mode == Mode.rule) && ref.watch(isStartProvider);
    final networkOn = mode == Mode.rule && running;
    final engineGroups = networkOn
        ? ref.watch(groupsProvider)
        : const <Group>[];
    final subscriptionGroups = engineGroups.isNotEmpty
        ? engineGroups
        : (networkOn
              ? ref.watch(profilePortalGroupsProvider).value ?? const <Group>[]
              : const <Group>[]);
    final subscriptionNames = [
      for (final group in portalGroups(subscriptionGroups)) group.name,
    ];
    final clock = ref.read(portalFilterClockProvider);
    Widget gateway([Rect? gate]) {
      final connect = _ConnectButton(
        key: tutorialKeys[TutorialTarget.start],
        focusNode: _gatewayFocusNode,
        spaceSize: gate?.size,
      );
      if (!networkOn) {
        if (gate == null) return connect;
        return SizedBox(
          height: PortalCircuitLayout.spaceHeight,
          child: Center(child: connect),
        );
      }
      return PortalFilterCircuit(
        key: _circuitKey,
        subscriptionFilters: subscriptionNames,
        // One clock for every corner-row consumer: the circuit, the
        // header hub and the bus overlay all age against it.
        clock: clock,
        // The one on-demand seam: each card resolves its own
        // detail facts through the filter ledger's tooltip
        // contract. Connection hosts inside are display-only
        // private URLs and must never be logged anywhere.
        detailsLoader: (flow) async {
          final tooltip = await ref
              .read(portalFlowProvider.notifier)
              .tooltipFor(flow.name, subscriptionNames, target: flow.target);
          if (tooltip == null) return null;
          return PortalFilterDetails(
            name: tooltip.name,
            uploadBytesPerSecond: tooltip.uploadBytesPerSecond,
            downloadBytesPerSecond: tooltip.downloadBytesPerSecond,
            openConnections: tooltip.openConnections,
            fromSnapshot: tooltip.fromSnapshot,
            connections: [
              for (final connection in tooltip.connections)
                PortalConnectionDetails(
                  uploadBytesPerSecond: connection.uploadBytesPerSecond,
                  downloadBytesPerSecond: connection.downloadBytesPerSecond,
                  active: connection.active,
                  host: connection.host,
                ),
            ],
          );
        },
        child: connect,
      );
    }

    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.space) ...[gateway(), const SizedBox(height: 12)],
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
    // The overlay spans the body; each card connects to the nearest screen
    // border, never to the header controls.
    return PortalDirectBusOverlay(
      settingsKey: _settingsKey,
      appsKey: _appsKey,
      connectionsKey: _connectionsKey,
      subscriptionsKey: _subscriptionsKey,
      circuitKey: _circuitKey,
      subscriptionFilters: subscriptionNames,
      clock: clock,
      // Tapping anywhere blank clears only the visual filter focus; the
      // underlying group/server-list selection never moves. A tap that
      // lands on a corner card is not blank space and keeps the focus, so
      // the selected filter's icon never reappears in the portal centre.
      onBlankTapUp: (details) {
        if (!mounted || !portalGateOpen) return;
        final circuitBox =
            _circuitKey.currentContext?.findRenderObject() as RenderBox?;
        if (circuitBox != null && circuitBox.attached && circuitBox.hasSize) {
          final local = circuitBox.globalToLocal(details.globalPosition);
          final flows = ref
              .read(portalFlowProvider.notifier)
              .visible(subscriptionNames, clock());
          final layout = PortalCircuitLayout(
            width: circuitBox.size.width,
            space: widget.space,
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
          final width = constraints.maxWidth - padding.horizontal;
          final wide =
              (!widget.space ||
                  constraints.maxHeight - padding.vertical >= 680) &&
              getProfilesColumns(width, spacing: 16, minItemWidth: 320) > 1;
          final servers = PortalServerList(
            key: tutorialKeys[TutorialTarget.autoPingColumn],
            showFilterStrip: !wide,
          );
          if (widget.space) {
            return _spaceLayout(
              context,
              constraints: constraints,
              width: width,
              wide: wide,
              running: running,
              padding: vertical,
              physics: physics,
              gateway: gateway,
              header: header,
              controls: controls,
              servers: servers,
            );
          }
          if (wide) {
            // The connection, plan, mode and horizontal filter tiles remain fixed.
            // Only server rows have a vertical scroll position.
            // The header remains full-bleed; the card wires terminate at
            // the screen border below it.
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

  Widget _spaceLayout(
    BuildContext context, {
    required BoxConstraints constraints,
    required double width,
    required bool wide,
    required bool running,
    required EdgeInsets padding,
    required ScrollPhysics physics,
    required Widget Function(Rect) gateway,
    required Widget header,
    required Widget controls,
    required Widget servers,
  }) {
    final gate = PortalCircuitLayout(
      width: width,
      space: true,
      flows: const [],
    ).gateway;
    final headroom = wide ? 24.0 : 58.0;
    const inset = EdgeInsets.symmetric(horizontal: _heroSide);
    final stage = Stack(
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          // Avoid a list-sized raster layer for large subscriptions.
          height: headroom + gate.bottom + PortalStagePainter.floorDepth,
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: PortalStagePainter(
                  gate: gate.shift(Offset(_heroSide, headroom)),
                  lit: running,
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: inset,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: headroom),
              gateway(gate),
              SizedBox(height: wide ? 8 : 44),
              Center(
                child: InkWell(
                  canRequestFocus: false,
                  excludeFromSemantics: true,
                  onTap: () => _togglePortal(ref),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    child: Text(
                      running
                          ? context.appLocalizations.closePortal
                          : context.appLocalizations.openPortal,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
              controls,
              const SizedBox(height: 8),
              if (wide) ...[
                const PortalFilterStrip(),
                const SizedBox(height: 8),
              ],
              if (!wide) servers,
            ],
          ),
        ),
      ],
    );
    // Keep the controls pinned in tall desktop windows. Short windows
    // and phones scroll as a single page so no action is cut off.
    if (wide) {
      return Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // A full right stack plus a long announcement can be
            // taller than the window. Keep two server rows reachable
            // and let the controls scroll only if they exceed the cap.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight - padding.vertical - 88,
              ),
              child: SingleChildScrollView(
                primary: false,
                physics: tourScrollLocked.value
                    ? const NeverScrollableScrollPhysics()
                    : const ClampingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [header, stage],
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: inset,
                controller: heroScroll,
                physics: physics,
                child: servers,
              ),
            ),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      controller: heroScroll,
      physics: physics,
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [header, stage],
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
            if (PortalSpaceScope.of(context)) {
              final width = constraints.maxWidth;
              final side = (width * .52).clamp(120.0, 210.0);
              final gate = Rect.fromLTWH(
                (width - side) / 2,
                36,
                side,
                side * 1.12,
              );
              return CustomPaint(
                painter: PortalStagePainter(gate: gate, lit: false),
                child: Padding(
                  padding: EdgeInsets.only(top: gate.top, bottom: 12),
                  child: Center(
                    child: PortalGatewayCore(
                      isStart: false,
                      suspended: false,
                      runTime: null,
                      size: gate.width,
                      spaceHeight: gate.height,
                    ),
                  ),
                ),
              );
            }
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

void _togglePortal(WidgetRef ref, {bool held = false}) {
  final running = ref.read(isStartProvider);
  final now = DateTime.now().millisecondsSinceEpoch;
  if (running) {
    unawaited(AppHaptics.closed());
    portalClosedAtMs.value = now;
  } else {
    unawaited(AppHaptics.opened());
    portalOpenedAtMs.value = now;
    if (!held) TutorialBus.fire(TutorialEvent.started);
  }
  ref.read(commonActionProvider.notifier).toggleRunning();
}

class _ConnectButton extends ConsumerStatefulWidget {
  const _ConnectButton({super.key, required this.focusNode, this.spaceSize});

  final Size? spaceSize;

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
    _live = watch
        ? ref.watch(portalLiveProvider)
        : ref.read(portalLiveProvider);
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
    // The sky keeps its baseline intensity while the connection is idle.
    final intensity = live.connections == 0
        ? 0.0
        : (rate / (2 * 1024 * 1024)).clamp(0.08, 1.0);
    // The session's transferred bytes, straight from the core's own total
    // counters: they reset with every stop and every new session, and the
    // existing one-second runtime ticker refreshes them — no new timer.
    final sessionTraffic = _sessionTraffic;
    final sessionText =
        '↓ ${sessionTraffic.down.traffic.show}'
        ' · ↑ ${sessionTraffic.up.traffic.show}';
    final label = suspended
        ? appLocalizations.suspended
        : isStart
        ? appLocalizations.closePortal
        : appLocalizations.openPortal;
    final spaceSize = widget.spaceSize;
    final shape = spaceSize == null
        ? const CircleBorder()
        : const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(3)),
          );
    final gateway = PortalGatewayCore(
      size: spaceSize?.width ?? 168,
      spaceHeight: spaceSize?.height,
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
    );
    final button = Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: RisingHold(
          enabled: system.isAndroid,
          onHeld: () => _togglePortal(ref, held: true),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              focusNode: widget.focusNode,
              customBorder: shape,
              onTap: () => _togglePortal(ref),
              child: spaceSize == null
                  ? gateway
                  : RepaintBoundary(child: gateway),
            ),
          ),
        ),
      ),
    );
    return FocusRing(
      shape: shape,
      standsOff: true,
      child: spaceSize != null
          ? button
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                button,
                const SizedBox(height: 10),
                Text(
                  getTimeText(runTime),
                  style: AppTextStyle.headline
                      .of(context, emphasized: true)
                      .copyWith(
                        color: isStart ? Colors.white : const Color(0xFFADB4BD),
                      ),
                ),
              ],
            ),
    );
  }
}

/// The connections shortcut and its double-tap badge are independent of DIRECT.
class _DirectHubButton extends ConsumerStatefulWidget {
  const _DirectHubButton({
    required this.connectionsKey,
    required this.onPressed,
    required this.onDoubleTap,
  });

  final GlobalKey connectionsKey;
  final VoidCallback onPressed;
  final VoidCallback onDoubleTap;

  @override
  ConsumerState<_DirectHubButton> createState() => _DirectHubButtonState();
}

class _DirectHubButtonState extends ConsumerState<_DirectHubButton> {
  bool _hasSnapshot = false;
  bool _badgeVisible = false;
  int _requestCount = 0;

  /// Badge state freezes with the dashboard's visual gate.
  void _captureSnapshot({required bool watch}) {
    if (watch) {
      _badgeVisible = ref.watch(portalConnectionsBadgeProvider);
      _requestCount = ref.watch(requestsProvider).list.length;
    } else {
      _badgeVisible = ref.read(portalConnectionsBadgeProvider);
      _requestCount = ref.read(requestsProvider).list.length;
    }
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
    final space = PortalSpaceScope.of(context);
    return GestureDetector(
      onDoubleTap: widget.onDoubleTap,
      child: IconButton(
        key: widget.connectionsKey,
        tooltip: appLocalizations.connections,
        onPressed: widget.onPressed,
        icon: Badge(
          backgroundColor: space ? PortalPalette.cyan : const Color(0xFF00F5A0),
          textColor: space ? PortalPalette.page : const Color(0xFF07110C),
          isLabelVisible: _badgeVisible,
          label: Text('$_requestCount'),
          child: GlyphIcon(
            AppGlyphs.connections,
            size: 22,
            color: space ? Colors.white : null,
          ),
        ),
      ),
    );
  }
}
