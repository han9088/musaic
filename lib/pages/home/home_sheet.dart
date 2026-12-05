// 文件职责：页面状态组织与业务流程协调。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../app/bottom_sheet_host.dart';
import '../../features/app_updates/app_update_prompt.dart';
import '../../features/desktop_shortcuts/desktop_shortcuts.dart';
import '../../features/desktop_shortcuts/desktop_shortcuts_settings.dart';
import '../../features/layout/layout_switch_setting.dart';
import '../../features/extensions/extension_lab_settings.dart';
import '../../services/extensions/extension_library.dart';
import '../../features/music/playback/album_playback.dart';
import '../../features/music/playback/now_playing_controls.dart';
import '../../features/music/playback/playback_gesture_intro.dart';
import '../../features/music/account/audius_account_tab.dart';
import '../../features/music/presentation/music_settings.dart';
import '../../features/artwork/presentation/album_color_family.dart';
import '../../features/artwork/presentation/album_color_organization_settings.dart';
import '../../features/canvas/curved_wall/curved_wall_controller.dart';
import '../../features/canvas/canvas_perspective_setting.dart';
import '../../features/music/presentation/music_source_picker.dart';
import '../../features/pocket_protection/pocket_protection_setting.dart';
import '../../features/pro/pro_settings.dart';
import '../../features/settings/about_settings.dart';
import '../../features/settings/app_icon_picker.dart';
import '../../features/settings/cache_management_settings.dart';
import '../../features/settings/developer_options_settings.dart';
import '../../features/settings/desktop_settings_window.dart';
import '../../features/settings/diagnostics_settings.dart';
import '../../features/settings/settings_sheet.dart';
import '../../features/settings/usage_guide_settings.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../services/app_icon_service.dart';
import '../../services/app_updates.dart';
import '../../services/cache_size.dart';
import '../../services/music/apple_music_provider.dart';
import '../../services/music/audius_music_provider.dart';
import '../../services/music/music_models.dart';
import '../../services/music/music_source_controller.dart';
import '../../storage/settings/album_movement_speed_preference.dart';
import '../../storage/settings/app_language_preference.dart';
import '../../storage/settings/animated_covers_preference.dart';
import '../../storage/settings/developer_options_preference.dart';
import '../../storage/settings/manual_rotation_preference.dart';
import '../../storage/settings/pocket_protection_preference.dart';
import '../../storage/settings/screensaver_delay_preference.dart';
import '../../storage/settings/usage_guide_preference.dart';
import '../../ui/bottom_sheet/bottom_sheet.dart';
import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_spacing.dart';
import '../../ui/theme/app_theme.dart';
import '../../ui/transitions/directional_push_route.dart';
import '../../ui/widgets/frosted_control_surface.dart';
import '../../ui/widgets/settings_section_heading.dart';
import '../settings/settings_page.dart';

/// 封装或定义首页弹层相关类型与行为，负责页面状态组织与业务流程协调。
class HomeSheet extends StatefulWidget {
  const HomeSheet({
    super.key,
    required this.child,
    this.settingsWindow,
    this.icons = const AppIconService(),
    this.enabled = true,
    this.playbackReady = true,
    this.playbackIntroReady = true,
    this.sources,
    this.playback,
    this.onLocatePlayingAlbum,
    this.desktopShortcuts,
    this.onKeyboardShortcutsOpened,
    this.layoutSwitch,
    this.sourceSwitching,
    this.onSourcePickerSelecting,
    this.fadeSourcePickerOnSelection = false,
    this.onSourceSelection,
    this.prepareAudiusArtwork,
    this.language,
    this.pocketProtection,
    this.manualRotation,
    this.onClearCache,
    this.screensaverDelay,
    this.animatedCovers,
    this.coverFloorSettings,
    this.albumMovementSpeed,
    this.canvasPerspective,
    this.curvedWall,
    this.xeroxEnabled,
    this.onXeroxChanged,
    this.xeroxPalettePicker,
    this.colorIndex,
    this.colorOrganizeEnabled,
    this.selectedColorFamily,
    this.onColorOrganizeChanged,
    this.onColorFamilySelected,
    this.isHomeIdleForUpdate,
    this.checkForUpdate = checkMusaicUpdate,
  });

  final Widget child;
  final DesktopSettingsWindow? settingsWindow;
  final AppIconService icons;
  final bool enabled;
  final bool playbackReady;
  final bool playbackIntroReady;
  final MusicSourceController? sources;
  final AlbumPlayback? playback;
  final VoidCallback? onLocatePlayingAlbum;
  final DesktopShortcuts? desktopShortcuts;
  final ValueChanged<PageRoute<void>>? onKeyboardShortcutsOpened;
  final ({Widget button, bool visible})? layoutSwitch;
  final ValueListenable<bool>? sourceSwitching;
  final ValueChanged<bool>? onSourcePickerSelecting;
  final bool fadeSourcePickerOnSelection;
  final Future<void> Function(Future<void> Function())? onSourceSelection;
  final Future<void> Function(List<ProviderAlbum>)? prepareAudiusArtwork;
  final AppLanguagePreference? language;
  final PocketProtectionPreference? pocketProtection;
  final ManualRotationPreference? manualRotation;
  final Future<void> Function(Set<CacheKind>)? onClearCache;
  final ScreensaverDelayPreference? screensaverDelay;
  final AnimatedCoversPreference? animatedCovers;
  final Widget? coverFloorSettings;
  final AlbumMovementSpeedPreference? albumMovementSpeed;
  final CanvasPerspectiveSetting? canvasPerspective;
  final CurvedWallController? curvedWall;
  final ValueListenable<bool>? xeroxEnabled;
  final FutureOr<void> Function(bool enabled)? onXeroxChanged;
  final Widget? xeroxPalettePicker;
  final AlbumColorFamilyIndex? colorIndex;
  final ValueListenable<bool>? colorOrganizeEnabled;
  final ValueListenable<AlbumColorFamily?>? selectedColorFamily;
  final ValueChanged<bool>? onColorOrganizeChanged;
  final ValueChanged<AlbumColorFamily?>? onColorFamilySelected;
  final bool Function()? isHomeIdleForUpdate;
  final Future<MusaicAppUpdate?> Function(PackageInfo) checkForUpdate;

  @override
  State<HomeSheet> createState() => _HomeSheetState();
}

/// 封装或定义首页弹层状态相关类型与行为，负责页面状态组织与业务流程协调。
class _HomeSheetState extends State<HomeSheet> {
  static const _firstSheetDetent = BottomSheetDetentFraction(0.38);
  static const _sourceMotionDelay = Duration(milliseconds: 350);

  final _usageGuide = UsageGuidePreference();
  final _developerOptions = DeveloperOptionsPreference();
  late final _appUpdates = AppUpdateController(
    (installed) => widget.checkForUpdate(installed),
  );
  String? _sheetId;
  bool _sheetExpanded = false;
  bool _xeroxChangePending = false;
  bool _sourceSelectionPending = false;
  Completer<bool>? _xeroxSheetCollapse;
  Timer? _hideTimer;
  bool _visible = true;
  bool _musicAccountSelected = false;
  final _playbackControlKey = GlobalKey();

  bool get _open => _sheetId != null;
  bool get _playbackAvailable => widget.enabled && widget.playbackReady;
  bool get _showPlaybackOnOpenSheet =>
      _open && _musicAccountSelected && _playbackAvailable;

  @override
  void initState() {
    super.initState();
    widget.settingsWindow?.content = _buildDesktopSettings;
    unawaited(_usageGuide.restore());
    unawaited(_developerOptions.restore());
    if (widget.isHomeIdleForUpdate != null) {
      unawaited(_appUpdates.checkInBackground());
    }
  }

  void _reveal() {
    if (!_playbackAvailable || _open) return;
    if (!_visible) setState(() => _visible = true);
    _scheduleHide();
  }

  /// 准备并调度后续任务，用于页面状态组织与业务流程协调。
  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_playbackAvailable ||
        _open ||
        MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    _hideTimer = Timer(const Duration(milliseconds: 4500), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.accessibleNavigationOf(context)) _visible = true;
    _scheduleHide();
  }

  @override
  void didUpdateWidget(HomeSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settingsWindow != widget.settingsWindow) {
      oldWidget.settingsWindow?.content = null;
      widget.settingsWindow?.content = _buildDesktopSettings;
    }
    final wasPlaybackAvailable = oldWidget.enabled && oldWidget.playbackReady;
    if (wasPlaybackAvailable != _playbackAvailable) {
      _visible = _playbackAvailable && oldWidget.enabled;
      _scheduleHide();
      if (_playbackAvailable && !oldWidget.enabled) {
        // Mount the surface at zero opacity before fading it back in.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _reveal();
        });
      }
    }
    if (oldWidget.enabled && !widget.enabled && _open) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.enabled && _open) {
          DeskBottomSheet.of(context).dismiss();
        }
      });
    }
  }

  @override
  void dispose() {
    widget.settingsWindow?.content = null;
    _hideTimer?.cancel();
    _usageGuide.dispose();
    _developerOptions.dispose();
    _appUpdates.dispose();
    _finishXeroxCollapse(false);
    super.dispose();
  }

  Widget _buildDesktopSettings(BuildContext context) {
    final macOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
    final settings = Scaffold(
      backgroundColor: AppColors.sheetBackground,
      body: _buildSettingsSheet(
        desktop: true,
        detailSheetHost: macOS ? _buildMacOSDetailSheetHost : null,
      ),
    );
    return macOS ? settings : AppBottomSheetHost(child: settings);
  }

  Widget _buildMacOSDetailSheetHost(Widget child) => LayoutBuilder(
    builder: (context, constraints) => ClipRect(
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(size: constraints.biggest),
        child: AppBottomSheetHost(
          layout: const BottomSheetLayoutOptionsPartial(
            hostHorizontalInset: 0,
            hostVerticalGap: 10,
          ),
          child: child,
        ),
      ),
    ),
  );

  Widget _buildSettingsSheet({
    bool desktop = false,
    Widget Function(Widget)? detailSheetHost,
    ValueChanged<bool>? onMusicAccountSelected,
  }) => SignalBuilder(
    builder: (context) {
      final sources = widget.sources;
      final musicAccount = switch (sources?.selectedProviderId) {
        AudiusMusicProvider.providerId => (
          icon: Image.asset(
            'assets/branding/audius_glyph_color.png',
            width: 22,
            height: 22,
            semanticLabel: 'Audius',
          ),
          page: AudiusAccountTab(sources: sources!, playback: widget.playback),
        ),
        AppleMusicProvider.providerId => (
          icon: const Icon(
            PhosphorIcons.appleLogoFill,
            size: 22,
            semanticLabel: 'Apple Music',
          ),
          page: ListTile(
            title: Text(
              AppLocalizations.of(context).appleMusicAccountUnavailable,
            ),
          ),
        ),
        _ => null,
      };
      return SettingsSheet(
        desktop: desktop,
        detailSheetHost: detailSheetHost,
        musicAccount: musicAccount,
        onMusicAccountSelected: onMusicAccountSelected,
        musicSourceVisible: widget.sources != null,
        laboratoryVisible: sources != null && ExtensionLibrary.supported,
        onOpenSection: (source, section) =>
            _openSettings(source, section, desktop: desktop),
        language: widget.language,
        usageGuideVisible: _usageGuide.visible,
        developerOptionsEnabled: _developerOptions.enabled,
        keyboardShortcutsVisible: widget.desktopShortcuts != null,
        cacheManagementVisible: widget.onClearCache != null,
        otherVisible: widget.pocketProtection != null,
        xeroxEnabled: widget.xeroxEnabled,
        onXeroxChanged: widget.onXeroxChanged == null
            ? null
            : (enabled) => _changeXerox(enabled, desktop: desktop),
        xeroxPalettePicker: widget.xeroxPalettePicker,
      );
    },
  );

  void _selectMusicAccountTab(bool selected) {
    if (!mounted || !_open || _musicAccountSelected == selected) return;
    setState(() => _musicAccountSelected = selected);
  }

  bool _isPlaybackControlHit(Offset position) {
    if (!_showPlaybackOnOpenSheet) return false;
    final box = _playbackControlKey.currentContext?.findRenderObject();
    return box is RenderBox &&
        box.hasSize &&
        (Offset.zero & box.size).contains(box.globalToLocal(position));
  }

  void _present() {
    if (_open || !_playbackAvailable || _xeroxChangePending) return;
    final host = DeskBottomSheet.of(context);
    if (host.isPresented) return;
    _hideTimer?.cancel();
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final sheetId = host.present(
      _buildSettingsSheet(onMusicAccountSelected: _selectMusicAccountTab),
      BottomSheetOptions(
        mode: BottomSheetMode.push,
        pushDirection: PushDirection.bottom,
        snapPoints: [
          _firstSheetDetent,
          BottomSheetDetent.fraction(landscape ? 0.76 : 0.78),
        ],
        index: 0,
        enableDynamicSizing: false,
        enablePanDownToClose: true,
        dismissOnScrimPress: true,
        allowsHostHit: _isPlaybackControlHit,
        enableContentPanningGesture: true,
        showHandle: true,
        onAnimate: (_, index) {
          if (index > 0) _sheetExpanded = true;
        },
        onChange: (index) {
          _sheetExpanded = index > 0;
          _finishXeroxCollapse(index == 0);
        },
        onDismiss: () {
          _sheetExpanded = false;
          _finishXeroxCollapse(false);
          if (mounted) {
            setState(() {
              _sheetId = null;
              _musicAccountSelected = false;
            });
            _reveal();
          }
        },
      ),
    );
    setState(() => _sheetId = sheetId);
  }

  PageRoute<void>? _openSettings(
    BuildContext source,
    SettingsSection section, {
    required bool desktop,
  }) {
    if (!desktop &&
        (!_open || _sourceSelectionPending || _xeroxChangePending)) {
      return null;
    }
    final navigator = Navigator.of(source, rootNavigator: !desktop);
    late final PageRoute<void> route;
    final (path, title, body) = switch (section) {
      SettingsSection.pro => (
        '/settings/pro',
        (AppLocalizations l10n) => l10n.settingsPro,
        const ProSettings(),
      ),
      SettingsSection.laboratory => (
        '/settings/laboratory',
        (AppLocalizations l10n) => l10n.settingsLaboratory,
        ExtensionLabSettings(library: widget.sources!.extensions),
      ),
      SettingsSection.musicSource => (
        '/settings/music-source',
        (AppLocalizations l10n) => l10n.musicSource,
        MusicSourcePicker(
          sources: widget.sources!,
          leadingIconSize: desktop ? desktopSettingsItemIconSize : null,
          sourceSwitching: widget.sourceSwitching,
          prepareAudiusArtwork: widget.prepareAudiusArtwork,
          onSourceSelection: desktop
              ? _selectSource
              : (select) => _selectSource(
                  select,
                  pickerRoute: route as DirectionalPushRoute<void>,
                ),
        ),
      ),
      SettingsSection.music => (
        '/settings/music',
        (AppLocalizations l10n) => l10n.settingsMusic,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.animatedCovers != null ||
                widget.albumMovementSpeed != null ||
                (widget.colorIndex != null &&
                    widget.colorOrganizeEnabled != null &&
                    widget.onColorOrganizeChanged != null))
              SettingsSectionHeading(
                AppLocalizations.of(source).settingsAlbums,
              ),
            if (widget.animatedCovers case final preference?)
              AnimatedCoversSetting(preference: preference),
            if (widget.albumMovementSpeed case final preference?)
              AlbumMovementSpeedSetting(preference: preference),
            if ((
                  widget.colorIndex,
                  widget.colorOrganizeEnabled,
                  widget.onColorOrganizeChanged,
                )
                case (final index?, final enabled?, final onChanged?))
              AlbumColorOrganizationSettings(
                index: index,
                enabled: enabled,
                onChanged: onChanged,
                selectedFamily: widget.selectedColorFamily,
                onFamilySelected: widget.onColorFamilySelected,
              ),
            ?widget.coverFloorSettings,
            if (widget.manualRotation case final rotation?) ...[
              SettingsSectionHeading(
                AppLocalizations.of(source).settingsCoverFlow,
              ),
              LayoutSwitchSetting(preference: rotation),
            ],
            ?widget.canvasPerspective,
            if (widget.screensaverDelay case final delay?)
              ScreensaverSettings(screensaverDelay: delay),
          ],
        ),
      ),
      SettingsSection.appIcon => (
        '/settings/app-icon',
        (AppLocalizations l10n) => l10n.appIcon,
        AppIconPicker(icons: widget.icons),
      ),
      SettingsSection.cacheManagement => (
        '/settings/cache-management',
        (AppLocalizations l10n) => l10n.settingsCacheManagement,
        CacheManagementSettings(onClearCache: widget.onClearCache!),
      ),
      SettingsSection.other => (
        '/settings/other',
        (AppLocalizations l10n) => l10n.settingsOther,
        PocketProtectionSetting(preference: widget.pocketProtection!),
      ),
      SettingsSection.keyboardShortcuts => (
        '/settings/keyboard-shortcuts',
        (AppLocalizations l10n) => l10n.settingsKeyboardShortcuts,
        DesktopShortcutsSettings(shortcuts: widget.desktopShortcuts!),
      ),
      SettingsSection.usageGuide => (
        '/settings/usage-guide',
        (AppLocalizations l10n) => l10n.settingsUsageGuide,
        const UsageGuideSettings(),
      ),
      SettingsSection.diagnostics => (
        '/settings/diagnostics',
        (AppLocalizations l10n) => l10n.settingsDiagnostics,
        const DiagnosticsSettings(),
      ),
      SettingsSection.about => (
        '/settings/about',
        (AppLocalizations l10n) => l10n.settingsAbout,
        AboutSettings(
          checkForUpdate: _appUpdates.check,
          onOpenDetail: (source, title, body, {required scrollable}) =>
              pushSettingsDetail(
                source,
                title,
                body,
                desktop: desktop,
                bodyIsSliver: true,
                scrollable: scrollable,
              ),
          onOpenDeveloperOptions: (source) =>
              _openDeveloperOptions(source, desktop: desktop),
        ),
      ),
      SettingsSection.developerOptions => (
        '/settings/developer-options',
        (AppLocalizations l10n) => l10n.settingsDeveloperOptions,
        const DeveloperOptionsSettings(),
      ),
    };
    route = pushSettingsPage(
      source: source,
      navigator: navigator,
      path: path,
      title: title,
      body: body,
      desktop: desktop,
      allowForwardPop: section == SettingsSection.musicSource,
      hostNestedSheet: section == SettingsSection.music,
      bodyIsSliver:
          section == SettingsSection.diagnostics ||
          section == SettingsSection.cacheManagement,
      footer: section == SettingsSection.about
          ? const AboutCopyrightFooter()
          : null,
      fixedFooter: section == SettingsSection.usageGuide
          ? UsageGuideDismissFooter(
              onDismiss: () async {
                if (!route.isCurrent) return;
                await _usageGuide.hide();
                if (route.isCurrent) navigator.pop();
              },
            )
          : null,
    );
    if (!desktop && section == SettingsSection.keyboardShortcuts) {
      widget.onKeyboardShortcutsOpened?.call(route);
    }
    return route;
  }

  void _openDeveloperOptions(BuildContext source, {required bool desktop}) {
    if (ModalRoute.isCurrentOf(source) == false) return;
    unawaited(_developerOptions.enable());
    pushSettingsDetail(
      source,
      AppLocalizations.of(source).settingsDeveloperOptions,
      const DeveloperOptionsSettings(),
      desktop: desktop,
    );
  }

  void _finishXeroxCollapse(bool settled) {
    final collapse = _xeroxSheetCollapse;
    _xeroxSheetCollapse = null;
    collapse?.complete(settled);
  }

  Future<void> _changeXerox(bool enabled, {required bool desktop}) async {
    final onChanged = widget.onXeroxChanged;
    if ((!desktop && !_open) ||
        _xeroxChangePending ||
        _sourceSelectionPending ||
        onChanged == null) {
      return;
    }
    _xeroxChangePending = true;
    try {
      if (desktop) {
        await onChanged(enabled);
        return;
      }
      final sheet = DeskBottomSheet.of(context);
      final controller = sheet.topSheetController;
      if (_sheetExpanded &&
          sheet.topSheetId == _sheetId &&
          controller != null) {
        final collapse = _xeroxSheetCollapse = Completer<bool>();
        controller.collapse();
        if (!await collapse.future) return;
      } else if (!enabled) {
        await sheet.dismissAll();
      }
      if (mounted) await onChanged(enabled);
    } finally {
      _xeroxChangePending = false;
    }
  }

  Future<void> _selectSource(
    Future<void> Function() select, {
    DirectionalPushRoute<void>? pickerRoute,
  }) async {
    if (_sourceSelectionPending || _xeroxChangePending) return;
    if (pickerRoute != null && !pickerRoute.isCurrent) return;
    _sourceSelectionPending = true;
    widget.onSourcePickerSelecting?.call(true);
    try {
      if (pickerRoute != null) {
        if (_sheetId case final sheetId?) {
          DeskBottomSheet.of(context).dismissImmediately(sheetId);
          // Unmount the sheet and its route listener while the picker covers it.
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || !pickerRoute.isCurrent) return;
        }
        if (widget.fadeSourcePickerOnSelection) {
          pickerRoute.popWithFade();
        } else {
          pickerRoute.popForward();
        }
        await pickerRoute.completed;
        if (!mounted) return;
        if (!MediaQuery.disableAnimationsOf(context)) {
          await Future<void>.delayed(_sourceMotionDelay);
        }
      }
      if (!mounted) return;
      final onSourceSelection = widget.onSourceSelection;
      if (onSourceSelection == null) {
        await select();
      } else {
        await onSourceSelection(select);
      }
      final problem = widget.sources?.problem.value;
      if (mounted && pickerRoute != null && problem != null) {
        showMusicSourceProblem(context, problem);
      }
    } finally {
      _sourceSelectionPending = false;
      if (mounted) widget.onSourcePickerSelecting?.call(false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      widget.playback == null || widget.settingsWindow != null
      ? _buildHome(context, null)
      : PlaybackGestureIntro(
          enabled: widget.playbackIntroReady && _playbackAvailable && !_open,
          previewFloor: widget.curvedWall?.previewIntro,
          sheetDetent: _firstSheetDetent,
          buildSheet: _buildSettingsSheet,
          builder: _buildHome,
        );

  Widget _buildHome(
    BuildContext context,
    Animation<PlaybackPullPreview>? pullPreview,
  ) {
    final wall = widget.curvedWall;
    final layoutSwitch = _open ? null : widget.layoutSwitch;
    final closeFloor = _open || wall == null
        ? null
        : FrostedControlSurface(
            visible: true,
            child: Material(
              type: MaterialType.transparency,
              child: IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                iconSize: 16,
                color: Colors.white,
                padding: EdgeInsets.zero,
                icon: const Icon(PhosphorIcons.x),
                onPressed: wall.close,
              ),
            ),
          );
    final capsuleVisible =
        _showPlaybackOnOpenSheet ||
        (_playbackAvailable && !_open && (_visible || pullPreview != null));
    Widget controls(bool wallExpanded) => NowPlayingControls(
      key: _playbackControlKey,
      playback: widget.playback,
      onLocatePlayingAlbum: widget.onLocatePlayingAlbum,
      pullPreview: pullPreview,
      visible: capsuleVisible || (wallExpanded && _playbackAvailable && !_open),
      onOpenSheet: widget.settingsWindow == null && !_open ? _present : null,
      companion: wallExpanded ? closeFloor : layoutSwitch?.button,
      companionVisible: wallExpanded
          ? closeFloor != null
          : layoutSwitch?.visible ?? false,
      wallPull: wall == null || _open
          ? null
          : (begin: wall.beginPull, update: wall.updatePull, end: wall.endPull),
    );
    // 用布局位置下移控件，有效触摸区域随控件一起移动。
    Widget placeControls(Widget controls, {double drop = 0}) => Positioned(
      left: 16,
      right: 16,
      bottom: AppSpacing.playbackBottom - drop,
      child: Center(child: controls),
    );
    final home = PopScope(
      canPop: !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !_open || _sourceSelectionPending) return;
        DeskBottomSheet.of(context).dismiss();
      },
      child: MouseRegion(
        onHover: (_) => _reveal(),
        child: Listener(
          onPointerDown: (_) {
            _reveal();
            _hideTimer?.cancel();
          },
          onPointerUp: (_) => _scheduleHide(),
          onPointerCancel: (_) => _scheduleHide(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              if (widget.enabled)
                if (wall == null)
                  placeControls(controls(false))
                else
                  ValueListenableBuilder(
                    valueListenable: wall.active,
                    builder: (_, expanded, _) => ValueListenableBuilder(
                      valueListenable: wall.controlDrop,
                      child: controls(expanded),
                      builder: (_, drop, child) =>
                          placeControls(child!, drop: drop),
                    ),
                  ),
              if (!widget.enabled && layoutSwitch != null)
                Positioned(
                  right: 20,
                  bottom: 20,
                  child: SafeArea(child: layoutSwitch.button),
                ),
            ],
          ),
        ),
      ),
    );
    return AppUpdatePrompt(
      controller: _appUpdates,
      isIdle: () =>
          !_open &&
          widget.settingsWindow?.isOpen != true &&
          (widget.isHomeIdleForUpdate?.call() ?? true),
      child: home,
    );
  }
}
