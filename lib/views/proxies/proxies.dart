import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/proxies/common.dart';
import 'package:fl_clash/views/proxies/list.dart';
import 'package:fl_clash/views/tutorial/tutorial_bus.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'setting.dart';
import 'tab.dart';

/// Shared by the globe and the Portals toolbar. Keep the requested mode alive
/// until the destination mounts. A sidebar visit can bypass the globe, so
/// leaving the root destination must also reset the mode.
class PortalFilterMode extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(currentPageLabelProvider, (previous, _) {
      if (previous == PageLabel.proxies) state = false;
    });
    return false;
  }

  void setEditing(bool value) => state = value;
}

final portalFilterModeProvider = NotifierProvider<PortalFilterMode, bool>(
  PortalFilterMode.new,
);

class ProxiesView extends ConsumerStatefulWidget {
  const ProxiesView({super.key, this.picker = false});

  /// Leaves the bar only its search and delay test, for picking a proxy from a
  /// sheet.
  final bool picker;

  @override
  ConsumerState<ProxiesView> createState() => _ProxiesViewState();
}

class _ProxiesViewState extends ConsumerState<ProxiesView> {
  final GlobalKey<ProxiesTabViewState> _proxiesTabKey = GlobalKey();

  // The same instance on every build, so the bar changing with the current
  // group or its delay test leaves the page alone.
  late final _tabView = ProxiesTabView(key: _proxiesTabKey);
  bool _isTab = false;

  List<CommonPopupMenuItem> _buildMenuItems(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return [
      if (_isTab)
        CommonPopupMenuItem(
          glyph: AppGlyphs.locate,
          label: appLocalizations.scrollToSelected,
          onPressed: () => _proxiesTabKey.currentState?.scrollToGroupSelected(),
        ),
      CommonPopupMenuItem(
        glyph: AppGlyphs.sliders,
        label: appLocalizations.settings,
        onPressed: () {
          showSheet(
            context: context,
            builder: (_) {
              return CommonScaffold(
                body: const ProxiesSetting(),
                title: appLocalizations.settings,
              );
            },
          );
        },
      ),
    ];
  }

  IconButtonData? _buildPrimaryAction() {
    if (!_isTab) {
      return null;
    }
    final isDelayTesting = ref.watch(currentGroupDelayTestingProvider);
    return IconButtonData(
      glyph: AppGlyphs.bolt,
      onPressed: () {
        _proxiesTabKey.currentState?.delayTestCurrentGroup();
      },
      tooltip: context.appLocalizations.delayTest,
      isLoading: isDelayTesting,
    );
  }

  IconButtonData _buildFoldAllAction() {
    final allUnfolded = ref.watch(
      proxiesListStateProvider.select(
        (state) =>
            state.groups.isNotEmpty &&
            state.groups.every(
              (group) => state.currentUnfoldSet.contains(group.name),
            ),
      ),
    );
    final appLocalizations = context.appLocalizations;
    return IconButtonData(
      glyph: allUnfolded ? AppGlyphs.foldAll : AppGlyphs.unfoldAll,
      tooltip: allUnfolded
          ? appLocalizations.foldAllGroups
          : appLocalizations.unfoldAllGroups,
      onPressed: () => ref
          .read(proxiesActionProvider.notifier)
          .setShownGroupsUnfolded(!allUnfolded),
    );
  }

  void _onSearch(String value) {
    ref.read(queryProvider(QueryTag.proxies).notifier).value = value;
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      proxiesStyleSettingProvider.select(
        (state) => state.type == ProxiesType.tab,
      ),
      (prev, next) {
        if (prev != next) {
          setState(() {
            _isTab = next;
          });
        }
      },
      fireImmediately: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final proxiesType = ref.watch(
      proxiesStyleSettingProvider.select((state) => state.type),
    );
    final isLoading = ref.watch(loadingProvider(LoadingTag.proxies));
    final picker = widget.picker;
    final editing = !picker && ref.watch(portalFilterModeProvider);
    void toggleFilters() =>
        ref.read(portalFilterModeProvider.notifier).setEditing(!editing);
    final primaryAction = editing ? null : _buildPrimaryAction();
    final routing = !picker && !editing;
    final isTestingAll =
        routing &&
        ref.watch(
          delayTestingGroupsProvider.select((state) => state.isNotEmpty),
        );
    final appLocalizations = context.appLocalizations;
    // Retain all trailing slots so a second tap at the same coordinate
    // always reaches the eye. Folding and probing are routing actions.
    final fold = !picker && !_isTab ? _buildFoldAllAction() : null;
    final foldAllAction = editing ? fold?.copyWith(onPressed: null) : fold;
    final barActions = [
      if (!picker)
        IconButtonData(
          glyph: AppGlyphs.eye,
          isSelected: editing,
          tooltip: editing
              ? appLocalizations.proxies
              : appLocalizations.filtersTitle,
          onPressed: toggleFilters,
        ),
      if (!picker)
        IconButtonData(
          glyph: AppGlyphs.bolt,
          tooltip: appLocalizations.delayTestAll,
          isLoading: isTestingAll,
          onPressed: editing || isTestingAll
              ? null
              : () => ref
                    .read(proxiesActionProvider.notifier)
                    .delayTestAllGroups(),
        ),
    ];
    return ValueListenableBuilder<bool>(
      valueListenable: tutorialPortalsLessonActive,
      builder: (context, inLesson, _) => LiquidGlassScope(
        enabled: false,
        child: CommonScaffold(
          isLoading: isLoading,
          backAction: editing
              ? (inLesson ? tutorialScreenCloser : toggleFilters)
              : null,
          resizeToAvoidBottomInset: false,
          // During the Portals lesson, Back and the list remain usable. Toolbar
          // shortcuts cannot launch an unrelated route over the inline hint.
          primaryAction: picker && !inLesson ? primaryAction : null,
          groupActions: !picker && !inLesson,
          searchActions: inLesson ? const [] : [?primaryAction],
          iconActions: inLesson ? const [] : [...barActions, ?foldAllAction],
          menuItems: !picker && !inLesson ? _buildMenuItems(context) : const [],
          title: appLocalizations.proxies,
          searchState: inLesson || editing
              ? null
              : AppBarSearchState(onSearch: _onSearch),
          // Keep the content at the same element path while registering
          // transient Back handling alongside it, never around it.
          body: Stack(
            fit: StackFit.expand,
            children: [
              PortalFilterTransition(
                editing: editing,
                // The tour always uses the same real headers for both lessons.
                child: proxiesType == ProxiesType.tab && !inLesson
                    ? _tabView
                    : const ProxiesListView(),
              ),
              if (editing && !inLesson)
                BackLayerScope(
                  onBack: toggleFilters,
                  child: const SizedBox.shrink(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
