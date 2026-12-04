// 文件职责：音乐源、媒体库、播放及切换流程。

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../services/music/directory_music_library.dart';
import '../../../services/extensions/extension_library.dart';
import '../../../services/music/music_models.dart';
import '../../../services/music/music_source_controller.dart';
import '../../../ui/dialogs/app_notification.dart';
import '../../../ui/theme/app_theme.dart';
import '../../../ui/theme/app_typography.dart';
import '../../../ui/widgets/app_selection_dot.dart';
import '../../../ui/widgets/settings_section_heading.dart';
import '../../extensions/extension_source_icon.dart';

/// 封装或定义音乐来源选择器相关类型与行为，负责音乐源、媒体库、播放及切换流程。
class MusicSourcePicker extends StatefulWidget {
  const MusicSourcePicker({
    super.key,
    required this.sources,
    this.leadingIconSize,
    this.sourceSwitching,
    this.onSourceSelection,
    this.prepareAudiusArtwork,
  });

  final MusicSourceController sources;
  final double? leadingIconSize;
  final ValueListenable<bool>? sourceSwitching;
  final Future<void> Function(Future<void> Function())? onSourceSelection;
  final Future<void> Function(List<ProviderAlbum>)? prepareAudiusArtwork;

  @override
  State<MusicSourcePicker> createState() => _MusicSourcePickerState();
}

class _MusicSourcePickerState extends State<MusicSourcePicker> {
  late void Function() _stopProblemListener;

  MusicSourceController get sources => widget.sources;

  @override
  void initState() {
    super.initState();
    _watchProblems();
  }

  @override
  void didUpdateWidget(covariant MusicSourcePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sources != sources) {
      _stopProblemListener();
      _watchProblems();
    }
  }

  void _watchProblems() {
    final source = sources;
    if (ExtensionLibrary.supported) {
      // The optional registry can be retried from Laboratory. Built-in sources
      // must remain available if preference storage is unavailable.
      source.extensions.restore().ignore();
    }
    MusicSourceProblem? previous;
    _stopProblemListener = effect(() {
      final folderFailed =
          source.localSelected.value &&
          source.directories?.state.value == DirectoryScanState.failed;
      final problem =
          source.problem.value ??
          (folderFailed ? MusicSourceProblem.scanFailed : null);
      if (problem == previous) return;
      previous = problem;
      if (problem == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && sources == source && previous == problem) {
          showMusicSourceProblem(context, problem);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  @override
  void dispose() {
    _stopProblemListener();
    super.dispose();
  }

  Future<void> _select(Future<void> Function() selection) =>
      widget.onSourceSelection?.call(selection) ?? selection();

  Future<void> _selectExtension(ExtensionLibrary library, String? id) async {
    try {
      await library.select(id);
    } catch (_) {
      if (mounted) {
        showAppNotification(
          context,
          type: AppNotificationType.error,
          message: AppLocalizations.of(context).extensionSettingsFailed,
        );
      }
    }
  }

  Future<void> _selectBuiltIn(
    bool Function() active,
    Future<void> Function() change,
  ) async {
    final library = ExtensionLibrary.supported ? sources.extensions : null;
    if (library != null) {
      // A tap can arrive while a saved extension selection is being restored.
      try {
        await library.restore();
      } catch (_) {
        // Built-in sources also work when the optional registry is unavailable.
      }
      if (!mounted) return;
    }
    if (library == null || library.selectedId.peek() == null) {
      await change();
      return;
    }
    if (!active()) await change();
    if (active()) await _selectExtension(library, null);
  }

  String _localMusicSummary(AppLocalizations l10n, List<ProviderAlbum> albums) {
    final singles = albums.where((album) => album.trackCount == 1).length;
    final albumCount = l10n.musicSourceAlbumCount(albums.length - singles);
    if (singles == 0) return albumCount;
    return '$albumCount · ${l10n.musicSourceSingleCount(singles)}';
  }

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      Widget buildPicker(bool switching) {
        final sources = widget.sources;
        final l10n = AppLocalizations.of(context);
        final iconSize = widget.leadingIconSize ?? IconTheme.of(context).size;
        final albums = sources.catalog.value;
        final busy = sources.busy.value;
        final audiusLoading = sources.audiusLoading.value;
        final selectionBlocked = busy || switching;
        final windows =
            !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
        final showLocal =
            !kIsWeb &&
            (sources.directories != null ||
                (!windows && sources.systemLibraryEnabled));
        final extensions = ExtensionLibrary.supported
            ? sources.extensions
            : null;
        final selectedExtension = extensions?.selectedId.value;
        final audiusSelected =
            selectedExtension == null && sources.audiusSelected;
        final localSelected =
            selectedExtension == null && sources.localSelected.value;
        final localAlbums = localSelected ? albums : null;
        final localHint = sources.systemLibraryEnabled
            ? l10n.musicSourceLocalHint
            : l10n.musicSourceDirectoryHint;
        final library = showLocal && localSelected ? sources.directories : null;
        final folderState = library?.state.value;
        final scanningFolders = folderState == DirectoryScanState.scanning;
        final demoSelected = selectedExtension == null && albums == null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!kIsWeb && !windows)
              ListTile(
                key: const ValueKey('music-source-apple-music'),
                leading: Icon(
                  PhosphorIcons.appleLogoFill,
                  size: iconSize,
                  color: Colors.white,
                ),
                title: Text(
                  'Apple Music',
                  style: AppTypography.inter(
                    fontSize:
                        Theme.of(context).textTheme.bodyLarge?.fontSize ?? 16,
                    color: const Color(0xFFFA2D55),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onTap: () {},
              ),
            ListTile(
              key: const ValueKey('music-source-audius'),
              selected: audiusSelected,
              leading: Image.asset(
                'assets/branding/audius_glyph_color.png',
                width: iconSize,
                height: iconSize,
                excludeFromSemantics: true,
              ),
              title: AppSelectionTitle(
                selected: audiusSelected,
                child: Text(
                  'Audius',
                  style: AppTypography.inter(
                    fontSize:
                        Theme.of(context).textTheme.bodyLarge?.fontSize ?? 16,
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              trailing: audiusLoading
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : null,
              onTap: selectionBlocked || audiusSelected
                  ? null
                  : () => _selectBuiltIn(
                      () => sources.audiusSelected,
                      () => sources.selectAudius(
                        prepareArtwork: widget.prepareAudiusArtwork,
                        transition: _select,
                      ),
                    ),
            ),
            if (showLocal) ...[
              SettingsSectionHeading(l10n.musicSourceDeviceGroup),
              ListTile(
                key: const ValueKey('music-source-local'),
                selected: localSelected,
                leading: Icon(PhosphorIcons.musicNotes, size: iconSize),
                title: AppSelectionTitle(
                  selected: localSelected,
                  child: Text(l10n.musicSourceLocal),
                ),
                subtitle: Text(
                  busy && !audiusLoading
                      ? l10n.musicSourceScanning
                      : localAlbums == null
                      ? localHint
                      : _localMusicSummary(l10n, localAlbums),
                  style: const TextStyle(color: Colors.white60),
                ),
                trailing: busy && !audiusLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : null,
                onTap: selectionBlocked
                    ? null
                    : () => _selectBuiltIn(
                        () => sources.localSelected.value,
                        () => _select(sources.selectLocal),
                      ),
              ),
              if (localSelected) ...[
                Padding(
                  padding: settingsItemPadding,
                  child: OutlinedButtonTheme(
                    data: OutlinedButtonThemeData(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        disabledForegroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white24),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                      ),
                    ),
                    child: Row(
                      spacing: 8,
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: Icon(
                              scanningFolders
                                  ? PhosphorIcons.x
                                  : PhosphorIcons.arrowsClockwise,
                              size: 18,
                            ),
                            label: Text(
                              scanningFolders
                                  ? l10n.musicCancelScan
                                  : l10n.musicSourceRescan,
                            ),
                            onPressed: scanningFolders
                                ? library?.cancel
                                : selectionBlocked
                                ? null
                                : sources.rescanLocal,
                          ),
                        ),
                        if (library != null)
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(
                                PhosphorIcons.folderSimplePlus,
                                size: 18,
                              ),
                              label: Text(l10n.musicAddDirectory),
                              onPressed: selectionBlocked
                                  ? null
                                  : () => sources.selectDirectories(add: true),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (library != null)
                  for (final folder in library.sources.value)
                    ListTile(
                      dense: true,
                      leading: Icon(PhosphorIcons.folderSimple, size: iconSize),
                      title: Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ),
              ],
            ],
            if (extensions != null &&
                extensions.enabled.value &&
                extensions.installed.value.isNotEmpty) ...[
              SettingsSectionHeading(l10n.extensionSources),
              for (final entry in extensions.installed.value)
                ListTile(
                  key: ValueKey('music-source-extension-${entry.id}'),
                  leading: ExtensionSourceIcon(entry.iconBytes, size: iconSize),
                  title: AppSelectionTitle(
                    selected: entry.id == selectedExtension,
                    child: Text(entry.name),
                  ),
                  selected: entry.id == selectedExtension,
                  onTap: selectionBlocked || entry.id == selectedExtension
                      ? null
                      : () => _selectExtension(extensions, entry.id),
                ),
            ],
            SettingsSectionHeading(l10n.musicSourceDemoGroup),
            ListTile(
              key: const ValueKey('music-source-mock'),
              selected: demoSelected,
              leading: Icon(PhosphorIcons.headphones, size: iconSize),
              title: AppSelectionTitle(
                selected: demoSelected,
                child: Text(l10n.musicSourceMock),
              ),
              onTap: selectionBlocked
                  ? null
                  : () => _selectBuiltIn(
                      () => sources.catalog.value == null,
                      () => _select(sources.selectMock),
                    ),
            ),
          ],
        );
      }

      final switching = widget.sourceSwitching;
      return switching == null
          ? buildPicker(false)
          : ValueListenableBuilder<bool>(
              valueListenable: switching,
              builder: (context, value, _) =>
                  SignalBuilder(builder: (_) => buildPicker(value)),
            );
    },
  );
}

void showMusicSourceProblem(BuildContext context, MusicSourceProblem problem) {
  final l10n = AppLocalizations.of(context);
  showAppNotification(
    context,
    type: AppNotificationType.error,
    message: switch (problem) {
      MusicSourceProblem.denied => l10n.musicSourceDenied,
      MusicSourceProblem.restricted => l10n.musicSourceRestricted,
      MusicSourceProblem.unavailable => l10n.musicSourceUnavailable,
      MusicSourceProblem.scanFailed => l10n.musicSourceScanFailed,
      MusicSourceProblem.audiusUnavailable => l10n.audiusUnavailable,
      MusicSourceProblem.audiusRateLimited => l10n.audiusRateLimited,
      MusicSourceProblem.audiusEmpty => l10n.audiusEmpty,
    },
  );
}
