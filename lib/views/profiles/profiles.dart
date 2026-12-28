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
import 'subscription_share.dart';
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
        final list = NullStatusSwitcher(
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
        );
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
            backgroundColor: picker
                ? null
                : SurfaceLevel.page.colorOf(context.colorScheme),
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
            body: picker ? list : SubscriptionShareLayout(child: list),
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
    top: widget.revealsSelected ? 8 : context.contentTopPadding,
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
    if (index == 0) {
      _controller.jumpTo(0);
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
  final VariantBodyReader readVariantBody;

  const ProfileItem({
    super.key,
    required this.profile,
    required this.groupValue,
    required this.onChanged,
    this.readHealth = readSubscriptionHealth,
    this.readVariantBody = readProfileVariantBody,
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
  bool _restoreMode = false;
  bool _labelsExpanded = false;

  void _dismissTicket() {
    if (!_restoreMode && !_labelsExpanded && !_qrVisible) return;
    setState(() {
      _restoreMode = false;
      _labelsExpanded = false;
      _qrVisible = false;
    });
  }

  void _toggleRestore() => setState(() {
    _qrVisible = false;
    _labelsExpanded = false;
    _restoreMode = !_restoreMode;
  });

  @override
  void didUpdateWidget(ProfileItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.id != profile.id ||
        oldWidget.profile.url != profile.url) {
      _qrVisible = false;
      _restoreMode = false;
      _labelsExpanded = false;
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
      if (isUrl || profile.id == groupValue)
        CommonPopupMenuItem(
          glyph: AppGlyphs.info,
          label: appLocalizations.profileDetails,
          onPressed: () => isUrl
              ? _showTicketDetails(context)
              : showProfileDetailSheet(context),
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
          TextButton.icon(
            key: Key('profile-extend-${profile.id}'),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              _handlePushGenProfilePage(context, profile.id);
            },
            icon: const GlyphIcon(AppGlyphs.puzzle, size: 18),
            label: Text(l10n.extend),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.confirm),
          ),
        ],
      ),
    );
  }

  static const _railWidth = 52.0;
  static const _buttonSize = 48.0;

  Widget _ticketActions(BuildContext context, bool busy, double headerHeight) {
    final l10n = context.appLocalizations;
    final colors = context.colorScheme;
    Widget action(String name, Glyph glyph, String label, VoidCallback run) {
      final restore = name == 'restore';
      final selected = restore && _restoreMode;
      final icon = busy && name == 'refresh'
          ? const CommonCircleLoading(key: ValueKey('updating'), size: 20)
          : GlyphIcon(
              glyph,
              size: 19,
              fill: selected ? 1 : 0,
              color: name == 'delete' && !busy ? colors.error : null,
            );
      final button = IconButton(
        key: Key('profile-$name-${profile.id}'),
        tooltip: label,
        isSelected: restore ? selected : null,
        visualDensity: VisualDensity.standard,
        style: selected
            ? IconButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.onPrimary,
              )
            : null,
        // TooltipVisibility suppresses the native popup and its semantics.
        icon: Semantics(label: label, child: icon),
        constraints: const BoxConstraints.tightFor(
          width: _buttonSize,
          height: _buttonSize,
        ),
        onPressed: busy
            ? null
            : () {
                if (!restore) _dismissTicket();
                run();
              },
      );
      return SizedBox(
        height: name == 'details' ? headerHeight : _buttonSize,
        child: Align(
          alignment: Alignment.centerRight,
          child: _TicketAction(button: button, expanded: _labelsExpanded),
        ),
      );
    }

    return Stack(
      children: [
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: _railWidth,
          child: ColoredBox(
            key: Key('profile-rail-${profile.id}'),
            color: colors.primary.withValues(alpha: .07),
          ),
        ),
        Column(
          children: [
            action(
              'details',
              AppGlyphs.info,
              l10n.profileDetails,
              () => _showTicketDetails(context),
            ),
            action(
              'delete',
              AppGlyphs.delete,
              l10n.delete,
              () => _handleDeleteProfile(context, ref),
            ),
            action('restore', AppGlyphs.undo, l10n.restore, _toggleRestore),
            action(
              'refresh',
              AppGlyphs.sync,
              l10n.sync,
              () => updateProfile(ref),
            ),
          ],
        ),
        Positioned(
          top: (headerHeight - _buttonSize) / 2,
          right: _railWidth,
          child: IconButton(
            key: Key('profile-edit-${profile.id}'),
            tooltip: l10n.edit,
            visualDensity: VisualDensity.standard,
            constraints: const BoxConstraints.tightFor(
              width: _buttonSize,
              height: _buttonSize,
            ),
            icon: const GlyphIcon(AppGlyphs.edit, size: 19),
            onPressed: busy
                ? null
                : () {
                    _dismissTicket();
                    _handleEdit(context);
                  },
          ),
        ),
      ],
    );
  }

  Widget _ticket(BuildContext context, bool busy, bool failed) {
    final facts = SubscriptionFacts.of(profile);
    final l10n = context.appLocalizations;
    final meta = AppTextStyle.footnote.of(context).toLighter;
    return LayoutBuilder(
      key: Key(profile.id.toString()),
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final side = (width * .385).clamp(128.0, 184.0);
        final scaler = MediaQuery.textScalerOf(context);
        final compact = width < 368 || scaler.scale(14) > 16;
        final dismissible = _restoreMode || _labelsExpanded;
        const inset = 6.0;
        final left = (_restoreMode ? 0 : side) + inset;
        final titleRoom = width - left - _railWidth - _buttonSize;
        final titleStyle = titleRoom < scaler.scale(140)
            ? AppTextStyle.subheadline
            : AppTextStyle.headline;
        // A two-line name and both action glyphs share the same center, even
        // when larger text needs more height than a standard touch target.
        final headerHeight = math.max(
          _buttonSize,
          scaler.scale(titleStyle.leading) * 2,
        );
        final showUpdate =
            !_restoreMode && !busy && profile.lastUpdateDate != null;
        // On the narrowest phones the status would leave only a few letters
        // beside the pencil. Keep it with the plan facts instead.
        final statusBelow = titleRoom < scaler.scale(80);
        final status = [
          Text(facts.mark, style: meta),
          if (failed)
            Tooltip(
              message: l10n.subscriptionUpdateFailed,
              child: GlyphIcon(
                AppGlyphs.warning,
                size: 16,
                color: context.colorScheme.error,
              ),
            ),
        ];
        final summary = Text(
          '${facts.traffic}\n${facts.expiry == '—' ? '—' : l10n.expiresUntil(facts.expiry)}',
          key: Key('profile-summary-${profile.id}'),
          style: meta,
        );
        final details = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: headerHeight,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      profile.headers.displayName ?? profile.realLabel,
                      style: titleStyle.of(
                        context,
                        emphasized: titleStyle == AppTextStyle.subheadline,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!statusBelow) ...status,
                  const SizedBox(width: _buttonSize - inset),
                ],
              ),
            ),
            if (statusBelow)
              Row(
                children: [
                  Expanded(child: summary),
                  ...status,
                ],
              )
            else
              summary,
            SubscriptionFormatsLights(
              profile: profile,
              readHealth: readHealth,
              readVariantBody: widget.readVariantBody,
              ticketMode: true,
              restoreMode: _restoreMode,
            ),
          ],
        );
        return TapRegion(
          onTapOutside: dismissible ? (_) => _dismissTicket() : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: dismissible ? _dismissTicket : null,
            onLongPress: compact
                ? () {
                    Feedback.forLongPress(context);
                    setState(() {
                      _qrVisible = false;
                      _labelsExpanded = true;
                    });
                  }
                : null,
            child: ClipRSuperellipse(
              borderRadius: AppRadius.xl,
              child: Stack(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(
                        headerHeight + 3 * _buttonSize,
                        side + _qrCaption,
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: left,
                        right: _railWidth + inset,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          details,
                          if (showUpdate)
                            Padding(
                              padding: const EdgeInsets.only(top: inset),
                              child: Center(
                                child: DefaultTextStyle.merge(
                                  textAlign: TextAlign.center,
                                  child: _buildTrailing(
                                    context,
                                    isUpdating: false,
                                  ),
                                ),
                              ),
                            ),
                          // Split any extra height from the QR/rail equally
                          // above and below the update, not above the title.
                          const SizedBox(height: inset),
                        ],
                      ),
                    ),
                  ),
                  if (!_restoreMode)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: side,
                      child: _qrStub(context, side, busy),
                    ),
                  // Dim the ticket and intercept taps on the covered selectors.
                  if (_labelsExpanded)
                    Positioned.fill(
                      right: _railWidth,
                      child: ColoredBox(
                        color: context.colorScheme.surface.withValues(
                          alpha: .85,
                        ),
                      ),
                    ),
                  Positioned.fill(
                    key: const ValueKey('actions'),
                    child: _ticketActions(context, busy, headerHeight),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static const _qrCaption = 24.0;

  Widget _qrStub(BuildContext context, double side, bool isUpdating) {
    final l10n = context.appLocalizations;
    final colors = context.colorScheme;
    final eye = SizedBox.square(
      key: const Key('profile-qr-toggle'),
      dimension: _qrVisible ? _qrCaption : 48,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _qrVisible ? Colors.transparent : colors.primaryContainer,
        ),
        child: Center(
          child: GlyphIcon(
            _qrVisible ? AppGlyphs.eyeOff : AppGlyphs.eye,
            size: _qrVisible ? 18 : 26,
            color: isUpdating
                ? Theme.of(context).disabledColor
                : _qrVisible
                ? colors.primary
                : colors.onPrimaryContainer,
          ),
        ),
      ),
    );
    // Never generate the credential for the placeholder, or let the QR's
    // raw data replace the accessible toggle label.
    return InkWell(
      mouseCursor: clickableCursor,
      key: Key('profile-qr-${profile.id}'),
      onTap: isUpdating
          ? null
          : () => setState(() {
              _qrVisible = !_qrVisible && QrCodeView.fits(profile.url);
            }),
      customBorder: AppShape.md,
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
            child: _qrVisible
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox.square(
                        dimension: side,
                        child: QrCodeView(data: profile.url, size: side),
                      ),
                      eye,
                    ],
                  )
                : Stack(
                    alignment: Alignment.center,
                    children: [
                      GlyphIcon(
                        AppGlyphs.qrCode,
                        key: const Key('profile-qr-placeholder'),
                        size: side,
                        color: colors.primary.withValues(alpha: .46),
                      ),
                      eye,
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
              _ticket(context, isUpdating, refreshFailed)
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

/// Only the icon occupies the rail. The caption slides over the card without
/// measuring the ticket again or displacing the QR and selectors.
class _TicketAction extends StatefulWidget {
  const _TicketAction({required this.button, required this.expanded});

  final IconButton button;
  final bool expanded;

  @override
  State<_TicketAction> createState() => _TicketActionState();
}

class _TicketActionState extends State<_TicketAction> {
  bool _hovered = false;

  Widget _caption(BuildContext context) {
    final colors = context.colorScheme;
    return Material(
      shape: AppShape.md,
      color: colors.secondaryContainer,
      child: InkWell(
        mouseCursor: clickableCursor,
        canRequestFocus: false,
        customBorder: AppShape.md,
        onTap: widget.button.onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            widget.button.tooltip!,
            style: AppTextStyle.footnote
                .of(context, emphasized: true)
                .copyWith(color: colors.onSecondaryContainer),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ExcludeSemantics(
              child: ClipRect(
                child: AnimatedSwitcher(
                  duration: context.motionDuration(
                    const Duration(milliseconds: 180),
                  ),
                  switchInCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, animation) => SlideTransition(
                    position: Tween(
                      begin: const Offset(1, 0),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                  child: _hovered || widget.expanded
                      ? _caption(context)
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
          // The sliding label replaces the standard hover popup.
          SizedBox(
            width: _ProfileItemState._railWidth,
            child: Center(
              heightFactor: 1,
              child: TooltipVisibility(visible: false, child: widget.button),
            ),
          ),
        ],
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
