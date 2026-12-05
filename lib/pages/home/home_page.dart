// 文件职责：页面状态组织与业务流程协调。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../storage/settings/album_movement_speed_preference.dart';
import '../../storage/settings/app_language_preference.dart';
import '../../storage/settings/canvas_perspective_preference.dart';
import '../../storage/settings/manual_rotation_preference.dart';
import '../../storage/settings/pocket_protection_preference.dart';
import '../../storage/settings/screensaver_delay_preference.dart';
import '../../storage/session/app_session_store.dart';
import '../../services/album_haptics.dart';
import '../../services/audio/musaic_audio_platform.dart';
import '../../services/cache_size.dart';
import '../../services/music/audius_music_provider.dart';
import '../../services/diagnostics/diagnostic_log.dart';
import '../../services/mock_album_cache.dart';
import '../../services/music/demo_music_provider.dart';
import '../../services/music/music_models.dart';
import '../../services/music/mobile_media_session.dart';
import '../../services/music/music_source_controller.dart';
import '../../l10n/generated/app_localizations.dart';
import 'home_sheet.dart';
import '../../features/canvas/album_color_organization.dart';
import '../../features/canvas/album_grid_snapshot.dart';
import '../../features/canvas/canvas_perspective_setting.dart';
import '../../features/canvas/canvas_drift.dart';
import '../../features/canvas/canvas_resource_grid.dart';
import '../../features/canvas/curved_wall/curved_wall_controller.dart';
import '../../features/canvas/empty_album_background.dart';
import '../../features/canvas/home_album_layout_state.dart';
import '../../features/canvas/canvas_interaction_state.dart';
import '../../features/canvas/cover_wave_input_lock.dart';
import '../../features/canvas/album_canvas_viewport.dart';
import '../../features/canvas/playback_canvas_artwork.dart';
import '../../storage/settings/animated_covers_preference.dart';
import '../../features/canvas/portrait_tilt.dart';
import '../../features/artwork/pipeline/artwork_prefetch_scheduler.dart';
import '../../features/artwork/pipeline/artwork_pipeline.dart';
import '../../features/artwork/model/artwork_identity.dart';
import '../../features/artwork/model/artwork_request.dart';
import '../../features/artwork/mode/artwork_mode_controller.dart';
import '../../features/artwork/presentation/custom_artwork_menu.dart';
import '../../features/artwork/presentation/xerox_palette.dart';
import '../../features/artwork/presentation/album_color_family.dart';
import '../../features/artwork/presentation/artwork_accent.dart';
import '../../features/artwork/presentation/initial_artwork_scope.dart';
import '../../features/artwork/presentation/xerox_palette_picker.dart';
import '../../features/artwork/xerox/xerox_visible_artwork_planner.dart';
import '../../features/artwork/xerox/xerox_raster_cache.dart';
import '../../features/artwork/xerox/xerox_raster_request.dart';
import '../../features/cover_floor_lyrics/cover_floor_lyrics_feature.dart';
import '../../features/coverflow/album_coverflow.dart';
import '../../features/desktop_shortcuts/desktop_shortcuts.dart';
import '../../features/desktop_wallpaper/desktop_wallpaper.dart';
import '../../features/desktop_wallpaper/wallpaper_input_monitoring_dialog.dart';
import '../../features/settings/desktop_settings_window.dart';
import '../../features/layout/album_layout_transition.dart';
import '../../features/layout/layout_switch_overlay.dart';
import '../../features/music/playback/screensaver/now_playing_screensaver.dart';
import '../../features/onboarding/web_startup.dart';
import '../../ui/bottom_sheet/bottom_sheet.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../ui/transitions/source_tile_motion.dart';
import '../../features/music/transition/home_source_transition.dart';
import '../../features/music/playback/album_playback.dart';
import '../../features/music/catalog/album_catalog_mapper.dart';
import '../../features/music/catalog/source_canvas_catalog.dart';
import '../../features/session/session_checkpoint.dart';

/// 封装或定义首页音乐来源相关类型与行为，负责页面状态组织与业务流程协调。
enum _HomeMusicSource { mock, local, audius }

/// 封装或定义首页page相关类型与行为，负责页面状态组织与业务流程协调。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.albumCache,
    this.sources,
    this.language,
    this.pocketProtection,
    this.settingsWindow,
    this.sessionStore,
    this.initialSession,
    this.mediaSession,
  });

  final MusicSourceController? sources;
  final AppLanguagePreference? language;
  final PocketProtectionPreference? pocketProtection;
  final DesktopSettingsWindow? settingsWindow;
  final AppSessionStore? sessionStore;
  final AppSession? initialSession;
  final MobileMediaSession? mediaSession;

  final MockAlbumCache albumCache;

  @override
  State<HomePage> createState() => _HomePageState();
}

/// 封装或定义首页page状态相关类型与行为，负责页面状态组织与业务流程协调。
class _HomePageState extends State<HomePage> with TickerProviderStateMixin {
  final _webStartup = kIsWeb ? WebStartup() : null;
  bool _webStartupScheduled = false;
  bool _webStartupRevealed = false;
  final _haptics = AlbumHaptics();
  late final _playback = AlbumPlayback(mediaSession: widget.mediaSession);
  SessionCheckpoint? _session;
  String? _initialFocusedAlbum;
  DemoMusicProvider? _demoPlayback;
  DesktopShortcuts? _desktopShortcuts;
  final _manualRotation = ManualRotationPreference();
  final _screensaverDelay = ScreensaverDelayPreference();
  final _animatedCovers = AnimatedCoversPreference();
  final _floorLyrics = CoverFloorLyricsFeature.create();
  final _albumMovementSpeed = AlbumMovementSpeedPreference();
  final _canvasPerspectivePreference = CanvasPerspectivePreference();
  final _canvasPerspective = signal(Offset.zero);
  late final VoidCallback _stopManualRotationListener;
  late final _sources = widget.sources ?? MusicSourceController();
  late final VoidCallback _stopSourceListener;
  late final VoidCallback _stopStartupListener;
  late final AnimationController _layout;
  late final Animation<double> _layoutProgress;
  late final HomeSourceTransition _sourceTransition;
  late final ArtworkModeController _artworkMode;
  _HomeMusicSource _renderedSource = _HomeMusicSource.mock;
  bool _hasOrientation = false;
  Size? _portraitSize;
  Size? _landscapeFlowViewport;
  final _albumLayout = HomeAlbumLayoutState();
  final _albumColors = AlbumColorFamilyIndex();
  late final AlbumColorOrganization _colorOrganization = AlbumColorOrganization(
    _albumColors,
    onApplied: () => setState(() {
      _albumLayout.resetGrid();
      _albumLayout.selectedAlbum = null;
    }),
  );
  final _sourceCanvas = SourceCanvasCatalog();
  final _emptyAlbumBackground = GlobalKey<EmptyAlbumBackgroundState>();
  final _sourcePickerSelecting = ValueNotifier(false);
  late final _emptyBackgroundActivity = Listenable.merge([
    _sourcePickerSelecting,
    _sourceTransition.switching,
  ]);
  late final VoidCallback _stopCanvasListener;
  List<Map<String, dynamic>>? get _catalog => _sourceCanvas.visible;
  bool _catalogLoadFailed = false;
  bool _initialCatalogShown = false;
  final _cacheClearOperations = <CacheKind, Future<void>>{};

  Offset? get _staticCanvasAngle =>
      _canvasPerspectivePreference.mode.value == CanvasPerspectiveMode.fixed
      ? _canvasPerspective.value
      : null;

  Offset get _canvasBaseAngle => _staticCanvasAngle ?? Offset.zero;

  _HomeMusicSource get _currentSource => _sources.catalog.value == null
      ? _HomeMusicSource.mock
      : _sources.audiusSelected
      ? _HomeMusicSource.audius
      : _HomeMusicSource.local;

  /// 读取并恢复所需数据或资源，用于页面状态组织与业务流程协调。
  Future<List<Map<String, dynamic>>> _readCatalog(
    List<ProviderAlbum>? albums,
  ) => albums == null ? _mockAlbums : Future.value(mapProviderAlbums(albums));

  /// 应用选择并更新对应状态，用于页面状态组织与业务流程协调。
  Future<void> _applyCatalog(List<ProviderAlbum>? sourceAlbums) async {
    final albums = await _readCatalog(sourceAlbums);
    await _albumColors.restore();
    if (!mounted ||
        _sourceTransition.switching.value ||
        _artworkMode.preparing ||
        _artworkMode.isTransitioning) {
      return;
    }
    setState(() => _commitCatalog(albums, sourceAlbums, _currentSource));
  }

  void _commitCatalog(
    List<Map<String, dynamic>> albums,
    List<ProviderAlbum>? sourceAlbums,
    _HomeMusicSource source, {
    VoidCallback? retainColors,
  }) {
    final focused = _landscape && source == _renderedSource
        ? _focusedFlowAlbum
        : null;
    _sourceCanvas.base = albums;
    if (retainColors == null ||
        _sourceCanvas.hasPublications ||
        _sourceCanvas.isExtension) {
      _albumColors.retainAlbums(_catalog ?? const []);
    } else {
      retainColors();
    }
    _colorOrganization.retainAvailableFamilies();
    _bindPlayback(albums, sourceAlbums);
    _renderedSource = source;
    _curvedWall.returnToFlat();
    _albumLayout.clear();
    _restoreFlowFocus(_catalog, previous: focused);
  }

  void _bindPlayback(
    List<Map<String, dynamic>> albums,
    List<ProviderAlbum>? sourceAlbums,
  ) {
    final previous = _demoPlayback;
    final provider = _sources.provider;
    final demo = provider == null && sourceAlbums == null
        ? DemoMusicProvider(albums)
        : null;
    _demoPlayback = demo;
    _playback.bind(demo ?? provider, demo?.albums ?? sourceAlbums);
    _session?.restorePlayback((demo ?? provider)?.id);
    unawaited(previous?.dispose());
  }

  Future<void> _selectMusicSource(Future<void> Function() select) async {
    if (_sourceTransition.switching.value ||
        _sourceTransition.phase != null ||
        _artworkMode.preparing ||
        _artworkMode.isTransitioning) {
      return;
    }
    final sourceXeroxLeases = <XeroxRasterLease>[];
    _curvedWall.returnToFlat();
    final previousProvider = _sources.provider;
    final previousCatalog = _sources.catalog.value;
    _sourceTransition.switching.value = true;
    try {
      await select();
      if (!mounted) return;
      if (!identical(previousProvider, _sources.provider)) {
        if (kIsWeb) {
          _session?.switchWebSource(
            _sources.provider?.id ?? DemoMusicProvider.providerId,
          );
        } else {
          _session?.clearPlayback();
        }
        _initialFocusedAlbum = null;
      }
      final source = _currentSource;
      final sourceAlbums = _sources.catalog.value;
      final nextCatalog = await _readCatalog(sourceAlbums);
      await _albumColors.restore();
      if (!mounted) return;
      if (source == _renderedSource ||
          _reduceMotion ||
          _landscape ||
          _sourceCanvas.isExtension ||
          _sourceCanvas.hasPublications) {
        if (source == _renderedSource &&
            identical(sourceAlbums, previousCatalog)) {
          return;
        }
        setState(() => _commitCatalog(nextCatalog, sourceAlbums, source));
        return;
      }

      final target = _sourceCanvas.withoutRemovedAlbums(nextCatalog);
      final oldAlbums = _catalog ?? await _mockAlbums;
      if (!mounted) return;
      _sourceCanvas.base ??= oldAlbums;
      if (oldAlbums.isEmpty && target.isEmpty) {
        setState(() => _commitCatalog(nextCatalog, sourceAlbums, source));
        return;
      }
      final retainColors = _albumColors.prepareRetention(target);
      setState(() => _sourceTransition.preparing = true);
      _syncMotion();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final emptyBackground = oldAlbums.isEmpty
          ? _emptyAlbumBackground.currentState
          : null;
      final viewportSize =
          emptyBackground?.context.size ??
          _portraitSize ??
          MediaQuery.sizeOf(context);
      final emptyExit = emptyBackground?.planExit();
      final snapshot = AlbumGridSnapshot.capture(
        viewportSize,
        _transform.value,
      );
      if (source != _HomeMusicSource.audius) {
        if (_artworkMode.enabled) {
          sourceXeroxLeases.addAll(
            await _prepareSourceXerox(
              target,
              viewportSize,
              isActive: () => mounted,
            ),
          );
        } else {
          await _warmOriginalArtwork(
            albums: target,
            cells: snapshot.cells,
            isActive: () => mounted,
          );
        }
      }
      if (!mounted) return;
      final exit =
          emptyExit ??
          SourceTileMotion.exit(
            oldAlbums.isEmpty ? const [] : snapshot.cells,
            viewportSize,
          );
      final enter = SourceTileMotion.enter(
        target.isEmpty ? const [] : snapshot.cells,
      );
      if (exit.tiles.isEmpty && enter.tiles.isEmpty) {
        setState(() {
          _sourceTransition.preparing = false;
          _commitCatalog(
            nextCatalog,
            sourceAlbums,
            source,
            retainColors: retainColors,
          );
        });
        return;
      }
      await _sourceTransition.start(
        targetAlbums: target,
        exit: exit,
        enter: enter,
        artworkReady: source == _HomeMusicSource.audius
            ? _warmAudiusArtwork(
                target,
                snapshot,
                limit: snapshot.cells.length,
                budget: const Duration(milliseconds: 1600),
                retainedLeases: sourceXeroxLeases,
              )
            : null,
        onHandoff: (_) => _commitCatalog(
          nextCatalog,
          _sources.catalog.value,
          _currentSource,
          retainColors: retainColors,
        ),
      );
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.musicSourceTransitionFailed,
        error: error,
      );
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'music source transition',
        ),
      );
    } finally {
      for (final lease in sourceXeroxLeases) {
        lease.release();
      }
      if (mounted) {
        if (_sourceTransition.phase == null && _sourceTransition.preparing) {
          setState(() => _sourceTransition.preparing = false);
          _syncMotion();
        }
        _sourceTransition.switching.value = false;
      }
    }
  }

  Future<void> _prepareAudiusArtwork(List<ProviderAlbum> albums) async {
    final viewport = _portraitSize;
    if (!mounted || viewport == null || _landscape) return;

    await _warmAudiusArtwork(
      mapProviderAlbums(albums),
      AlbumGridSnapshot.capture(viewport, _transform.value),
      limit: 4,
      budget: const Duration(milliseconds: 500),
    );
  }

  Future<void> _warmAudiusArtwork(
    List<Map<String, dynamic>> target,
    AlbumGridSnapshot snapshot, {
    required int limit,
    required Duration budget,
    List<XeroxRasterLease>? retainedLeases,
  }) async {
    final grid = CanvasResourceGrid(target);
    final cells = snapshot.leadingArtworkCells(
      albumCount: target.length,
      limit: limit,
      artworkAt: (row, column) => canvasArtworkKey(grid.at(row, column)),
    );
    if (cells.isEmpty) return;
    var waiting = true;
    bool isActive() => mounted && waiting;

    Future<void> prepare() async {
      if (_artworkMode.enabled) {
        final requests = await _buildXeroxRequests(
          target,
          cells,
          useLayout: false,
          isActive: isActive,
        );
        final leases = await _artworkMode.scheduler.prepare(
          requests,
          isActive: isActive,
          allowFailures: true,
        );
        if (retainedLeases != null && isActive()) {
          retainedLeases.addAll(leases);
        } else {
          for (final lease in leases) {
            lease.release();
          }
        }
        return;
      }

      await _warmOriginalArtwork(
        albums: target,
        cells: cells,
        isActive: isActive,
      );
    }

    try {
      await prepare().timeout(budget, onTimeout: () {});
    } catch (_) {
      // The catalog is usable even when some covers cannot be prepared.
    } finally {
      waiting = false;
    }
  }

  Future<List<XeroxRasterLease>> _prepareSourceXerox(
    List<Map<String, dynamic>> albums,
    Size viewport, {
    required bool Function() isActive,
  }) async {
    final scale = _transform.value.getColumn(0).length;
    final snapshot = AlbumGridSnapshot.capture(
      viewport,
      _transform.value,
      overscan:
          PortraitTilt.overscan(viewport, baseAngle: _canvasBaseAngle) +
          albumGridExtent * scale,
    );
    final requests = await _buildXeroxRequests(
      albums,
      snapshot.cells,
      useLayout: false,
      isActive: isActive,
    );
    return _artworkMode.scheduler.prepare(requests, isActive: isActive);
  }

  /// 协调动画进度与状态过渡，用于页面状态组织与业务流程协调。
  Widget _animateSourceTile(int row, int column, Widget child) =>
      _sourceTransition.animateTile(
        row,
        column,
        child,
        scale: () => _transform.value.getColumn(0).length,
        viewport: (context) => _portraitSize ?? MediaQuery.sizeOf(context),
        tileSize: albumGridExtent,
      );

  /// 协调动画进度与状态过渡，用于页面状态组织与业务流程协调。
  Widget _animateCanvasTile(int row, int column, Widget child) {
    if (_sourceTransition.phase != null) {
      return _animateSourceTile(row, column, child);
    }
    return _artworkMode.animateTile(
      row,
      column,
      child,
      scale: () => _transform.value.getColumn(0).length,
      viewport: (context) => _portraitSize ?? MediaQuery.sizeOf(context),
      tileSize: albumGridExtent,
    );
  }

  /// 将视口中的专辑映射为通用 ArtworkRequest，再交给资源层预热。
  Future<void> _warmOriginalArtwork({
    required List<Map<String, dynamic>> albums,
    required List<({int row, int column, Rect rect})> cells,
    required bool Function() isActive,
  }) async {
    if (albums.isEmpty || cells.isEmpty) return;
    final grid = CanvasResourceGrid(albums);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final requests = <ArtworkRequest>[];
    for (final cell in cells) {
      final album = grid.at(cell.row, cell.column);
      final source = album['asset'] as String;
      final rawIdentity = album['id'] as String?;
      final rawVersion = album['artworkVersion'] as String?;
      requests.add(
        ArtworkRequest(
          source: source,
          identity: rawIdentity == null ? null : ArtworkIdentity(rawIdentity),
          version: rawVersion == null ? null : ArtworkVersion(rawVersion),
          targetSize: const Size.square(albumGridExtent),
          fixedResolution: albumCanvasArtworkResolution,
          devicePixelRatio: dpr,
          fit: BoxFit.cover,
        ),
      );
    }
    await const ArtworkPrefetchScheduler().warm(
      requests: requests,
      directory: _sources.directories,
      context: context,
      isActive: isActive,
    );
  }

  /// 创建并组装所需对象或界面结构，用于页面状态组织与业务流程协调。
  Future<List<XeroxRasterRequest>> _buildXeroxRequests(
    List<Map<String, dynamic>> albums,
    List<({int row, int column, Rect rect})> cells, {
    required bool useLayout,
    bool includeSelected = false,
    bool Function()? isActive,
  }) async {
    if (albums.isEmpty) return const [];
    final grid = useLayout ? null : CanvasResourceGrid(albums);
    Map<String, dynamic> albumAt(int row, int column) =>
        grid?.at(row, column) ?? _albumLayout.albumAt(row, column, albums);
    String? selectedAsset;
    ArtworkIdentity? selectedIdentity;
    ArtworkVersion? selectedVersion;
    if (includeSelected) {
      final selected = _albumLayout.selectedAlbum;
      if (selected != null) {
        final selectedAlbum = _albumLayout.albumAt(
          selected.$1,
          selected.$2,
          albums,
        );
        selectedAsset = selectedAlbum['asset'] as String;
        final rawIdentity = selectedAlbum['id'] as String?;
        selectedIdentity = rawIdentity == null
            ? null
            : ArtworkIdentity(rawIdentity);
        final rawVersion = selectedAlbum['artworkVersion'] as String?;
        selectedVersion = rawVersion == null
            ? null
            : ArtworkVersion(rawVersion);
      }
    }

    return const XeroxVisibleArtworkPlanner().build(
      cells: cells,
      viewport: _portraitSize ?? MediaQuery.sizeOf(context),
      scale: _transform.value.getColumn(0).length,
      tileExtent: albumGridExtent,
      fixedResolution: albumCanvasArtworkResolution,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      assetAt: (row, column) => albumAt(row, column)['asset'] as String,
      identityAt: (row, column) {
        final album = albumAt(row, column);
        final rawIdentity = album['id'] as String?;
        return rawIdentity == null ? null : ArtworkIdentity(rawIdentity);
      },
      versionAt: (row, column) {
        final album = albumAt(row, column);
        final rawVersion = album['artworkVersion'] as String?;
        return rawVersion == null ? null : ArtworkVersion(rawVersion);
      },
      resolveArtwork: (request) => ArtworkPipeline.instance.resolve(
        request,
        directories: _sources.directories,
      ),
      selectedAsset: selectedAsset,
      selectedIdentity: selectedIdentity,
      selectedVersion: selectedVersion,
      isActive: isActive,
    );
  }

  bool get _artworkChangeBlocked =>
      _artworkMode.preparing ||
      _artworkMode.isTransitioning ||
      _paletteChangeBlocked;

  bool get _paletteChangeBlocked =>
      _sourceTransition.switching.value ||
      _sourceTransition.phase != null ||
      _layout.isAnimating ||
      _landscape;

  void _selectXeroxPalette(XeroxPalette palette) {
    if (_paletteChangeBlocked) return;
    _artworkMode.selectPalette(
      selection: palette,
      readViewport: _readXeroxPaletteViewport,
    );
  }

  XeroxPaletteViewport? _readXeroxPaletteViewport() {
    if (_paletteChangeBlocked) return null;
    final viewport = _portraitSize ?? MediaQuery.sizeOf(context);
    final visibleCells = _catalog?.isNotEmpty == true
        ? AlbumGridSnapshot.capture(viewport, _transform.value).cells
        : const <({int row, int column, Rect rect})>[];
    return (
      visibleCells: visibleCells,
      viewport: viewport,
      reduceMotion: _reduceMotion,
    );
  }

  Future<void> _setXeroxMode(bool enabled) async {
    if (enabled == _artworkMode.enabled || _artworkChangeBlocked) {
      return;
    }

    _curvedWall.returnToFlat();
    _artworkMode.beginPreparation();
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;

      // 用户第一次点击 Xerox 时，内置演示专辑目录可能尚未
      // 完成加载；因此需要先解析目录，再捕获
      // 当前视口，确保过渡流程能为真正可见的封面准备资源。
      if (_catalog == null && !_sourceCanvas.isExtension) {
        final demo = await _mockAlbums;
        if (!mounted) return;
        _sourceCanvas.base ??= demo;
      }
      final albums = _catalog ?? const <Map<String, dynamic>>[];
      final viewport = _portraitSize ?? MediaQuery.sizeOf(context);
      final visibleSnapshot = AlbumGridSnapshot.capture(
        viewport,
        _transform.value,
      );
      // Online covers are processed by the artwork view as they arrive.
      // An unavailable Audius cover must not block the whole mode change.
      var requests = const <XeroxRasterRequest>[];
      if (_currentSource != _HomeMusicSource.audius) {
        final scale = _transform.value.getColumn(0).length;
        final preparationSnapshot = AlbumGridSnapshot.capture(
          viewport,
          _transform.value,
          overscan:
              PortraitTilt.overscan(viewport, baseAngle: _canvasBaseAngle) +
              albumGridExtent * scale,
        );
        requests = await _buildXeroxRequests(
          albums,
          preparationSnapshot.cells,
          useLayout: true,
          includeSelected: true,
          isActive: () => mounted,
        );
      }
      if (!mounted) return;

      await _artworkMode.apply(
        enabled: enabled,
        requests: requests,
        visibleCells: albums.isEmpty ? const [] : visibleSnapshot.cells,
        viewport: viewport,
        reduceMotion: _reduceMotion,
        context: context,
      );
      if (mounted && _artworkMode.enabled == enabled) {
        diagnosticLog.record(
          enabled
              ? DiagnosticEvent.xeroxEnabled
              : DiagnosticEvent.xeroxDisabled,
        );
      }
    } catch (error, stack) {
      diagnosticLog.record(DiagnosticEvent.xeroxTransitionFailed, error: error);
      if (_artworkMode.preparing) _artworkMode.cancelPreparation();
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'Xerox mode transition',
        ),
      );
    } finally {
      if (mounted && _artworkMode.preparing && !_artworkMode.isTransitioning) {
        _artworkMode.cancelPreparation();
      }
    }
  }

  void _onWaveChanged() {
    if (!_interaction.waveZoomActive && _pendingLandscape != null) {
      setState(_syncMotion);
    }
  }

  void _syncMotion() {
    final pendingLandscape = _pendingLandscape;
    if (!_interaction.waveZoomActive &&
        !_artworkMode.preparing &&
        !_artworkMode.isTransitioning &&
        pendingLandscape != null) {
      _pendingLandscape = null;
      if (pendingLandscape != _landscape) {
        _updateLayout(pendingLandscape);
        return;
      }
    }
    final animating = _layout.isAnimating;
    unawaited(_haptics.setActive(_landscape && !animating));
    if (_landscape ||
        _reduceMotion ||
        animating ||
        _sourceTransition.preparing ||
        _sourceTransition.phase != null ||
        _artworkMode.preparing ||
        _artworkMode.phase != null) {
      _ticker.stop();
      _interaction.cancelFocus();
      _drift.lastTick = null;
    } else if (!_ticker.isActive) {
      _drift.lastTick = null;
      _ticker.start();
    }
  }

  final _transform = TransformationController();
  late final _curvedWall = CurvedWallController(_transform);
  late final Ticker _ticker;
  final _drift = CanvasDrift();
  late final _interaction = CanvasInteractionState(_drift);
  bool _reduceMotion = false;
  bool _desktopWallpaperEnabled = false;
  PageRoute<void>? _keyboardShortcutsRoute;
  bool _landscape = false;
  bool _lastAutomaticLandscape = false;
  bool? _manualLayout;
  bool? _pendingLandscape;

  bool get _automaticLandscape =>
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS) &&
      MediaQuery.orientationOf(context) == Orientation.landscape;

  CanvasCheckpoint _readCanvasCheckpoint() {
    final matrix = _transform.value;
    return (
      scale: matrix.getColumn(0).length,
      x: matrix.entry(0, 3),
      y: matrix.entry(1, 3),
      perspective: _canvasPerspective.value,
      coverFlow: _manualLayout,
      focusedAlbum: _landscape
          ? _initialFocusedAlbum ?? _focusedFlowAlbum
          : null,
    );
  }

  String? _albumSessionId(Map<String, dynamic>? album) =>
      (album?['id'] ?? album?['asset']) as String?;

  String? get _focusedFlowAlbum {
    final albums = _albumLayout.flowAlbums ?? _catalog;
    if (albums == null || albums.isEmpty) return null;
    return _albumSessionId(
      albums[_albumLayout.flowPosition.round() % albums.length],
    );
  }

  void _restoreFlowFocus(
    List<Map<String, dynamic>>? albums, {
    String? previous,
  }) {
    final saved = _initialFocusedAlbum ?? previous;
    if (saved == null || albums == null || albums.isEmpty) return;
    _initialFocusedAlbum = null;
    final index = albums.indexWhere((album) => _albumSessionId(album) == saved);
    if (index >= 0) _albumLayout.flowPosition = index.toDouble();
  }

  Future<void> _removeCanvasAlbum(Map<String, dynamic> album) async {
    final focused = _focusedFlowAlbum;
    if (await _sourceCanvas.removeAlbum(album) && mounted) {
      _refreshCanvasCatalog(focused);
    }
  }

  void _refreshCanvasCatalog(String? focused) {
    setState(() {
      _albumLayout.clear();
      _interaction.resetForLayoutChange();
      _albumColors.retainAlbums(_catalog ?? const []);
      _colorOrganization.retainAvailableFamilies();
      _restoreFlowFocus(_catalog, previous: focused);
    });
  }

  @override
  void initState() {
    super.initState();
    _interaction.wavePlaying.addListener(_onWaveChanged);
    if (widget.initialSession?.canvas case final canvas?) {
      final scale = canvas.scale.clamp(
        AlbumCanvasViewport.minScale,
        AlbumCanvasViewport.maxScale,
      );
      // InteractiveViewer clamps the largest of all three axes when pinching.
      _transform.value = Matrix4.diagonal3Values(scale, scale, scale)
        ..setEntry(0, 3, canvas.x)
        ..setEntry(1, 3, canvas.y);
      _manualLayout = canvas.coverFlow;
      _canvasPerspective.value = PortraitTilt.limitBaseAngle(
        canvas.perspective,
      );
      _initialFocusedAlbum = canvas.focusedAlbum;
    }
    if (widget.sessionStore case final store?) {
      _session = SessionCheckpoint(
        store: store,
        initial: widget.initialSession,
        playback: _playback,
        readCanvas: _readCanvasCheckpoint,
      );
    }
    unawaited(_albumColors.restore());
    if (DesktopShortcuts.isAvailable) {
      _desktopShortcuts = DesktopShortcuts(_playback);
    }
    DesktopWallpaper.setHandlers(
      onPrepare: _prepareDesktopWallpaper,
      onRestore: _restoreDesktopWallpaperControls,
    );
    _ticker = createTicker(_advance);
    _layout = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _layoutProgress = _layout.drive(CurveTween(curve: Curves.easeInOutCubic));
    _artworkMode = ArtworkModeController(
      vsync: this,
      isMounted: () => mounted,
      notifyChanged: () => setState(() {}),
      onMotionChanged: _syncMotion,
    );
    _sourceTransition = HomeSourceTransition(
      vsync: this,
      isMounted: () => mounted,
      notifyChanged: () => setState(() {}),
      onMotionChanged: _syncMotion,
    );
    _layout.addStatusListener((status) {
      if (!mounted) return;
      _syncMotion();
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        setState(() {});
      }
    });
    _playback.onError = () {
      if (!mounted) return;
      showAppNotification(
        context,
        message: AppLocalizations.of(context).musicPlaybackFailed,
        type: AppNotificationType.error,
      );
    };
    final initialCatalog = _sources.catalog.value;
    _renderedSource = _currentSource;
    _sourceCanvas.base = initialCatalog == null
        ? null
        : mapProviderAlbums(initialCatalog);
    _playback.bind(_sources.provider, initialCatalog);
    _session?.restorePlayback(_sources.provider?.id);
    _restoreFlowFocus(_catalog);
    _stopCanvasListener = _sourceCanvas.watch(_sources, () {
      if (mounted) _refreshCanvasCatalog(_focusedFlowAlbum);
    });
    List<ProviderAlbum>? lastCatalog = initialCatalog;
    _stopSourceListener = _sources.catalog.subscribe((albums) {
      if (!mounted || identical(albums, lastCatalog)) return;
      lastCatalog = albums;
      if (_sourceTransition.switching.value) return;
      unawaited(_applyCatalog(albums));
    });
    _stopStartupListener = _sources.startup.subscribe((startup) {
      if (mounted &&
          startup == MusicSourceStartup.ready &&
          _sourceCanvas.base == null &&
          _sources.catalog.value == null) {
        unawaited(_loadInitialCatalog(_currentSource));
      }
    });
    _stopManualRotationListener = _manualRotation.enabled.subscribe((enabled) {
      if (enabled || _manualLayout == null) return;
      setState(() {
        _manualLayout = null;
        _updateLayout(_automaticLandscape);
      });
    });
    unawaited(_manualRotation.restore());
    unawaited(_screensaverDelay.restore());
    unawaited(_animatedCovers.restore());
    unawaited(_albumMovementSpeed.restore());
    unawaited(_canvasPerspectivePreference.restore());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_haptics.prepare());
    });
  }

  void _trackKeyboardShortcutsRoute(PageRoute<void> route) {
    _keyboardShortcutsRoute = route;
    unawaited(
      route.completed.whenComplete(() {
        if (identical(_keyboardShortcutsRoute, route)) {
          _keyboardShortcutsRoute = null;
        }
      }),
    );
  }

  Future<bool> _prepareDesktopWallpaper(bool needsInputMonitoringNotice) async {
    if (_desktopWallpaperEnabled) return false;
    if (_keyboardShortcutsRoute case final route? when route.isCurrent) {
      if (!SchedulerBinding.instance.framesEnabled) return false;
      route.navigator!.pop();
      await route.completed;
      if (!mounted) return false;
      await BottomSheetScope.maybeOf(context)?.dismissAll();
      if (!mounted) return false;
    }
    if (ModalRoute.isCurrentOf(context) == false ||
        BottomSheetScope.maybeOf(context)?.sheetStore.snapshot.isPresented ==
            true) {
      return false;
    }
    if (needsInputMonitoringNotice) {
      if (!await confirmWallpaperInputMonitoring(context) || !mounted) {
        return false;
      }
    }
    setState(() {
      _curvedWall.returnToFlat();
      _desktopWallpaperEnabled = true;
      _interaction.cancelFocus();
      _albumLayout.selectedAlbum = null;
      _interaction.resetForLayoutChange();
    });
    if (SchedulerBinding.instance.framesEnabled) {
      await SchedulerBinding.instance.endOfFrame;
    }
    return mounted;
  }

  void _restoreDesktopWallpaperControls() {
    setState(() {
      _desktopWallpaperEnabled = false;
      _albumLayout.selectedAlbum = null;
      _interaction.cancelFocus();
      _interaction.selectionPaused = false;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    final automaticLandscape = _automaticLandscape;
    if (automaticLandscape) {
      final viewport = MediaQuery.paddingOf(context)
          .deflateSize(MediaQuery.sizeOf(context));
      // Keep the landscape strip in place if an artwork effect delays rotation.
      if (!viewport.isEmpty) _landscapeFlowViewport = viewport;
    }
    if (automaticLandscape != _lastAutomaticLandscape) {
      _lastAutomaticLandscape = automaticLandscape;
      _manualLayout = null;
    }
    _updateLayout(_manualLayout ?? automaticLandscape);
  }

  /// 更新相关状态并同步依赖方，用于页面状态组织与业务流程协调。
  void _updateLayout(bool landscape) {
    if (_hasOrientation &&
        (_interaction.waveZoomActive ||
            _artworkMode.preparing ||
            _artworkMode.isTransitioning)) {
      _pendingLandscape = landscape;
      return;
    }
    if (!_hasOrientation) {
      _hasOrientation = true;
      _landscape = landscape;
      _layout.value = landscape ? 1 : 0;
    } else if (landscape != _landscape) {
      _curvedWall.returnToFlat();
      final reversing = _layout.isAnimating;
      _landscape = landscape;
      diagnosticLog.record(
        landscape
            ? DiagnosticEvent.coverFlowShown
            : DiagnosticEvent.canvasShown,
      );
      _interaction.resetForLayoutChange();
      final catalog = _catalog;
      final organized = catalog == null
          ? null
          : _colorOrganization.organize(catalog);
      final colorOrganized = organized?.isNotEmpty == true;
      final canvasAlbums = colorOrganized ? organized : catalog;
      _albumLayout.colorOrganized = colorOrganized;
      final viewport =
          (landscape ? _portraitSize : null) ?? MediaQuery.sizeOf(context);
      final angle = _canvasBaseAngle;
      final overscan = angle == Offset.zero
          ? 0.0
          : PortraitTilt.overscan(viewport, baseAngle: angle);
      if (landscape && !reversing) {
        _albumLayout.prepareExpansion(
          catalog,
          _portraitSize,
          _transform.value,
          canvasAlbums: canvasAlbums,
          overscan: overscan,
        );
      }
      if (!landscape && !reversing) {
        _albumLayout.prepareCollapse(
          catalog,
          MediaQuery.sizeOf(context),
          _transform.value,
          playingAsset: _playback.asset,
          playingTitle: _playback.title,
          canvasAlbums: canvasAlbums,
          overscan: overscan,
        );
      }
      if (_reduceMotion || _albumLayout.snapshot == null) {
        _layout.value = landscape ? 1 : 0;
      } else if (landscape) {
        _layout.forward();
      } else {
        _layout.reverse();
      }
    } else if (_reduceMotion && _layout.isAnimating) {
      _layout.value = landscape ? 1 : 0;
    }
    _syncMotion();
  }

  /// 执行当前模块中的advance操作，用于页面状态组织与业务流程协调。
  void _advance(Duration elapsed) {
    _curvedWall.advance(elapsed);
    _interaction.advanceFocus(elapsed, _transform);
    _drift.advance(
      elapsed,
      _transform,
      movementRate: _albumMovementSpeed.rate,
      enabled:
          !_curvedWall.active.value &&
          !_interaction.touching &&
          _interaction.pressedPointers.isEmpty &&
          !_interaction.selectionPaused &&
          !_interaction.waveZoomActive &&
          !(_desktopWallpaperEnabled && _albumLayout.selectedAlbum != null) &&
          !customArtworkMenuVisible.value &&
          !_sourceTransition.preparing &&
          _sourceTransition.phase == null &&
          !_artworkMode.preparing &&
          _artworkMode.phase == null &&
          !_reduceMotion &&
          !_landscape,
    );
  }

  bool _isHomeIdleForUpdate() =>
      (!kIsWeb || _webStartupRevealed) &&
      _sources.startup.value == MusicSourceStartup.ready &&
      (_catalog != null ||
          _catalogLoadFailed ||
          _sourceCanvas.loadError != null) &&
      !_desktopWallpaperEnabled &&
      !_layout.isAnimating &&
      !_sourcePickerSelecting.value &&
      !_sourceTransition.switching.value &&
      !_sourceTransition.preparing &&
      _sourceTransition.phase == null &&
      !_artworkMode.preparing &&
      !_artworkMode.isTransitioning &&
      !_curvedWall.active.value &&
      !_interaction.touching &&
      _interaction.pressedPointers.isEmpty &&
      !_interaction.selectionPaused &&
      !_interaction.waveZoomActive &&
      !customArtworkMenuVisible.value &&
      _cacheClearOperations.isEmpty;

  Future<void> _clearCaches(Set<CacheKind> kinds) async {
    await Future.wait([
      for (final kind in kinds)
        _cacheClearOperations[kind] ??= _clearCache(kind).whenComplete(() {
          _cacheClearOperations.remove(kind);
        }),
    ]);
  }

  Future<void> _clearCache(CacheKind kind) async {
    switch (kind) {
      case CacheKind.music:
        await Future.wait([
          clearMusaicAudioCaches(),
          AudiusMusicProvider.clearAudioCache(),
        ]);
      case CacheKind.artwork:
        ArtworkAccent.clearCache();
        await Future.wait([
          ArtworkPipeline.instance.clearCaches(),
          if (widget.mediaSession case final session?)
            session.clearArtworkCache(),
          _sources.clearArtworkCache(),
        ]);
    }
  }

  void _locateCurrentAlbum() {
    final catalog = _catalog;
    final viewport = _portraitSize;
    final title = _playback.title;
    if (catalog == null ||
        viewport == null ||
        title == null ||
        _landscape ||
        _layout.isAnimating ||
        _sourceTransition.switching.value ||
        _artworkMode.preparing ||
        _artworkMode.isTransitioning) {
      return;
    }
    final id = _playback.currentCanvasAlbumId;
    final asset = _playback.asset;
    final album = catalog
        .where(
          (album) => id != null
              ? (album['id'] ?? album['asset']) == id
              : album['asset'] == asset && album['title'] == title,
        )
        .firstOrNull;
    if (album == null) return;

    final organized = _colorOrganization.revealAlbum(catalog, album);
    final onFloor = _curvedWall.active.value;
    final viewportCenter = viewport.center(Offset.zero);
    setState(() {
      _albumLayout.colorOrganized = organized.isNotEmpty;
      final cell = _albumLayout.locateAlbum(
        album,
        organized.isNotEmpty ? organized : catalog,
        onFloor ? _curvedWall.sceneCenter : _transform.toScene(viewportCenter),
      );
      final target = albumGridRect(cell).center;
      _albumLayout.selectedAlbum = onFloor ? cell : null;
      if (onFloor) {
        _interaction.cancelFocus();
        _curvedWall.centerOn(target, animate: !_reduceMotion);
      } else {
        _interaction.centerOn(
          target,
          viewportCenter,
          _transform,
          animate: !_reduceMotion,
        );
      }
    });
  }

  @override
  void dispose() {
    _session?.dispose();
    _curvedWall.dispose();
    unawaited(_desktopShortcuts?.dispose());
    DesktopWallpaper.clearHandlers();
    unawaited(_haptics.dispose());
    _stopCanvasListener();
    _stopSourceListener();
    _stopStartupListener();
    _stopManualRotationListener();
    _manualRotation.dispose();
    _screensaverDelay.dispose();
    _animatedCovers.dispose();
    _floorLyrics?.dispose();
    _albumMovementSpeed.dispose();
    _canvasPerspectivePreference.dispose();
    _canvasPerspective.dispose();
    _playback.dispose();
    unawaited(_demoPlayback?.dispose());
    _colorOrganization.dispose();
    _albumColors.dispose();
    if (widget.sources == null) {
      unawaited(
        _sources.dispose().catchError((Object error) {
          debugPrint('Music source disposal failed: $error');
        }),
      );
    }
    _layout.dispose();
    _sourcePickerSelecting.dispose();
    _sourceTransition.dispose();
    _artworkMode.dispose();
    _ticker.dispose();
    _interaction.wavePlaying.removeListener(_onWaveChanged);
    _interaction.dispose();
    _transform.dispose();
    super.dispose();
  }

  late final Future<List<Map<String, dynamic>>> _mockAlbums = widget.albumCache
      .load();

  Future<void> _loadInitialCatalog(_HomeMusicSource source) async {
    bool isCurrent() =>
        mounted &&
        _sourceCanvas.base == null &&
        _sources.catalog.value == null &&
        _currentSource == source &&
        _sources.startup.value == MusicSourceStartup.ready;
    try {
      final albums = await _mockAlbums;
      if (isCurrent()) {
        setState(() {
          _bindPlayback(albums, null);
          _sourceCanvas.base = albums;
          _renderedSource = source;
          _restoreFlowFocus(_catalog);
        });
      }
    } catch (_) {
      if (isCurrent()) setState(() => _catalogLoadFailed = true);
    }
  }

  void _revealWebStartup() {
    final startup = _webStartup;
    if (startup == null || _webStartupScheduled) return;
    _webStartupScheduled = true;
    unawaited(
      startup.reveal(() {
        if (mounted) setState(() => _webStartupRevealed = true);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = defaultTargetPlatform;
    final canvas = Scaffold(
      backgroundColor: const Color(0xff000000),
      body: XeroxPaletteScope(
        notifier: _artworkMode.palette,
        child: SignalBuilder(
          builder: (context) {
            final content = _buildAlbums();
            if (kIsWeb || platform != TargetPlatform.android) return content;
            // Android samples the outermost pixels for its rotation backdrop.
            return DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border.all(
                  color: Colors.black,
                  width: 4 / MediaQuery.devicePixelRatioOf(context),
                ),
              ),
              child: content,
            );
          },
        ),
      ),
    );
    Widget homeSheet(
      ({Widget button, bool visible})? layoutSwitch,
    ) => HomeSheet(
      settingsWindow: widget.settingsWindow,
      isHomeIdleForUpdate: _isHomeIdleForUpdate,
      enabled:
          !_desktopWallpaperEnabled && !_landscape && !_lastAutomaticLandscape,
      playbackReady: _landscapeFlowViewport == null || !_layout.isAnimating,
      playbackIntroReady:
          !_interaction.waveZoomActive &&
          (!kIsWeb || (_webStartupRevealed && _catalog?.isNotEmpty == true)),
      sources: _sources,
      playback: _playback,
      onLocatePlayingAlbum: _locateCurrentAlbum,
      desktopShortcuts: _desktopShortcuts,
      onKeyboardShortcutsOpened: _trackKeyboardShortcutsRoute,
      layoutSwitch: layoutSwitch,
      sourceSwitching: _sourceTransition.switching,
      onSourcePickerSelecting: (selecting) =>
          _sourcePickerSelecting.value = selecting,
      fadeSourcePickerOnSelection: _catalog?.isEmpty == true,
      onSourceSelection: _selectMusicSource,
      prepareAudiusArtwork: _prepareAudiusArtwork,
      language: widget.language,
      pocketProtection: widget.pocketProtection,
      manualRotation: _manualRotation,
      onClearCache: _clearCaches,
      screensaverDelay: _screensaverDelay,
      animatedCovers: _animatedCovers,
      coverFloorSettings: _floorLyrics?.settings,
      albumMovementSpeed: _albumMovementSpeed,
      canvasPerspective: CanvasPerspectiveSetting(
        preference: _canvasPerspectivePreference,
        angle: _canvasPerspective,
        onChanged: (angle) {
          _canvasPerspective.value = angle;
          _session?.captureCanvas();
        },
      ),
      curvedWall: _curvedWall,
      xeroxEnabled: _artworkMode.enabledListenable,
      onXeroxChanged: _setXeroxMode,
      colorIndex: _albumColors,
      colorOrganizeEnabled: _colorOrganization.enabledSelection,
      selectedColorFamily: _colorOrganization.familySelection,
      onColorOrganizeChanged: _colorOrganization.selectEnabled,
      onColorFamilySelected: _colorOrganization.selectFamily,
      xeroxPalettePicker: XeroxPalettePicker(
        selection: _artworkMode.paletteSelection,
        onChanged: _selectXeroxPalette,
      ),
      child: canvas,
    );
    return ValueListenableBuilder<bool>(
      valueListenable: _interaction.wavePlaying,
      builder: (_, playing, _) {
        final content = SignalBuilder(
          builder: (context) => LayoutSwitchOverlay(
            enabled: !_desktopWallpaperEnabled && _manualRotation.enabled.value,
            coverFlow: _landscape,
            screenLandscape: _lastAutomaticLandscape,
            holdOrientation: playing,
            onSwitch: () {
              if (_interaction.waveZoomActive ||
                  _lastAutomaticLandscape ||
                  _catalog == null ||
                  _catalog!.isEmpty) {
                return;
              }
              setState(() {
                _landscapeFlowViewport = null;
                _manualLayout = !_landscape;
                _updateLayout(_manualLayout!);
              });
              _session?.captureCanvas();
            },
            builder: (button, visible) => homeSheet(
              button == null ? null : (button: button, visible: visible),
            ),
          ),
        );
        return CoverWaveInputLock(
          active: playing,
          child: SignalBuilder(
            builder: (context) => NowPlayingScreensaver(
              playback: _playback,
              enabled:
                  !playing &&
                  !_landscape &&
                  !_desktopWallpaperEnabled &&
                  _screensaverDelay.enabled.value,
              idleDelay: Duration(seconds: _screensaverDelay.seconds.value),
              child: content,
            ),
          ),
        );
      },
    );
  }

  /// 创建并组装所需对象或界面结构，用于页面状态组织与业务流程协调。
  Widget _buildAlbums() {
    final startup = _sources.startup.value;
    final waitingForCatalog = kIsWeb || _initialCatalogShown
        ? const Center(child: CircularProgressIndicator())
        : const SizedBox.expand();
    final target = _sourceTransition.phase == SourceTransitionPhase.enter
        ? _sourceTransition.targetAlbums
        : null;
    if (_sourceCanvas.isExtension && _catalog == null) {
      if (_sourceCanvas.loadError == null) return waitingForCatalog;
      return Center(
        child: Text(AppLocalizations.of(context).albumCoversLoadFailed),
      );
    }
    final albums = _sourceCanvas.isExtension || _sourceCanvas.hasPublications
        ? _catalog
        : target ?? _catalog;
    if (albums != null) {
      _initialCatalogShown = true;
      final content = _buildAlbumContent(albums);
      final startup = _webStartup;
      if (startup == null) return content;
      _revealWebStartup();
      return InitialArtworkScope(artwork: startup.artwork, child: content);
    }
    if (startup == MusicSourceStartup.loadingAudius ||
        startup == MusicSourceStartup.loadingLocal) {
      final l10n = AppLocalizations.of(context);
      final audius = startup == MusicSourceStartup.loadingAudius;
      final message = switch (_sources.problem.value) {
        MusicSourceProblem.audiusEmpty => l10n.audiusEmpty,
        MusicSourceProblem.audiusRateLimited => l10n.audiusRateLimited,
        MusicSourceProblem.audiusUnavailable => l10n.audiusUnavailable,
        MusicSourceProblem.denied => l10n.musicSourceDenied,
        MusicSourceProblem.restricted => l10n.musicSourceRestricted,
        MusicSourceProblem.unavailable => l10n.musicSourceUnavailable,
        MusicSourceProblem.scanFailed => l10n.musicSourceScanFailed,
        _ => null,
      };
      if (message != null) {
        _revealWebStartup();
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              TextButton(
                onPressed: () => unawaited(
                  audius
                      ? _sources.selectAudius(restoreSavedSelection: true)
                      : _sources.selectLocal(),
                ),
                child: Text(l10n.retry),
              ),
            ],
          ),
        );
      }
    }
    if (_catalogLoadFailed) {
      _revealWebStartup();
      return Center(
        child: Text(AppLocalizations.of(context).albumCoversLoadFailed),
      );
    }
    return waitingForCatalog;
  }

  /// 创建并组装所需对象或界面结构，用于页面状态组织与业务流程协调。
  Widget _buildAlbumContent(List<Map<String, dynamic>> albums) {
    if (albums.isEmpty) {
      final phase = _sourceTransition.phase;
      if (phase == SourceTransitionPhase.handoff) {
        return const SizedBox.expand();
      }
      final exiting = phase == SourceTransitionPhase.exit;
      final loadingAudius = _sources.audiusLoading.value;
      return Stack(
        fit: StackFit.expand,
        children: [
          ListenableBuilder(
            listenable: _emptyBackgroundActivity,
            builder: (_, _) => EmptyAlbumBackground(
              key: _emptyAlbumBackground,
              cellSize: albumGridExtent * _transform.value.getColumn(0).length,
              paused:
                  _sourcePickerSelecting.value ||
                  _sourceTransition.switching.value ||
                  loadingAudius,
              exitTimeline: exiting ? _sourceTransition.timeline : null,
              exitMotions: exiting ? _sourceTransition.exitMotions : const {},
            ),
          ),
          if (!exiting)
            Center(
              child: Text(
                AppLocalizations.of(context).musicSourceEmpty,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
        ],
      );
    }
    final retainedLandscapeViewport = _lastAutomaticLandscape
        ? null
        : _landscapeFlowViewport;
    if (_layout.isAnimating && _albumLayout.snapshot != null) {
      return AlbumLayoutTransition(
        albums: _albumLayout.flowAlbums ?? albums,
        snapshot: _albumLayout.snapshot!,
        canvasPerspective: _staticCanvasAngle,
        position: _albumLayout.flowPosition,
        tilt: _albumLayout.flowTilt,
        gridOffset: _albumLayout.gridOffset,
        collapseReplacements: _albumLayout.collapseReplacements,
        progress: _layoutProgress,
        retainLandscapeAlignment: retainedLandscapeViewport != null,
        xerox: _artworkMode.enabled,
      );
    }
    if (_landscape) {
      return ValueListenableBuilder(
        valueListenable: customArtworkMenuVisible,
        builder: (_, menuVisible, flow) =>
            TickerMode(enabled: !menuVisible, child: flow!),
        child: AlbumCoverFlow(
          key: ValueKey(_sourceCanvas.removedAlbumCount),
          wallpaperKeys: _desktopWallpaperEnabled
              ? DesktopWallpaper.keys
              : null,
          albums: _albumLayout.flowAlbums ?? albums,
          haptics: _haptics,
          playback: _playback,
          onDeleteAlbum: _removeCanvasAlbum,
          xerox: _artworkMode.enabled,
          initialPosition: _albumLayout.flowPosition,
          wrapArtwork: widget.mediaSession == null || _sourceCanvas.isExtension
              ? null
              : _wrapPlaybackCanvas,
          initialTilt: _albumLayout.flowTilt,
          retainedLandscapeViewport: retainedLandscapeViewport,
          onMotionChanged: (position, tilt) {
            final focusChanged =
                _albumLayout.flowPosition.round() != position.round();
            _albumLayout.flowPosition = position;
            _albumLayout.flowTilt = tilt;
            if (focusChanged) _session?.scheduleCanvasCapture();
          },
        ),
      );
    }
    final organizedAlbums = _colorOrganization.organize(albums);
    final familyFilter = organizedAlbums.isEmpty
        ? null
        : _colorOrganization.family;
    _albumLayout.colorOrganized = organizedAlbums.isNotEmpty;
    final perspectiveMode = _canvasPerspectivePreference.mode.value;
    final canvas = AlbumCanvasViewport(
      wallpaperKeys: _desktopWallpaperEnabled ? DesktopWallpaper.keys : null,
      albums: organizedAlbums.isEmpty ? albums : organizedAlbums,
      layout: _albumLayout,
      transform: _transform,
      interaction: _interaction,
      playback: _playback,
      onDeleteAlbum: _removeCanvasAlbum,
      xerox: _artworkMode.enabled,
      tileMotionEnabled: _animatedCovers.enabled.value,
      shakeWaveEnabled: true,
      perspective: _canvasBaseAngle,
      perspectiveEnabled: perspectiveMode != CanvasPerspectiveMode.off,
      sensorEnabled: perspectiveMode == CanvasPerspectiveMode.sensor,
      curvedWall: _curvedWall,
      interactionBlocked:
          _sourceTransition.preparing ||
          _sourceTransition.phase != null ||
          _artworkMode.preparing ||
          _artworkMode.phase != null,
      sourceEntering:
          _renderedSource == _HomeMusicSource.audius &&
          _sourceTransition.phase == SourceTransitionPhase.enter,
      onViewportSizeChanged: (size) => _portraitSize = size,
      onViewportSettled: _session?.scheduleCanvasCapture,
      onTileSelected: (row, column) => setState(() {
        _albumLayout.selectedAlbum = (row, column);
        _interaction.pauseForSelection();
      }),
      animateSourceTile: _animateCanvasTile,
      artworkFamilyOf: (album) {
        final family = _albumColors.familyOf(album);
        return familyFilter == null || familyFilter == family ? family : null;
      },
      onArtworkAccent: (album, accent) => _albumColors.register(album, accent),
    );
    final artwork = _wrapPlaybackCanvas(canvas);
    return _floorLyrics?.wrapCanvas(
          artwork,
          wall: _curvedWall,
          playback: _playback,
        ) ??
        artwork;
  }

  Widget _wrapPlaybackCanvas(Widget canvas) {
    final session = widget.mediaSession;
    if (session == null || _sourceCanvas.isExtension) return canvas;
    return PlaybackCanvasArtwork(
      session: session,
      appearance: (
        _renderedSource,
        _artworkMode.enabled,
        _artworkMode.palette.value,
        _staticCanvasAngle,
      ),
      child: canvas,
    );
  }
}
