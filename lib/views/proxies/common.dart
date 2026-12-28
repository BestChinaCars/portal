import 'dart:math';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/tutorial/tutorial_bus.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

const proxyGridSpacing = 8.0;

double get listHeaderHeight {
  final measure = globalState.measure;
  return 20 +
      measure.textHeight(AppTextStyle.callout) +
      2 +
      measure.textHeight(AppTextStyle.caption1) +
      2;
}

// A local MediaQuery (including accessibility or the tour) can request a
// larger, nonlinear scale than the app-wide Measure used for cached offsets.
double groupHeaderHeightOf(BuildContext context, [double compact = 0]) {
  final scaler = MediaQuery.textScalerOf(context);
  double line(AppTextStyle style) =>
      (scaler.scale(style.size) * style.leading / style.size).ceilToDouble();
  final lines = line(AppTextStyle.callout) + line(AppTextStyle.caption1);
  return max(listHeaderHeight, 24 + lines) - 8 * compact;
}

double getItemHeight(ProxyCardType proxyCardType) {
  final measure = globalState.measure;
  final baseHeight =
      16 +
      measure.textHeight(AppTextStyle.subheadline) * 2 +
      measure.textHeight(AppTextStyle.footnote) +
      8 +
      4;
  return switch (proxyCardType) {
    ProxyCardType.loose =>
      baseHeight + measure.textHeight(AppTextStyle.caption2) + 6,
    ProxyCardType.standard => baseHeight,
    ProxyCardType.compact =>
      baseHeight - measure.textHeight(AppTextStyle.subheadline),
    ProxyCardType.oneline => 20 + measure.textHeight(AppTextStyle.subheadline),
  };
}

double getRowExtent(ProxyCardType proxyCardType) =>
    getItemHeight(proxyCardType) + proxyGridSpacing;

class GroupOffsets {
  const GroupOffsets(this.groups, this.offsets);

  final List<Group> groups;
  final List<double> offsets;

  double offsetOf(String groupName) {
    final index = groups.indexWhere((group) => group.name == groupName);
    if (index < 0 || index >= offsets.length) {
      return 0;
    }
    return offsets[index];
  }
}

double? selectedRowOffset({
  required List<Proxy> proxies,
  required String? selectedProxyName,
  required int columns,
  required double rowExtent,
}) {
  final index = proxies.indexWhere((proxy) => proxy.name == selectedProxyName);
  if (index < 0) {
    return null;
  }
  return (index ~/ columns) * rowExtent;
}

void animateScrollTo(ScrollController controller, double offset) {
  if (!controller.hasClients) {
    return;
  }
  final position = controller.position;
  controller.animateTo(
    offset.clamp(position.minScrollExtent, position.maxScrollExtent),
    duration: const Duration(milliseconds: 300),
    curve: Curves.easeOutCubic,
  );
}

/// Keep a tapped header within the unobscured viewport when it unfolds.
void revealGroupHeader(
  BuildContext context,
  ScrollController controller, {
  required double topPadding,
  required double offset,
}) {
  final position = controller.position;
  final height = max(position.viewportDimension - topPadding, 0.0);
  final start = position.pixels;
  final end = start + height;
  final bottom = offset + groupHeaderHeightOf(context);
  if (offset >= start && bottom <= end) return;
  final alignTop =
      bottom <= start ||
      (offset < end && (start - offset).abs() >= (bottom - end).abs());
  final target = alignTop ? offset : bottom - height + 24;
  controller.jumpTo(
    target.clamp(position.minScrollExtent, position.maxScrollExtent),
  );
}

/// One reversible clock for the whole viewport. Hidden groups rejoin their
/// original slots at zero extent and leave the tree only at the end of exit.
class PortalFilterTransition extends ConsumerWidget {
  const PortalFilterTransition({
    super.key,
    required this.editing,
    required this.child,
  });

  final bool editing;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filters = ref.watch(portalFiltersProvider);
    final source = ref.watch(currentGroupsStateProvider).value;
    final groups = portalVisibleGroups(source, const {}, filters.order);
    final target = editing ? 1.0 : 0.0;
    final duration = context.motionDuration(UnfoldEntryTransition.duration);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: target),
      duration: duration,
      curve: Curves.easeInOutCubic,
      builder: (context, value, child) => InlineFilters(
        editing: editing,
        progress: duration == Duration.zero ? target : value,
        groups: groups,
        hidden: filters.hidden,
        child: child!,
      ),
      child: child,
    );
  }
}

class InlineFilters extends InheritedWidget {
  const InlineFilters({
    super.key,
    required this.editing,
    required this.progress,
    required this.groups,
    required this.hidden,
    required super.child,
  });

  final bool editing;
  final double progress;
  final List<Group> groups;
  final Set<String> hidden;

  static InlineFilters? of(BuildContext context) {
    final filters = context.dependOnInheritedWidgetOfExactType<InlineFilters>();
    return filters != null && (filters.editing || filters.progress > 0)
        ? filters
        : null;
  }

  /// Don't redistribute later cards to other columns when a slot collapses.
  /// Use the same column map to lay out slivers and to scroll to a group.
  static Map<String, int> columns(
    BuildContext context,
    List<Group> groups,
    int count,
  ) {
    if (count == 1) return const {};
    final filters = context.dependOnInheritedWidgetOfExactType<InlineFilters>();
    final slots = filters != null && filters.hidden.isNotEmpty
        ? filters.groups
        : groups;
    return {for (final (i, group) in slots.indexed) group.name: i % count};
  }

  double extent(String name) => hidden.contains(name) ? progress : 1;

  @override
  bool updateShouldNotify(InlineFilters oldWidget) =>
      editing != oldWidget.editing ||
      progress != oldWidget.progress ||
      groups != oldWidget.groups ||
      hidden != oldWidget.hidden;
}

/// A pinned sliver header is not a box in a ReorderableList. Only the handle
/// starts a drag; a whole card (even in a different column) accepts the drop.
class FilterDragHandle extends StatefulWidget {
  const FilterDragHandle({super.key, required this.name});
  final String name;

  @override
  State<FilterDragHandle> createState() => _FilterDragHandleState();
}

class _FilterDragHandleState extends State<FilterDragHandle> {
  EdgeDraggingAutoScroller? _scroller;

  void _stop() {
    _scroller?.stopAutoScroll();
    _scroller = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Draggable<_FilterDrag>(
        data: _FilterDrag(widget.name),
        maxSimultaneousDrags: 1,
        onDragStarted: () {
          HapticFeedback.selectionClick();
          _scroller = EdgeDraggingAutoScroller(
            Scrollable.of(context),
            velocityScalar: 12,
          );
        },
        onDragUpdate: (details) => _scroller?.startAutoScrollIfNecessary(
          Rect.fromCenter(
            center: details.globalPosition,
            width: 80,
            height: 128,
          ),
        ),
        onDragEnd: (_) => _stop(),
        feedback: Material(
          color: context.colorScheme.surfaceContainerHigh,
          shape: AppShape.md,
          elevation: 3,
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.7,
            ),
            padding: const EdgeInsets.all(12),
            child: EmojiText(
              widget.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        child: const SizedBox(
          width: 40,
          height: kMinInteractiveDimension,
          child: Center(child: GlyphIcon(AppGlyphs.dragHandle, size: 20)),
        ),
      ),
    );
  }
}

class _FilterDrag {
  const _FilterDrag(this.name);
  final String name;
}

class FilterDropTarget extends ConsumerWidget {
  const FilterDropTarget({super.key, required this.name, required this.child});
  final String name;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filters = InlineFilters.of(context);
    return IgnorePointer(
      ignoring:
          filters != null && !filters.editing && filters.hidden.contains(name),
      child: DragTarget<_FilterDrag>(
        onWillAcceptWithDetails: (details) =>
            filters?.editing == true && details.data.name != name,
        onAcceptWithDetails: (details) {
          if (filters == null || !filters.editing) return;
          final order = [for (final group in filters.groups) group.name];
          final from = order.indexOf(details.data.name);
          final to = order.indexOf(name);
          if (from < 0 || to < 0) return;
          order.insert(to, order.removeAt(from));
          ref.read(portalFiltersProvider.notifier).reorder(order);
        },
        builder: (context, candidates, _) => DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: ShapeDecoration(
            shape: AppShape.all(AppCorner.xl.ap(context)).copyWith(
              side: candidates.isEmpty
                  ? BorderSide.none
                  : BorderSide(color: context.colorScheme.primary, width: 2),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Registers the real visibility switch with the tour's spotlight registry.
///
/// The key sits on the production [Switch], not on a painted copy, so the
/// cutout measures its live hitbox and a tap inside the hole flips the filter's
/// visibility through the same handler as ordinary use.
class PortalFilterSwitch extends ConsumerStatefulWidget {
  const PortalFilterSwitch({super.key, required this.name});

  final String name;

  @override
  ConsumerState<PortalFilterSwitch> createState() => _PortalFilterSwitchState();
}

class _PortalFilterSwitchState extends ConsumerState<PortalFilterSwitch> {
  final GlobalKey _key = GlobalKey(debugLabel: 'tutorial-filter-visibility');
  bool _registered = false;
  String? _registeredName;

  @override
  void initState() {
    super.initState();
    _syncRegistration();
  }

  @override
  void didUpdateWidget(PortalFilterSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRegistration();
  }

  void _syncRegistration() {
    final shouldRegister = widget.name.isNotEmpty;
    if (_registered && (!shouldRegister || _registeredName != widget.name)) {
      tutorialSpotlightRegistry.unregister(
        TutorialScreenTarget.filterVisibilitySwitch,
        _registeredName ?? widget.name,
        _key,
      );
      _registered = false;
      _registeredName = null;
    }
    if (shouldRegister && (!_registered || _registeredName != widget.name)) {
      tutorialSpotlightRegistry.register(
        TutorialScreenTarget.filterVisibilitySwitch,
        widget.name,
        _key,
      );
      _registered = true;
      _registeredName = widget.name;
    }
  }

  @override
  void dispose() {
    if (_registered) {
      tutorialSpotlightRegistry.unregister(
        TutorialScreenTarget.filterVisibilitySwitch,
        _registeredName ?? widget.name,
        _key,
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = !ref
        .watch(portalFiltersProvider)
        .hidden
        .contains(widget.name);
    return Semantics(
      label: '${context.appLocalizations.filtersTitle}: ${widget.name}',
      child: Switch(
        key: _key,
        value: visible,
        onChanged: (_) {
          TutorialBus.fire(TutorialEvent.filterToggled);
          ref.read(portalFiltersProvider.notifier).toggle(widget.name);
        },
      ),
    );
  }
}
