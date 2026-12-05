import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../storage/settings/app_language_preference.dart';
import '../../ui/bottom_sheet/bottom_sheet.dart';
import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_theme.dart';
import '../../ui/widgets/settings_section_heading.dart';
import 'fullscreen_control.dart';
import 'settings_language_picker.dart';
import 'settings_support_section.dart';

part 'desktop_settings_split_view.dart';

const _proIconColor = Color.fromARGB(255, 195, 153, 68);

enum SettingsSection {
  pro,
  musicSource,
  music,
  appIcon,
  cacheManagement,
  other,
  laboratory,
  keyboardShortcuts,
  usageGuide,
  diagnostics,
  about,
  developerOptions,
}

class SettingsSheet extends StatelessWidget {
  const SettingsSheet({
    super.key,
    required this.musicSourceVisible,
    required this.onOpenSection,
    required this.usageGuideVisible,
    required this.developerOptionsEnabled,
    this.desktop = false,
    this.detailSheetHost,
    this.keyboardShortcutsVisible = false,
    this.xeroxEnabled,
    this.onXeroxChanged,
    this.xeroxPalettePicker,
    this.language,
    this.musicAccount,
    this.onMusicAccountSelected,
    this.cacheManagementVisible = false,
    this.otherVisible = false,
    this.laboratoryVisible = false,
  });

  final bool musicSourceVisible;
  final PageRoute<void>? Function(BuildContext, SettingsSection) onOpenSection;
  final ReadonlySignal<bool> usageGuideVisible;
  final ReadonlySignal<bool> developerOptionsEnabled;
  final bool desktop;
  final Widget Function(Widget)? detailSheetHost;
  final bool keyboardShortcutsVisible;
  final ValueListenable<bool>? xeroxEnabled;
  final FutureOr<void> Function(bool enabled)? onXeroxChanged;
  final Widget? xeroxPalettePicker;
  final AppLanguagePreference? language;
  final ({Widget icon, Widget page})? musicAccount;
  final ValueChanged<bool>? onMusicAccountSelected;
  final bool cacheManagementVisible;
  final bool otherVisible;
  final bool laboratoryVisible;

  Widget _section(IconData icon, String title, SettingsSection section) =>
      Builder(
        builder: (origin) => ListTile(
          leading: Icon(
            icon,
            color: section == SettingsSection.pro ? _proIconColor : null,
          ),
          title: Text(title),
          trailing: const Icon(
            PhosphorIcons.caretUp,
            size: settingsItemArrowSize,
          ),
          onTap: () => onOpenSection(origin, section),
        ),
      );

  Widget? _xeroxSetting(AppLocalizations l10n, {double? sidebarInset}) {
    final mode = xeroxEnabled;
    final onChanged = onXeroxChanged;
    if (mode == null || onChanged == null) return null;
    return ValueListenableBuilder<bool>(
      valueListenable: mode,
      builder: (context, enabled, picker) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _XeroxToggle(
            enabled: enabled,
            onChanged: onChanged,
            label: l10n.xeroxMode,
            desktop: desktop,
            contentPadding: sidebarInset == null
                ? null
                : EdgeInsetsDirectional.only(
                    start: sidebarInset,
                    end: settingsContentInset,
                  ),
          ),
          if (picker != null)
            AnimatedOpacity(
              opacity: enabled ? 1 : 0,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              curve: Curves.easeOut,
              child: enabled ? picker : null,
            ),
        ],
      ),
      child: xeroxPalettePicker,
    );
  }

  List<Widget> _settingsItems(
    AppLocalizations l10n, {
    required Widget Function(IconData, String, SettingsSection) buildSection,
    double? sidebarInset,
    Widget? support,
  }) => [
    buildSection(
      PhosphorIcons.crownSimple,
      l10n.settingsPro,
      SettingsSection.pro,
    ),
    ?_xeroxSetting(l10n, sidebarInset: sidebarInset),
    if (musicSourceVisible)
      buildSection(
        PhosphorIcons.rss,
        l10n.musicSource,
        SettingsSection.musicSource,
      ),
    SettingsSectionHeading(
      l10n.settingsAppearance,
      horizontalPadding: sidebarInset ?? settingsContentInset,
    ),
    buildSection(
      PhosphorIcons.musicNoteSimple,
      l10n.settingsMusic,
      SettingsSection.music,
    ),
    buildSection(
      PhosphorIcons.squaresFour,
      l10n.appIcon,
      SettingsSection.appIcon,
    ),
    if (keyboardShortcutsVisible)
      buildSection(
        PhosphorIcons.keyboard,
        l10n.settingsKeyboardShortcuts,
        SettingsSection.keyboardShortcuts,
      ),
    if (language case final preference?)
      if (sidebarInset == null)
        SettingsLanguagePicker(preference: preference)
      else
        ListTileTheme.merge(
          dense: true,
          visualDensity: VisualDensity.compact,
          contentPadding: EdgeInsets.symmetric(horizontal: sidebarInset),
          minLeadingWidth: desktopSettingsItemIconSize,
          horizontalTitleGap: 10,
          child: IconTheme.merge(
            data: const IconThemeData(size: desktopSettingsItemIconSize),
            child: SettingsLanguagePicker(
              preference: preference,
              showSelectedLabel: false,
            ),
          ),
        ),
    if (cacheManagementVisible ||
        laboratoryVisible ||
        kIsWeb ||
        otherVisible) ...[
      SettingsSectionHeading(
        l10n.settingsSystem,
        horizontalPadding: sidebarInset ?? settingsContentInset,
      ),
      if (cacheManagementVisible)
        buildSection(
          PhosphorIcons.hardDrive,
          l10n.settingsCacheManagement,
          SettingsSection.cacheManagement,
        ),
      if (laboratoryVisible)
        buildSection(
          PhosphorIcons.flask,
          l10n.settingsLaboratory,
          SettingsSection.laboratory,
        ),
      if (kIsWeb) const FullscreenControl(),
      if (otherVisible)
        buildSection(
          PhosphorIcons.dotsThree,
          l10n.settingsOther,
          SettingsSection.other,
        ),
    ],
    SettingsSectionHeading(
      l10n.settingsAboutAndHelp,
      horizontalPadding: sidebarInset ?? settingsContentInset,
    ),
    SignalBuilder(
      builder: (_) => usageGuideVisible.value
          ? buildSection(
              PhosphorIcons.bookOpen,
              l10n.settingsUsageGuide,
              SettingsSection.usageGuide,
            )
          : const SizedBox.shrink(),
    ),
    buildSection(
      PhosphorIcons.stethoscope,
      l10n.settingsDiagnostics,
      SettingsSection.diagnostics,
    ),
    buildSection(PhosphorIcons.info, l10n.settingsAbout, SettingsSection.about),
    if (support == null) const SettingsSupportSection(),
    SignalBuilder(
      builder: (_) => developerOptionsEnabled.value
          ? buildSection(
              PhosphorIcons.wrench,
              l10n.settingsDeveloperOptions,
              SettingsSection.developerOptions,
            )
          : const SizedBox.shrink(),
    ),
    ?support,
  ];

  Widget _settingsPage(AppLocalizations l10n) => desktop
      ? _DesktopSettingsSplitView(sheet: this)
      : BottomSheetScrollView(
          child: SettingsInteractionTheme(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _settingsItems(l10n, buildSection: _section),
            ),
          ),
        );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final account = musicAccount;
    final settings = _settingsPage(l10n);
    return Theme(
      data: buildSettingsContentTheme(Theme.of(context)),
      child: account == null ? settings : _withAccount(l10n, settings, account),
    );
  }

  Widget _withAccount(
    AppLocalizations l10n,
    Widget settings,
    ({Widget icon, Widget page}) account,
  ) {
    final tabBar = TabBar(
      isScrollable: false,
      indicatorColor: Colors.transparent,
      automaticIndicatorColorAdjustment: false,
      dividerColor: Colors.transparent,
      labelColor: AppColors.settingsAccent,
      unselectedLabelColor: const Color(0xFF9CA3AF),
      tabs: [
        Tab(
          height: 48,
          icon: Icon(
            PhosphorIcons.gearBold,
            size: 22,
            semanticLabel: l10n.settings,
          ),
        ),
        Tab(height: 48, icon: account.icon),
      ],
    );
    final layout = LayoutBuilder(
      builder: (context, constraints) {
        final tabBarHeight = tabBar.preferredSize.height;
        final fits = constraints.maxHeight >= tabBarHeight;
        return Visibility(
          visible: fits,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: OverflowBox(
            alignment: Alignment.topCenter,
            maxHeight: fits ? constraints.maxHeight : tabBarHeight,
            child: Column(
              children: [
                Material(color: Colors.transparent, child: tabBar),
                Expanded(child: TabBarView(children: [settings, account.page])),
              ],
            ),
          ),
        );
      },
    );
    final onSelected = onMusicAccountSelected;
    return DefaultTabController(
      length: 2,
      child: onSelected == null
          ? layout
          : _MusicAccountTabSelection(onSelected: onSelected, child: layout),
    );
  }
}

class _MusicAccountTabSelection extends StatefulWidget {
  const _MusicAccountTabSelection({
    required this.onSelected,
    required this.child,
  });

  final ValueChanged<bool> onSelected;
  final Widget child;

  @override
  State<_MusicAccountTabSelection> createState() =>
      _MusicAccountTabSelectionState();
}

class _MusicAccountTabSelectionState extends State<_MusicAccountTabSelection> {
  TabController? _tabs;
  bool _selected = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = DefaultTabController.of(context);
    if (_tabs == tabs) return;
    _tabs?.removeListener(_update);
    _tabs = tabs..addListener(_update);
    _update();
  }

  void _update() {
    final selected = _tabs?.index == 1;
    if (_selected == selected) return;
    _selected = selected;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _selected == selected) widget.onSelected(selected);
    });
  }

  @override
  void dispose() {
    _tabs?.removeListener(_update);
    if (_selected) {
      final onSelected = widget.onSelected;
      WidgetsBinding.instance.addPostFrameCallback((_) => onSelected(false));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _XeroxToggle extends StatefulWidget {
  const _XeroxToggle({
    required this.enabled,
    required this.onChanged,
    required this.label,
    required this.desktop,
    required this.contentPadding,
  });

  final bool enabled;
  final FutureOr<void> Function(bool enabled) onChanged;
  final String label;
  final bool desktop;
  final EdgeInsetsGeometry? contentPadding;

  @override
  State<_XeroxToggle> createState() => _XeroxToggleState();
}

class _XeroxToggleState extends State<_XeroxToggle> {
  static const _wordmarkHeight = 22.0;
  static const _wordmarkWidth = _wordmarkHeight * 256 / 92;

  bool? _pendingSelection;

  Future<void> _toggle() async {
    if (_pendingSelection != null) return;
    final enabled = !widget.enabled;
    setState(() => _pendingSelection = enabled);
    try {
      await widget.onChanged(enabled);
    } finally {
      if (mounted) setState(() => _pendingSelection = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _pendingSelection ?? widget.enabled;
    final theme = Theme.of(context);
    final density = widget.desktop
        ? VisualDensity.compact
        : ListTileTheme.of(context).visualDensity ?? theme.visualDensity;
    final face = selected ? 1.0 : 0.0;
    return Theme(
      data: theme.copyWith(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
      ),
      child: ListTile(
        key: const ValueKey('xerox-toggle'),
        dense: widget.desktop ? true : null,
        visualDensity: density.copyWith(
          vertical: (density.vertical - 1)
              .clamp(VisualDensity.minimumDensity, density.vertical)
              .toDouble(),
        ),
        contentPadding: widget.contentPadding,
        title: Align(
          alignment: AlignmentDirectional.centerStart,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: face, end: face),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 440),
            curve: Curves.easeInOutCubic,
            builder: (context, turn, _) {
              final facingActive = turn >= 0.5;
              // Swap faces edge-on so the wordmark stays readable on either side.
              final angle = math.pi * (facingActive ? turn - 1 : turn);
              return Transform(
                alignment: AlignmentDirectional.centerStart,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.0015)
                  ..rotateY(angle),
                transformHitTests: false,
                child: Image.asset(
                  'assets/branding/xerox_wordmark.png',
                  width: _wordmarkWidth,
                  height: _wordmarkHeight,
                  fit: BoxFit.contain,
                  color: facingActive ? AppColors.settingsAccent : Colors.white,
                  semanticLabel: widget.label,
                ),
              );
            },
          ),
        ),
        selected: selected,
        onTap: _toggle,
      ),
    );
  }
}
