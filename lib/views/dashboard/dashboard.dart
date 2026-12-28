import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'edit.dart';
import 'hero.dart';
import 'layout.dart';
import 'portal_visual_focus.dart';
import 'style.dart';
import 'wide.dart';
import 'widget_registry.dart';
import 'widgets/core_status_button.dart';

class DashboardView extends ConsumerWidget {
  const DashboardView({super.key, this.platform});

  /// The host's platform when null.
  final SupportPlatform? platform;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(
      themeSettingProvider.select((state) => state.style),
    );
    // Import publishes profile metadata before the file-backed projections have
    // finished parsing. Do not mount either working dashboard with empty rows.
    // A failed/empty parse completes the futures too, so the normal empty/error
    // UI remains reachable; a slow parse has no arbitrary timeout.
    final profile = ref.watch(currentProfileProvider);
    if (profile != null) {
      final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
      final slots = ref.watch(portalProfileSlotsProvider);
      final xray = mode == Mode.global &&
          slots.simpleProfileId == profile.id &&
          slots.simpleProfileFormat == SimplePortalFormat.xray;
      final rows = xray
          ? ref.watch(xrayServersProvider)
          : ref.watch(profilePortalRowsProvider);
      final groups = mode == Mode.rule
          ? ref.watch(profilePortalGroupsProvider)
          : null;
      // Cold start primes these projections from the accepted on-disk
      // generation before showing the window. They already belong to this
      // profile and selection, so another asynchronous read need not hold up
      // the first frame or a later refresh.
      final savedRows = xray
          ? ref.watch(portalChildRowsProvider)[
              portalChildRowsKey(profile.id, slots)
            ]
          : mode == Mode.rule
          ? ref.watch(portalSavedRowsProvider)[
              '${profile.id}:${ref.watch(portalActiveGroupProvider)}'
            ]
          : null;
      final hasSavedRows = savedRows?.isNotEmpty ?? false;
      // Riverpod retries a failed future as AsyncLoading(error: ...). Once
      // the first attempt has answered with an error, reveal the normal empty
      // state instead of leaving the person on a spinner through retries.
      if (!hasSavedRows &&
          ((rows.isLoading && !rows.hasValue && !rows.hasError) ||
              (groups != null &&
                  groups.isLoading &&
                  !groups.hasValue &&
                  !groups.hasError))) {
        return Material(
          color: style == ThemeStyle.space
              ? PortalPalette.page
              : DashboardColors.of(context).page,
          child: const Center(child: CommonCircleLoading.page()),
        );
      }
    }
    if (style == ThemeStyle.original) {
      return _DashboardCards(platform: platform);
    }
    final space = style == ThemeStyle.space;
    return Material(
      color: space ? PortalPalette.page : DashboardColors.of(context).page,
      child: SafeArea(
        bottom: false,
        child: DashboardDensityScope(
          density: DashboardDensity.mobile,
          scale: math.max(1.0, MediaQuery.textScalerOf(context).scale(1)),
          child: HeroDashboard(space: space),
        ),
      ),
    );
  }
}

/// Also opened as a route from Tools, outside the home dashboard's gate.
class DiagnosticsView extends StatelessWidget {
  const DiagnosticsView({super.key});

  @override
  Widget build(BuildContext context) {
    // Release the cards' explicit probe watches when a sidebar page is kept
    // alive off screen. TickerMode alone cannot detach those watches.
    if (!PageActivityScope.isActiveOf(context)) return const SizedBox.shrink();
    return const PortalVisualFocusScope(
      child: _DashboardCards(diagnostics: true),
    );
  }
}

class _DashboardCards extends ConsumerStatefulWidget {
  const _DashboardCards({this.platform, this.diagnostics = false});

  final SupportPlatform? platform;
  final bool diagnostics;

  @override
  ConsumerState<_DashboardCards> createState() => _DashboardCardsState();
}

class _DashboardCardsState extends ConsumerState<_DashboardCards> {
  var _editing = false;

  /// Keep the wide home preset across resizes until the first edit is saved.
  List<DashboardWidget>? _widePreset;
  final _cardKeys = <DashboardWidget, GlobalKey>{};

  void _setEditing(bool value) => setState(() => _editing = value);

  GlobalKey _cardKeyOf(DashboardWidget widget) =>
      _cardKeys.putIfAbsent(widget, GlobalKey.new);

  @override
  Widget build(BuildContext context) {
    final platform = widget.platform ?? SupportPlatform.currentPlatform;
    final scale = math.max(1.0, MediaQuery.textScalerOf(context).scale(1));
    final editable = !ref.watch(widgetEditingDeniedProvider);
    final useHomePreset =
        !widget.diagnostics &&
        !ref.watch(
          appSettingProvider.select((state) => state.dashboardWidgetsChosen),
        );
    final saved = widget.diagnostics
        ? ref.watch(
            appSettingProvider.select((state) => state.diagnosticsWidgets),
          )
        : ref.watch(
            dashboardStateProvider.select((state) => state.dashboardWidgets),
          );
    final announcement =
        !widget.diagnostics && ref.watch(announcementProvider) != null;
    if (!editable) {
      _editing = false;
    }
    final editing = _editing;
    final gap = cardSpacingOf(context, ref.watch(viewModeProvider));
    final appLocalizations = context.appLocalizations;
    final title = widget.diagnostics
        ? appLocalizations.diagnostics
        : appLocalizations.dashboard;
    final editTitle = widget.diagnostics
        ? appLocalizations.editDiagnostics
        : appLocalizations.editDashboard;
    return CommonScaffold(
      backgroundColor: DashboardColors.of(context).page,
      title: editing ? editTitle : title,
      actions: [if (!editing) const CoreStatusButton()],
      confirmationAction: editing
          ? IconButtonData(
              glyph: AppGlyphs.check,
              tooltip: appLocalizations.done,
              onPressed: () => _setEditing(false),
            )
          : null,
      iconActions: [
        // On the original dashboard the gear is the way into Tools.
        if (!editing && !widget.diagnostics)
          IconButtonData(
            glyph: AppGlyphs.settings,
            tooltip: appLocalizations.tools,
            onPressed: () => openRootDestination(
              context,
              ref,
              PageLabel.tools,
              (_) => const ToolsView(),
            ),
          ),
        if (editable && !editing)
          IconButtonData(
            glyph: AppGlyphs.edit,
            tooltip: editTitle,
            onPressed: () => _setEditing(true),
          ),
      ],
      // The providers learn a resize a frame late, too late for the cards.
      body: LayoutBuilder(
        builder: (context, constraints) {
          final room = constraints.biggest / scale;
          // A phone turned on its side is still a phone: the shorter side of the *layout*
          // grows in landscape, which is what used to fool this into the wide layout. The
          // density is decided by the physical shorter side instead, so the stacked cards
          // stay stacked and fill the wide window — and a tablet or a desktop window, whose
          // shorter side is already large, gets the columns it has room for.
          // `MediaQuery.size` is already in logical points — dividing by the device pixel
          // ratio again turned a phone's 389 pt into 250 and nothing was ever wide.
          final view = MediaQuery.sizeOf(context);
          final shortestSide = math.min(view.width, view.height);
          final layout = DashboardDensity.of(room, shortest: shortestSide);
          if (!useHomePreset) {
            _widePreset = null;
          } else if (!editing) {
            _widePreset = layout.isDesktop
                ? wideDashboardWidgetsOf(platform)
                : null;
          }
          final cards = withFixedCards([
            for (final card in _widePreset ?? saved)
              if (card.platforms.contains(platform)) card,
          ], announcement: announcement);
          if (layout.isDesktop && !editing) {
            return DashboardDensityScope(
              density: layout,
              scale: scale,
              child: WideDashboard(
                cards: cards,
                columns: dashboardColumnsOf(room.width),
                gap: gap,
              ),
            );
          }
          return DashboardDensityScope(
            density: DashboardDensity.mobile,
            scale: scale,
            child: _MobileDashboard(
              platform: platform,
              cards: cards,
              gap: gap,
              editing: editing,
              diagnostics: widget.diagnostics,
              cardKeyOf: _cardKeyOf,
              onDone: () => _setEditing(false),
            ),
          );
        },
      ),
    );
  }
}

class _MobileDashboard extends StatelessWidget {
  const _MobileDashboard({
    required this.platform,
    required this.cards,
    required this.gap,
    required this.editing,
    required this.diagnostics,
    required this.cardKeyOf,
    required this.onDone,
  });

  final SupportPlatform platform;
  final List<DashboardWidget> cards;
  final double gap;
  final bool editing;
  final bool diagnostics;
  final GlobalKey Function(DashboardWidget widget) cardKeyOf;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + 4;
    final bottom = 16 + context.bottomInset;
    return CustomScrollView(
      // A viewport per card lays them all out and holds the scroll end still.
      scrollCacheExtent: editing
          ? ScrollCacheExtent.viewport(DashboardWidget.values.length.toDouble())
          : null,
      slivers: [
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final side = dashboardMobileSideOf(constraints.crossAxisExtent);
            if (editing) {
              return DashboardEditor(
                platform: platform,
                widgets: cards,
                diagnostics: diagnostics,
                cardKeyOf: cardKeyOf,
                padding: EdgeInsets.fromLTRB(side, top, side, bottom),
                gap: gap,
                onDone: onDone,
              );
            }
            return SliverPadding(
              padding: EdgeInsets.fromLTRB(side, top, side, bottom),
              // A lazy list estimates the cards it has not laid out from the
              // ones it has; cards this uneven move the scroll end as it goes.
              sliver: SliverToBoxAdapter(
                child: Column(
                  spacing: gap,
                  children: [
                    for (final widget in cards)
                      RepaintBoundary(
                        key: cardKeyOf(widget),
                        child: widget.card,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
