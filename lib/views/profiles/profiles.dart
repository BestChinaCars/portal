import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/widgets/profile_detail.dart'
    show showProfileDetailSheet;
import 'package:fl_clash/views/profiles/custom/custom.dart';
import 'package:fl_clash/views/profiles/extend/extend.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'add.dart';
import 'edit.dart';
import 'subscription_facts.dart';
import 'subscription_lights.dart';
import 'preview.dart';
import '../navigation.dart';

const _infoGap = 4.0;

/// Tall enough for the name and both facts, since every subscription row carries three
/// lines by design; a two-line height clipped the expiry.
double get _profileItemHeight {
  final measure = globalState.measure;
  return measure.textHeight(AppTextStyle.headline) +
      _infoGap +
      measure.textHeight(AppTextStyle.footnote) +
      _infoGap +
      measure.textHeight(AppTextStyle.footnote) +
      2 * listRowVerticalPadding;
}

class ProfilesView extends ConsumerStatefulWidget {
  const ProfilesView({
    super.key,
    this.picker = false,
    this.readHealth = readSubscriptionHealth,
    this.onApplyActiveProfile,
  });

  /// Clears the bar and opens at the top, for switching profiles from a sheet.
  final bool picker;

  /// The format lights' reader, injectable so a test can show them without files.
  final SubscriptionHealthReader readHealth;

  /// Test seam for the same forced apply used after leaving a changed profile.
  final Future<bool> Function()? onApplyActiveProfile;

  @override
  ConsumerState<ProfilesView> createState() => _ProfilesViewState();
}

class _ProfilesViewState extends ConsumerState<ProfilesView> {
  bool _isUpdating = false;
  bool _isApplying = false;
  bool _revertingFailedApply = false;
  late final Map<int, Profile> _openedProfiles;
  late PortalProfileSlots _openedSlots;
  late Map<int, int> _openedDocumentChanges;

  @override
  void initState() {
    super.initState();
    _openedProfiles = {
      for (final profile in ref.read(profilesProvider)) profile.id: profile,
    };
    _openedSlots = ref.read(portalProfileSlotsProvider);
    _openedDocumentChanges = ref.read(profileDocumentChangesProvider);
    // The database can finish loading after the page mounts. Its first row is
    // the baseline, not a user edit.
    ref.listenManual(profilesProvider, (_, next) {
      for (final profile in next) {
        _openedProfiles.putIfAbsent(profile.id, () => profile);
      }
    });
    // Sidebar/root switches replace the destination without popping a route.
    ref.listenManual(currentPageLabelProvider, (previous, next) {
      if (previous == PageLabel.profiles && next != PageLabel.profiles) {
        unawaited(_applyOnRootExit());
      } else if (next == PageLabel.profiles && previous != PageLabel.profiles) {
        if (_revertingFailedApply) {
          _revertingFailedApply = false;
        } else if (!_isApplying) {
          _resetBaseline();
        }
      }
    });
  }

  void _resetBaseline() {
    _openedProfiles
      ..clear()
      ..addEntries(ref.read(profilesProvider).map((p) => MapEntry(p.id, p)));
    _openedSlots = ref.read(portalProfileSlotsProvider);
    _openedDocumentChanges = ref.read(profileDocumentChangesProvider);
  }

  Future<void> _applyOnRootExit() async {
    if (_isApplying || !_needsApply()) return;
    setState(() => _isApplying = true);
    try {
      final applied = await globalState.safeRun(_applyActiveProfile);
      if (!mounted) return;
      if (applied == true) {
        _resetBaseline();
      } else if (ref.read(currentPageLabelProvider) != PageLabel.profiles) {
        _revertingFailedApply = true;
        ref.read(currentPageLabelProvider.notifier).toProfiles();
      }
    } finally {
      if (mounted) setState(() => _isApplying = false);
    }
  }

  bool _needsApply() {
    final activeId = ref.read(currentProfileIdProvider);
    if (activeId == null) return false;
    if (ref.read(profileDocumentChangesProvider)[activeId] !=
        _openedDocumentChanges[activeId]) {
      return true;
    }
    final opened = _openedProfiles[activeId];
    final current = ref.read(profilesProvider).getProfile(activeId);
    if (opened != null && opened != current) return true;
    final slots = ref.read(portalProfileSlotsProvider);
    final mode = ref.read(patchClashConfigProvider).mode;
    if (mode == Mode.rule) {
      return slots.networkProfileId != _openedSlots.networkProfileId &&
          (slots.networkProfileId == activeId ||
              _openedSlots.networkProfileId == activeId);
    }
    return (slots.simpleProfileId != _openedSlots.simpleProfileId ||
            slots.simpleProfileFormat != _openedSlots.simpleProfileFormat ||
            slots.simpleProfileVariantId !=
                _openedSlots.simpleProfileVariantId) &&
        (slots.simpleProfileId == activeId ||
            _openedSlots.simpleProfileId == activeId);
  }

  Future<bool> _applyActiveProfile() async {
    if (widget.onApplyActiveProfile case final apply?) return apply();
    final setup = ref.read(setupActionProvider.notifier);
    final simpleRunning =
        ref.read(patchClashConfigProvider).mode == Mode.global &&
        ref.read(isStartProvider);
    // The Simple child has its own live document; applying only Mihomo leaves
    // its previous revision running on the current tunnel. Do not leave after
    // a refused child reload while the old document still serves traffic.
    if (simpleRunning && !await setup.reapplyPortalDocument()) return false;
    return setup.applyProfile(force: true, silence: true);
  }

  Future<void> _leave() async {
    if (_isApplying) return;
    if (_needsApply()) {
      setState(() => _isApplying = true);
      try {
        final applied = await globalState.safeRun(_applyActiveProfile);
        if (applied != true || !mounted) return;
        _resetBaseline();
      } finally {
        if (mounted) setState(() => _isApplying = false);
      }
    }
    if (mounted) closeRootDestination(context, ref, PageLabel.profiles)();
  }

  Future<void> _updateProfiles(List<Profile> profiles) async {
    if (_isUpdating == true) {
      return;
    }
    _isUpdating = true;
    final appLocalizations = context.appLocalizations;
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final List<UpdatingMessage> messages = [];
    final updateProfiles = profiles.map<Future>((profile) async {
      if (profile.type != ProfileType.url) return;
      try {
        await profilesAction.updateProfile(profile, showLoading: true);
      } catch (e) {
        messages.add(
          UpdatingMessage(
            label: profile.realLabel,
            message: userFacingErrorMessage(e, appLocalizations),
          ),
        );
      }
    });
    await Future.wait(updateProfiles);
    dialogs.showFailures(messages);
    _isUpdating = false;
  }

  List<IconButtonData> _buildActions(List<Profile> profiles) {
    return profiles.isNotEmpty
        ? [
            IconButtonData(
              glyph: AppGlyphs.sync,
              onPressed: () {
                _updateProfiles(profiles);
              },
              tooltip: context.appLocalizations.update,
            ),
            IconButtonData(
              glyph: AppGlyphs.sort,
              onPressed: () {
                showSheet(
                  context: context,
                  builder: (_) {
                    return ReorderableProfilesSheet(profiles: profiles);
                  },
                );
              },
              tooltip: context.appLocalizations.profilesSort,
            ),
          ]
        : [];
  }

  @override
  Widget build(BuildContext context) {
    return Consumer(
      builder: (_, ref, _) {
        final appLocalizations = context.appLocalizations;
        final isLoading = ref.watch(loadingProvider(LoadingTag.profiles));
        final state = ref.watch(profilesStateProvider);
        final spacing = cardSpacingOf(context, ref.watch(viewModeProvider));
        final picker = widget.picker;
        ref.watch(portalProfileSlotsProvider);
        ref.watch(profileDocumentChangesProvider);
        ref.watch(patchClashConfigProvider.select((config) => config.mode));
        final interceptBack =
            _needsApply() || isRootDestination(ref, PageLabel.profiles);
        return CommonPopScope(
          onPop: interceptBack
              ? (_) async {
                  await _leave();
                  return false;
                }
              : null,
          child: CommonScaffold(
            isLoading: isLoading || _isApplying,
            backAction: interceptBack ? () => unawaited(_leave()) : null,
            title: appLocalizations.profiles,
            iconActions: picker ? const [] : _buildActions(state.profiles),
            actions: state.profiles.isEmpty || picker
                ? null
                : [
                    AddProfileMenu(
                      builder: (open) => IconButton(
                        tooltip: appLocalizations.addProfile,
                        onPressed: open,
                        icon: const GlyphIcon(AppGlyphs.addCircle),
                      ),
                    ),
                  ],
            body: NullStatusSwitcher(
              isEmpty: state.profiles.isEmpty,
              nullStatus: NullStatus(
                label: appLocalizations.nullTip(appLocalizations.profiles),
                description: appLocalizations.nullProfileDesc,
                illustration: NullStatusIllustration.profile,
                action: AddProfileMenu(
                  builder: (open) => TonalButton(
                    size: TonalButtonSize.bar,
                    glyph: AppGlyphs.addCircle,
                    label: appLocalizations.addProfile,
                    onPressed: open,
                  ),
                ),
              ),
              child: _ProfilesGrid(
                profiles: state.profiles,
                currentProfileId: state.currentProfileId,
                spacing: spacing,
                revealsSelected: !picker,
                readHealth: widget.readHealth,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ProfilesGrid extends ConsumerStatefulWidget {
  const _ProfilesGrid({
    required this.profiles,
    required this.currentProfileId,
    required this.spacing,
    required this.revealsSelected,
    required this.readHealth,
  });

  final List<Profile> profiles;
  final int? currentProfileId;
  final double spacing;
  final bool revealsSelected;
  final SubscriptionHealthReader readHealth;

  @override
  ConsumerState<_ProfilesGrid> createState() => _ProfilesGridState();
}

class _ProfilesGridState extends ConsumerState<_ProfilesGrid> {
  static const _horizontalPadding = 16.0;

  late final ScrollController _controller;
  final _selectedKey = GlobalKey();
  var _revealed = false;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_revealed ||
        !widget.revealsSelected ||
        !PageActivityScope.isActiveOf(context)) {
      return;
    }
    _revealed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealSelected());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  EdgeInsets get _padding => EdgeInsets.only(
    left: _horizontalPadding,
    right: _horizontalPadding,
    top: context.contentTopPadding,
    bottom: 16 + context.bottomInset,
  );

  void _revealSelected() {
    if (!mounted || !_controller.hasClients) {
      return;
    }
    final index = widget.profiles.indexWhere(
      (profile) => profile.id == widget.currentProfileId,
    );
    if (index == -1) {
      return;
    }
    _reveal(index);
  }

  /// Scrolls until [index] is laid out, then aligns it to the viewport with its
  /// real box — URL cards are taller than [_profileItemHeight], so the fixed
  /// three-line estimate left them off-screen.
  void _reveal(int index) {
    if (!mounted || !_controller.hasClients) {
      return;
    }
    final itemContext = _selectedKey.currentContext;
    if (itemContext != null && itemContext.mounted) {
      _alignSelected(itemContext);
      return;
    }
    // Not laid out yet: jump toward the card's estimated slot and retry after
    // the next frame. Advancing a full viewport at a time guarantees progress
    // until the card builds, whatever its real height.
    final position = _controller.position;
    final estimate = _profileItemHeight + widget.spacing;
    final target = math
        .max(index * estimate, position.pixels + position.viewportDimension)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target > position.pixels) {
      _controller.jumpTo(target);
    } else {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(index));
  }

  /// Centers [itemContext]'s box in the viewport unless it already fits.
  void _alignSelected(BuildContext itemContext) {
    final box = itemContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      return;
    }
    final position = _controller.position;
    final viewport = RenderAbstractViewport.of(box);
    final atTop = viewport.getOffsetToReveal(box, 0).offset;
    final atBottom = viewport.getOffsetToReveal(box, 1).offset;
    if (position.pixels >= atBottom && position.pixels <= atTop) {
      return;
    }
    _controller.jumpTo(
      viewport
          .getOffsetToReveal(box, 0.5)
          .offset
          .clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profiles = widget.profiles;
    // Measure the viewport, but let the column grow naturally when its
    // tickets exceed it. No intrinsic pass (cards contain LayoutBuilders).
    // Preserve lazy construction for a long list; short lists need their real
    // content height to position the tickets against the bottom inset.
    if (profiles.length > 8) {
      return ListView.separated(
        key: profilesStoreKey,
        controller: _controller,
        padding: _padding,
        itemCount: profiles.length,
        separatorBuilder: (_, _) => SizedBox(height: widget.spacing),
        itemBuilder: (context, index) => ProfileItem(
          key: profiles[index].id == widget.currentProfileId
              ? _selectedKey
              : ValueKey(profiles[index].id),
          profile: profiles[index],
          groupValue: widget.currentProfileId,
          readHealth: widget.readHealth,
          onChanged: (profileId) =>
              ref.read(currentProfileIdProvider.notifier).value = profileId,
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, viewport) => SingleChildScrollView(
        key: profilesStoreKey,
        controller: _controller,
        padding: _padding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(0, viewport.maxHeight - _padding.vertical),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              for (var index = 0; index < profiles.length; index++) ...[
                if (index != 0) SizedBox(height: widget.spacing),
                ProfileItem(
                  key: profiles[index].id == widget.currentProfileId
                      ? _selectedKey
                      : ValueKey(profiles[index].id),
                  profile: profiles[index],
                  groupValue: widget.currentProfileId,
                  readHealth: widget.readHealth,
                  onChanged: (profileId) {
                    ref.read(currentProfileIdProvider.notifier).value =
                        profileId;
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ProfileItem extends ConsumerStatefulWidget {
  final Profile profile;
  final int? groupValue;
  final void Function(int? value) onChanged;
  final SubscriptionHealthReader readHealth;

  const ProfileItem({
    super.key,
    required this.profile,
    required this.groupValue,
    required this.onChanged,
    this.readHealth = readSubscriptionHealth,
  });

  @override
  ConsumerState<ProfileItem> createState() => _ProfileItemState();
}

class _ProfileItemState extends ConsumerState<ProfileItem> {
  Profile get profile => widget.profile;
  int? get groupValue => widget.groupValue;
  SubscriptionHealthReader get readHealth => widget.readHealth;
  void onChanged(int? id) => widget.onChanged(id);

  bool _qrVisible = false;
  bool _editMode = false;
  final _actions = OverlayPortalController();

  void _closeEdit() {
    _actions.hide();
    setState(() => _editMode = false);
  }

  void _toggleEdit() {
    if (_editMode) return _closeEdit();
    setState(() => _editMode = true);
    _actions.show();
  }

  @override
  void didUpdateWidget(ProfileItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.id != profile.id ||
        oldWidget.profile.url != profile.url) {
      _qrVisible = false;
      _editMode = false;
      if (_actions.isShowing) _actions.hide();
    }
  }

  Future<void> _handleDeleteProfile(BuildContext context, WidgetRef ref) async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final appLocalizations = context.appLocalizations;
    final users = await profilesAction.providerUsers(profile);
    final res = await dialogs.showMessage(
      title: appLocalizations.tip,
      message: TextSpan(
        text: users.isEmpty
            ? appLocalizations.deleteTip(appLocalizations.profile)
            : appLocalizations.providerInUse(
                profile.realLabel,
                users.map((item) => item.realLabel).join(', '),
              ),
      ),
      destructive: true,
      confirmText: appLocalizations.delete,
    );
    if (res != true) {
      return;
    }
    await profilesAction.deleteProfile(profile.id);
  }

  Future<void> _handlePreview(BuildContext context) async {
    unawaited(
      BaseNavigator.push<String>(context, PreviewProfileView(profile: profile)),
    );
  }

  Future updateProfile(WidgetRef ref) async {
    if (profile.type != ProfileType.url) return;
    await globalState.loadingRun(() async {
      await ref
          .read(profilesActionProvider.notifier)
          .updateProfile(profile, showLoading: true);
    }, tag: LoadingTag.profiles);
  }

  void _handleShowEditExtendPage(BuildContext context) {
    showExtend(
      context,
      builder: (context) => EditProfileView(profile: profile),
    );
  }

  SubscriptionInfo? get _subscriptionInfo =>
      profile.type == ProfileType.url ? profile.subscriptionInfo : null;

  /// Three lines, always the same three: what it is, how much is used, until when.
  /// A panel that sends no numbers still gets the shape — with dashes, never a missing line.
  List<String> _subtitle(BuildContext context) {
    if (_subscriptionInfo == null) {
      final appLocalizations = context.appLocalizations;
      return [
        switch (profile.type) {
          ProfileType.url => appLocalizations.profileTypeSubscription,
          ProfileType.file => appLocalizations.profileTypeFile,
          ProfileType.custom => appLocalizations.profileTypeCustom,
        },
      ];
    }
    final facts = SubscriptionFacts.of(profile);
    final l10n = context.appLocalizations;
    return [l10n.trafficLine(facts.traffic), l10n.expiresLine(facts.expiry)];
  }

  /// ✅ while the plan is alive, ❌ once it is not, ⏳ when the panel gave no date.
  String _statusMark() => SubscriptionFacts.of(profile).mark;

  Widget _buildTrailing(
    BuildContext context, {
    required bool isUpdating,
    bool compact = true,
  }) {
    return AnimatedSwitcher(
      duration: context.motionDuration(commonDuration),
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: AlignmentDirectional.centerEnd,
        children: [...previousChildren, ?currentChild],
      ),
      child: isUpdating
          ? const CommonCircleLoading(key: ValueKey('updating'), size: 24)
          : LastUpdateTimeText(
              key: const ValueKey('lastUpdate'),
              lastUpdateDate: profile.lastUpdateDate,
              style: AppTextStyle.footnote.of(context).toLighter,
              compact: compact,
            ),
    );
  }

  Future<void> _handleCopyLink(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: profile.url));
    if (context.mounted) {
      context.showNotifier(
        context.appLocalizations.copySuccess,
        level: MessageLevel.success,
      );
    }
  }

  Future<void> _handleExportFile(BuildContext context) async {
    final appLocalizations = context.appLocalizations;
    final res = await globalState.safeRun<bool>(() async {
      final mFile = await profile.file;
      final value = await picker.saveFile(
        profile.exportFileName,
        mFile.readAsBytesSync(),
      );
      if (value == null) return false;
      return true;
    }, title: appLocalizations.tip);
    if (res == true && context.mounted) {
      context.showNotifier(
        appLocalizations.exportSuccess,
        level: MessageLevel.success,
      );
    }
  }

  void _handlePushGenProfilePage(BuildContext context, int id) {
    BaseNavigator.push(context, ExtendView(profileId: id));
  }

  void _handlePushCustomProfilePage(BuildContext context, int id) {
    BaseNavigator.push(context, CustomProfileView(profileId: id));
  }

  void _handleEdit(BuildContext context) {
    if (profile.type == ProfileType.custom) {
      _handlePushCustomProfilePage(context, profile.id);
    } else {
      _handleShowEditExtendPage(context);
    }
  }

  List<CommonPopupMenuItem> _menuItems(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final isUrl = profile.type == ProfileType.url;
    final isCustom = profile.type == ProfileType.custom;
    return [
      if (!isUrl)
        CommonPopupMenuItem(
          glyph: AppGlyphs.edit,
          label: appLocalizations.edit,
          onPressed: () => _handleEdit(context),
        ),
      if (isCustom) ...[
        CommonPopupMenuItem(
          glyph: AppGlyphs.textShort,
          label: appLocalizations.rename,
          onPressed: () {
            renameProfile(context, ref, profile);
          },
        ),
        CommonPopupMenuItem(
          glyph: AppGlyphs.eye,
          label: appLocalizations.runtimeConfig,
          onPressed: () {
            _handlePreview(context);
          },
        ),
      ] else
        CommonPopupMenuItem(
          glyph: AppGlyphs.puzzle,
          label: appLocalizations.extend,
          onPressed: () {
            _handlePushGenProfilePage(context, profile.id);
          },
        ),
      if (isUrl)
        CommonPopupMenuItem(
          glyph: AppGlyphs.sync,
          label: appLocalizations.sync,
          onPressed: () {
            updateProfile(ref);
          },
        ),
      if (profile.id == groupValue)
        CommonPopupMenuItem(
          glyph: AppGlyphs.info,
          label: appLocalizations.profileDetails,
          onPressed: () => showProfileDetailSheet(context),
        ),
      if (!isCustom)
        CommonPopupMenuItem(
          glyph: AppGlyphs.moreCircle,
          label: appLocalizations.more,
          subItems: [
            CommonPopupMenuItem(
              glyph: AppGlyphs.eye,
              label: appLocalizations.runtimeConfig,
              onPressed: () {
                _handlePreview(context);
              },
            ),
            // URL credentials are shared only through the card's explicit QR
            // button; files and custom profiles retain their existing exports.
            if (!isUrl) ...[
              CommonPopupMenuItem(
                glyph: AppGlyphs.copy,
                label: appLocalizations.copyLink,
                onPressed: () {
                  _handleCopyLink(context);
                },
              ),
              CommonPopupMenuItem(
                glyph: AppGlyphs.export,
                label: appLocalizations.exportFile,
                onPressed: () {
                  _handleExportFile(context);
                },
              ),
            ],
          ],
        ),
      if (!isUrl)
        CommonPopupMenuItem(
          danger: true,
          glyph: AppGlyphs.delete,
          label: appLocalizations.delete,
          onPressed: () {
            _handleDeleteProfile(context, ref);
          },
        ),
    ];
  }

  void _showTicketDetails(BuildContext context) {
    if (groupValue == profile.id) {
      showProfileDetailSheet(context);
      return;
    }
    final l10n = context.appLocalizations;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(profile.headers.displayName ?? profile.realLabel),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in _subtitle(dialogContext)) Text(line),
            if (profile.lastUpdateDate case final date?)
              Text(
                '${l10n.lastUpdated}: '
                '${MaterialLocalizations.of(dialogContext).formatMediumDate(date.toLocal())} '
                '${TimeOfDay.fromDateTime(date.toLocal()).format(dialogContext)}',
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.confirm),
          ),
        ],
      ),
    );
  }

  Widget _ticketMenu(BuildContext context, bool isUpdating, double width) {
    final compact = width < 152;
    final l10n = context.appLocalizations;
    Widget action(
      String name,
      Glyph glyph,
      String label,
      VoidCallback callback,
    ) => TextButton(
      key: Key('profile-$name-${profile.id}'),
      onPressed: isUpdating
          ? null
          : () {
              _closeEdit();
              callback();
            },
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 4 : 10,
          vertical: 8,
        ),
        shape: AppShape.md,
        textStyle: AppTextStyle.footnote.of(context, emphasized: true),
        foregroundColor: name == 'delete' ? context.colorScheme.error : null,
        alignment: AlignmentDirectional.centerStart,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(glyph, size: 18),
          SizedBox(width: compact ? 4 : 8),
          Flexible(child: Text(label, softWrap: true)),
        ],
      ),
    );

    final glass = LiquidGlassScope.of(context);
    final surface = Material(
      color: glass
          ? Colors.transparent
          : context.colorScheme.surfaceContainerHigh,
      shape: AppShape.md,
      clipBehavior: Clip.antiAlias,
      elevation: glass ? 0 : 6,
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            action(
              'details',
              AppGlyphs.info,
              l10n.profileDetails,
              () => _showTicketDetails(context),
            ),
            action(
              'extend',
              AppGlyphs.puzzle,
              l10n.extend,
              () => _handlePushGenProfilePage(context, profile.id),
            ),
            action(
              'delete',
              AppGlyphs.delete,
              l10n.delete,
              () => _handleDeleteProfile(context, ref),
            ),
            action(
              'edit',
              AppGlyphs.edit,
              l10n.edit,
              () => _handleEdit(context),
            ),
          ],
        ),
      ),
    );
    return glass
        ? LiquidGlass(
            style: LiquidGlassStyle.menu(context.colorScheme),
            borderRadius: AppRadius.md,
            child: surface,
          )
        : surface;
  }

  Widget _ticketGear(BuildContext context, bool isUpdating, double menuWidth) {
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _actions,
      overlayChildBuilder: (overlayContext, info) {
        final gear = MatrixUtils.transformRect(
          info.childPaintTransform,
          Offset.zero & info.childSize,
        );
        final insets = MediaQuery.paddingOf(overlayContext);
        final below = info.overlaySize.height - insets.bottom - gear.bottom;
        // A partly scrolled-off ticket may not have even one reachable row
        // below the gear. Otherwise always drop down, scrolling inside the menu.
        final above = below < 48 && gear.top - insets.top > below;
        final space = above ? gear.top - insets.top : below;
        return Positioned(
          top: above ? null : gear.bottom,
          bottom: above ? info.overlaySize.height - gear.top : null,
          right: info.overlaySize.width - gear.right,
          width: menuWidth,
          child: TapRegion(
            groupId: _actions,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: math.max(0, space)),
              child: ClipRect(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 1, end: 0),
                  curve: Curves.easeOutCubic,
                  duration: context.motionDuration(commonDuration),
                  builder: (context, offset, child) => FractionalTranslation(
                    translation: Offset(0, above ? offset : -offset),
                    child: child,
                  ),
                  child: _ticketMenu(context, isUpdating, menuWidth),
                ),
              ),
            ),
          ),
        );
      },
      child: IconButton(
        key: Key('profile-settings-${profile.id}'),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        tooltip: context.appLocalizations.settings,
        isSelected: _editMode,
        style: _editMode
            ? IconButton.styleFrom(
                backgroundColor: context.colorScheme.primaryContainer,
              )
            : null,
        onPressed: isUpdating ? null : _toggleEdit,
        icon: const GlyphIcon(AppGlyphs.settings, size: 18),
      ),
    );
  }

  Widget _ticket(
    BuildContext context,
    WidgetRef ref,
    bool isUpdating,
    bool refreshFailed,
  ) {
    final l10n = context.appLocalizations;
    final title = _ProfileCardTitle(
      profile: profile,
      statusMark: _statusMark(),
      lines: _subtitle(context),
      refreshFailed: refreshFailed,
    );
    Widget tools(double menuWidth) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: Key('profile-refresh-${profile.id}'),
          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          tooltip: l10n.sync,
          onPressed: isUpdating ? null : () => updateProfile(ref),
          icon: const GlyphIcon(AppGlyphs.sync, size: 18),
        ),
        _ticketGear(context, isUpdating, menuWidth),
      ],
    );
    // Dismiss the popup without leaving edit mode when inspecting or
    // restoring a format. The leading restore icons remain uncovered.
    final formats = Listener(
      onPointerDown: _editMode ? (_) => _actions.hide() : null,
      child: SubscriptionFormatsLights(
        profile: profile,
        readHealth: readHealth,
        ticketMode: true,
        editMode: _editMode,
      ),
    );
    final updated = _buildTrailing(context, isUpdating: isUpdating);
    return Padding(
      key: Key(profile.id.toString()),
      padding: const EdgeInsets.all(10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          // Give the stub a square of its own. On phones the assignment rows
          // use the full ticket width, rather than wrapping beside the QR.
          const gap = 16.0;
          const toolsWidth = 2 * kMinInteractiveDimension;
          final side = math.min(
            width - toolsWidth - gap,
            (width * .42).clamp(128.0, 184.0),
          );
          final bodyWidth = width - side - gap;
          // Let the menu use the gutter, but leave the QR and eye clear.
          final controls = tools(math.min(200, width - side - 4));
          final wide = bodyWidth >= 320 * scale;
          final stackTitle = bodyWidth < 120 * scale;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _qrStub(context, side, isUpdating),
                  const SizedBox(width: gap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (wide)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: title),
                              controls,
                            ],
                          )
                        else ...[
                          Align(
                            alignment: Alignment.centerRight,
                            child: controls,
                          ),
                          if (!stackTitle) title,
                        ],
                        if (wide) formats,
                        if (!stackTitle) updated,
                      ],
                    ),
                  ),
                ],
              ),
              if (stackTitle) ...[title, updated],
              if (!wide) formats,
            ],
          );
        },
      ),
    );
  }

  Widget _qrStub(BuildContext context, double side, bool isUpdating) {
    final l10n = context.appLocalizations;
    final colors = context.colorScheme;
    // Never generate the credential for the placeholder, or let the QR's
    // raw data replace the accessible toggle label.
    return InkWell(
      key: Key('profile-qr-${profile.id}'),
      onTap: isUpdating
          ? null
          : () => setState(() {
              _qrVisible = !_qrVisible && QrCodeView.fits(profile.url);
            }),
      borderRadius: AppRadius.md,
      child: Semantics(
        button: true,
        enabled: !isUpdating,
        label: '${_qrVisible ? l10n.close : l10n.show} ${l10n.qrcode}',
        child: ExcludeSemantics(
          child: DecoratedBox(
            decoration: ShapeDecoration(
              shape: AppShape.md,
              color: colors.primary.withValues(alpha: .08),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: side,
                  child: _qrVisible
                      ? QrCodeView(data: profile.url, size: side)
                      : GlyphIcon(
                          AppGlyphs.qrCode,
                          key: const Key('profile-qr-placeholder'),
                          size: side,
                          color: colors.primary.withValues(alpha: .46),
                        ),
                ),
                SizedBox.square(
                  key: const Key('profile-qr-toggle'),
                  dimension: 48,
                  child: Center(
                    child: GlyphIcon(
                      _qrVisible ? AppGlyphs.eyeOff : AppGlyphs.eye,
                      size: 26,
                      color: isUpdating
                          ? Theme.of(context).disabledColor
                          : colors.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ref = this.ref;
    final isUpdating = ref.watch(isUpdatingProvider(profile.updatingKey));
    final refreshFailed = ref.watch(
      subscriptionRefreshFailuresProvider.select(
        (ids) => ids.contains(profile.id),
      ),
    );
    return ContextMenuRegion(
      menuItems: isUpdating ? null : _menuItems(context, ref),
      child: CommonCard(
        enterActionsOnRight: true,
        radius: AppCorner.xl,
        // URL subscriptions choose a future mode through their format indicators. A tap on
        // the card must not reassign the active core or bypass format validation.
        onPressed: profile.type == ProfileType.url
            ? null
            : () => onChanged(profile.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (profile.type == ProfileType.url)
              TapRegion(
                groupId: _actions,
                enabled: _editMode,
                onTapOutside: (_) => _closeEdit(),
                child: _ticket(context, ref, isUpdating, refreshFailed),
              )
            else
              ListItem(
                key: Key(profile.id.toString()),
                minTileHeight: _profileItemHeight,
                minVerticalPadding: listRowVerticalPadding,
                trailing: profile.type == ProfileType.custom
                    ? _GroupsCountChip(profileId: profile.id)
                    : _buildTrailing(context, isUpdating: isUpdating),
                title: _ProfileCardTitle(
                  profile: profile,
                  statusMark: _statusMark(),
                  lines: _subtitle(context),
                  refreshFailed: refreshFailed,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ProfileCardTitle extends StatelessWidget {
  const _ProfileCardTitle({
    required this.profile,
    required this.statusMark,
    required this.lines,
    this.refreshFailed = false,
  });

  final Profile profile;
  final String statusMark;
  final List<String> lines;

  /// The last background refresh of this subscription failed and has not been
  /// followed by a success yet. A warning on the name, not on the connection:
  /// the accepted file keeps serving the tunnel.
  final bool refreshFailed;

  @override
  Widget build(BuildContext context) {
    final style = AppTextStyle.footnote.of(context).toLighter;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                profile.headers.displayName ?? profile.realLabel,
                style: AppTextStyle.headline.of(context),
                maxLines: profile.type == ProfileType.url ? null : 1,
                overflow: profile.type == ProfileType.url
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              ),
            ),
            // The state belongs to the name, not to a column of its own: one glance at the
            // first line answers "is this subscription alive".
            if (statusMark.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(statusMark, style: style),
            ],
            if (refreshFailed) ...[
              const SizedBox(width: 6),
              Tooltip(
                message: context.appLocalizations.subscriptionUpdateFailed,
                child: const GlyphIcon(
                  AppGlyphs.warning,
                  size: 16,
                  color: Color(0xFFE06464),
                ),
              ),
            ],
          ],
        ),
        for (final line in lines) ...[
          const SizedBox(height: _infoGap),
          Text(
            line,
            style: style,
            maxLines: profile.type == ProfileType.url ? null : 1,
            overflow: profile.type == ProfileType.url
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }
}

/// Square-cornered so a lone digit never reads as a second [SelectionBadge].
class _GroupsCountChip extends ConsumerWidget {
  const _GroupsCountChip({required this.profileId});

  final int profileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(profileGroupsCountProvider(profileId)).value;
    if (count == null) {
      return const SizedBox.shrink();
    }
    final colorScheme = context.colorScheme;
    return Tooltip(
      message: context.appLocalizations.proxyGroupsCount(count, count.compact),
      child: TonalChip(
        label: count.compact,
        color: colorScheme.primary.opacity15,
        foregroundColor: colorScheme.primary,
      ),
    );
  }
}

class ReorderableProfilesSheet extends ConsumerStatefulWidget {
  final List<Profile> profiles;

  const ReorderableProfilesSheet({super.key, required this.profiles});

  @override
  ConsumerState<ReorderableProfilesSheet> createState() =>
      _ReorderableProfilesSheetState();
}

class _ReorderableProfilesSheetState
    extends ConsumerState<ReorderableProfilesSheet> {
  late List<Profile> profiles;

  @override
  void initState() {
    super.initState();
    profiles = List.from(widget.profiles);
  }

  Widget _buildItem(int index) {
    final position = ItemPosition.get(index, profiles.length);
    final profile = profiles[index];
    return ReorderableDelayedDragStartListener(
      key: Key(profile.id.toString()),
      index: index,
      child: ItemPositionProvider(
        position: position,
        child: DecorationListItem(
          contentPadding: const EdgeInsets.only(left: 16),
          trailing: SortHandle(index: index),
          title: Text(profile.realLabel),
        ),
      ),
    );
  }

  void _handleSave() {
    Navigator.of(context).pop();
    final latest = ref.read(profilesProvider);
    final ids = {for (final profile in profiles) profile.id};
    ref.read(profilesProvider.notifier).reorder([
      for (final profile in profiles) ?latest.getProfile(profile.id),
      for (final profile in latest)
        if (!ids.contains(profile.id)) profile,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return CommonScaffold(
      confirmationAction: IconButtonData(
        glyph: AppGlyphs.check,
        onPressed: _handleSave,
        tooltip: context.appLocalizations.save,
      ),
      body: ReorderableListView.builder(
        buildDefaultDragHandles: false,
        padding: const EdgeInsets.symmetric(horizontal: 16).copyWith(
          top: context.contentTopPadding,
          bottom: 32 + context.bottomInset,
        ),
        proxyDecorator: (child, index, animation) {
          return commonProxyDecorator(_buildItem(index), index, animation);
        },
        onReorderItem: (oldIndex, newIndex) {
          setState(() {
            profiles = profiles.copyAndReorder(oldIndex, newIndex);
          });
        },
        itemBuilder: (_, index) {
          return _buildItem(index);
        },
        itemCount: profiles.length,
      ),
      title: appLocalizations.profilesSort,
    );
  }
}
