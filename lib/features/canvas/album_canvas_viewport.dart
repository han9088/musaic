// 文件职责：专辑墙无限画布的布局、视口与交互状态。

import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, listEquals;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:material_ui/material_ui.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../services/music/directory_music_library.dart';
import '../../ui/bottom_sheet/bottom_sheet.dart';
import '../artwork/artwork_renderer.dart';
import '../artwork/model/artwork_identity.dart';
import '../artwork/model/artwork_request.dart';
import '../artwork/presentation/album_color_family.dart';
import '../artwork/presentation/artwork_placeholder.dart';
import '../artwork/presentation/custom_artwork_menu.dart';
import '../artwork/presentation/custom_artwork_scope.dart';
import '../artwork/presentation/directory_artwork.dart';
import '../artwork/presentation/xerox_palette.dart';
import '../desktop_wallpaper/desktop_wallpaper.dart';
import '../music/catalog/album_catalog_mapper.dart';
import '../music/catalog/album_track_list.dart';
import '../music/playback/album_playback.dart';
import '../onboarding/first_use_gesture_guide.dart';
import 'album_artwork_atlas.dart';
import 'album_canvas.dart';
import 'album_cover_entrance.dart';
import 'album_sprite_canvas.dart';
import 'album_cover_popup.dart';
import 'album_grid_snapshot.dart';
import 'album_tile_motion.dart';
import 'album_tile_motion_artwork.dart';
import 'canvas_drift.dart';
import 'canvas_interaction_state.dart';
import 'canvas_tile_window.dart';
import 'cover_wave_shake.dart';
import 'cover_wave_zoom.dart';
import 'curved_wall/curved_wall_artwork.dart';
import 'curved_wall/curved_wall_controller.dart';
import 'curved_wall/curved_wall_view.dart';
import 'flat_lifted_album_copies.dart';
import 'home_album_layout_state.dart';
import 'portrait_tilt.dart';
import 'selected_album.dart';

typedef _CoverLift = ({
  AnimationController controller,
  Animation<double> scale,
  Animation<Offset> slide,
});

/// 封装或定义专辑画布视口相关类型与行为，负责专辑墙无限画布的布局、视口与交互状态。
class AlbumCanvasViewport extends StatefulWidget {
  const AlbumCanvasViewport({
    super.key,
    required this.albums,
    required this.layout,
    required this.transform,
    required this.interaction,
    required this.playback,
    required this.xerox,
    required this.interactionBlocked,
    this.sourceEntering = false,
    this.wallpaperKeys,
    required this.onViewportSizeChanged,
    required this.onTileSelected,
    required this.animateSourceTile,
    this.onArtworkAccent,
    this.artworkFamilyOf,
    this.tileMotionEnabled = false,
    this.shakeWaveEnabled = false,
    this.perspective = Offset.zero,
    this.perspectiveEnabled = true,
    this.sensorEnabled = true,
    this.curvedWall,
    this.onViewportSettled,
    this.onDeleteAlbum,
  });

  static bool useWidgetGridForBenchmark = false;
  static const minScale = 0.4;
  static const maxScale = 2.5;

  final List<Map<String, dynamic>> albums;
  final HomeAlbumLayoutState layout;
  final TransformationController transform;
  final CanvasInteractionState interaction;
  final AlbumPlayback playback;
  final bool xerox;
  final bool interactionBlocked;
  final bool sourceEntering;
  final Stream<WallpaperKey>? wallpaperKeys;
  final bool tileMotionEnabled;
  final bool shakeWaveEnabled;
  final Offset perspective;
  final bool perspectiveEnabled;
  final bool sensorEnabled;
  final CurvedWallController? curvedWall;
  final ValueChanged<Size> onViewportSizeChanged;
  final VoidCallback? onViewportSettled;
  final Future<void> Function(Map<String, dynamic> album)? onDeleteAlbum;
  final void Function(int row, int column) onTileSelected;
  final Widget Function(int row, int column, Widget child) animateSourceTile;
  final void Function(Map<String, dynamic> album, Color accent)?
  onArtworkAccent;
  final AlbumColorFamily? Function(Map<String, dynamic>)? artworkFamilyOf;

  @override
  State<AlbumCanvasViewport> createState() => _AlbumCanvasViewportState();
}

class _AlbumCanvasViewportState extends State<AlbumCanvasViewport>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  (int, int)? _popupCell;
  CanvasArtworkAtlas? _atlas;
  CanvasArtworkAtlas? _readyAtlas;
  List<Object?>? _atlasInput;
  final _atlasGeneration = ValueNotifier(0);
  bool _atlasRequested = false;
  int _risingCovers = 0;
  final _tileWindow = CanvasTileWindow();
  CanvasArtworkAtlas? _motionAtlas;
  Matrix4? _tiltProjection;
  Size _motionViewport = Size.zero;
  bool _routeVisible = false;
  bool _appResumed = true;
  bool _wallAvailabilityScheduled = false;
  BottomSheetSheetStore? _sheets;
  ({DirectoryMusicLibrary? library, int revision})? _motionDirectory;
  ImageConfiguration? _motionImageConfig;
  XeroxPalette? _motionPalette;
  int _motionGridGeneration = -1;
  bool _motionColorOrganized = false;
  final _waveShake = CoverWaveShake();
  CoverWaveZoom? _waveZoom;
  Completer<void>? _waveWaitingForCovers;
  StreamSubscription<UserAccelerometerEvent>? _waveSamples;
  bool _waveSensorUnavailable = false;
  late final _tileMotion = AlbumTileMotion(
    vsync: this,
    albumAt: (cell) => widget.layout.albumAt(cell.$1, cell.$2, widget.albums),
    albumKey: _albumKey,
    familyOf: (album) => widget.artworkFamilyOf?.call(album),
    isProtected: (cell) =>
        cell == widget.layout.selectedAlbum ||
        (_lifts.isNotEmpty && _lifts.containsKey(_cellLiftKey(cell))),
    borrowCover: _borrowMotionCover,
    isCurrent: () =>
        _motionAllowed && _motionGridGeneration == widget.layout.gridGeneration,
    commit: (cell, album) =>
        widget.layout.setMotionAlbum(cell, album, widget.albums),
  );

  final _lifts = <Object, _CoverLift>{};
  final _flatCoverBackdrop = BackdropKey();
  StreamSubscription<WallpaperKey>? _wallpaperKeys;
  AlbumGridCell? _wallpaperCell;
  Offset _liftDirection = Offset.zero;
  Object? _liftedAlbum;
  ({Object album, AnimationController lift})? _returningCurvedCover;

  Object _albumKey(Map<String, dynamic> album) =>
      (album['id'] as String?) ?? (album['asset'], album['title']);

  Object _cellLiftKey(AlbumGridCell cell) => widget.wallpaperKeys != null
      ? cell
      : _albumKey(widget.layout.albumAt(cell.$1, cell.$2, widget.albums));

  void _handleWallpaperKey(WallpaperKey key) {
    if (widget.interactionBlocked ||
        widget.albums.isEmpty ||
        _motionViewport.isEmpty) {
      return;
    }
    final transform = widget.transform.value;
    final projection = _tiltProjection;
    final matrix = projection?.multiplied(transform) ?? transform;
    final previous = _wallpaperCell;
    AlbumGridCell cell;
    if (previous == null || previous != widget.layout.selectedAlbum) {
      final snapshot = AlbumGridSnapshot.capture(_motionViewport, matrix);
      if (snapshot.cells.isEmpty) return;
      final center = snapshot.cells[snapshot.focus];
      cell = (center.row, center.column);
      _liftDirection = const Offset(0, -.035);
    } else {
      final (dr, dc) = switch (key) {
        WallpaperKey.left => (0, -1),
        WallpaperKey.right => (0, 1),
        WallpaperKey.up => (-1, 0),
        WallpaperKey.down => (1, 0),
        WallpaperKey.play => (0, 0),
      };
      cell = (previous.$1 + dr, previous.$2 + dc);
      if (key != WallpaperKey.play) {
        _liftDirection = Offset(dc * .06, dr * .06 - .035);
      }
    }
    if (previous != cell || widget.layout.selectedAlbum != cell) {
      _wallpaperCell = cell;
      widget.interaction.cancelFocus();
      widget.onTileSelected(cell.$1, cell.$2);
      if (previous != null) _revealWallpaperCell(cell, previous, matrix);
    }
    if (key == WallpaperKey.play) {
      final album = widget.layout.albumAt(cell.$1, cell.$2, widget.albums);
      if (isPublishedCover(album)) return;
      widget.playback.toggle(
        album['asset'] as String,
        album['title'] as String,
        artist: album['artist'] as String?,
      );
    }
  }

  void _revealWallpaperCell(
    AlbumGridCell cell,
    AlbumGridCell previous,
    Matrix4 matrix,
  ) {
    final viewport = Offset.zero & _motionViewport;
    final tile = albumGridRect(cell);
    final cover = tile
        .inflate(albumGridExtent * (albumGridLiftScale - 1) / 2)
        .shift(_liftDirection * albumGridExtent);
    bool fitsAt(Offset center) {
      final bounds = MatrixUtils.transformRect(
        matrix,
        cover.shift(center - tile.center),
      );
      return bounds.isFinite &&
          !bounds.isEmpty &&
          viewport.intersect(bounds) == bounds;
    }

    if (fitsAt(tile.center)) return;

    var anchor = albumGridRect(previous).center;
    if (!fitsAt(anchor)) {
      // Key repeats can move the selection several cells ahead of the camera.
      anchor = widget.transform.toScene(viewport.center);
      var nearest = double.infinity;
      for (final slot in AlbumGridSnapshot.fullyVisibleCells(
        viewport,
        matrix,
      )) {
        final center = albumGridRect(slot).center;
        final distance = (center - tile.center).distanceSquared;
        if (distance < nearest && fitsAt(center)) {
          nearest = distance;
          anchor = center;
        }
      }
    }
    widget.interaction.centerOn(
      tile.center,
      MatrixUtils.transformPoint(widget.transform.value, anchor),
      widget.transform,
      animate: !MediaQuery.disableAnimationsOf(context),
    );
  }

  Object? get _selectedAlbumKey {
    final selected = widget.layout.selectedAlbum;
    if (selected == null || widget.albums.isEmpty) return null;
    return _cellLiftKey(selected);
  }

  void _syncLift() {
    final album = _selectedAlbumKey;
    final previous = _liftedAlbum;
    _liftedAlbum = album;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (album != null || reduceMotion) _returningCurvedCover = null;
    if (reduceMotion) {
      for (final key in _lifts.keys.toList()) {
        if (key != album) _lifts.remove(key)!.controller.dispose();
      }
    } else if (previous != null && previous != album) {
      final returning = _lifts[previous]!.controller;
      returning
          .animateBack(
            0,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
          )
          .whenCompleteOrCancel(() {
            scheduleMicrotask(() {
              if (!mounted ||
                  _liftedAlbum == previous ||
                  _lifts[previous]?.controller != returning ||
                  !returning.isDismissed) {
                return;
              }
              setState(() {
                if (_returningCurvedCover?.lift == returning) {
                  _returningCurvedCover = null;
                }
                _lifts.remove(previous)!.controller.dispose();
              });
              if (_lifts.isEmpty) _finishWaveCoverWait();
            });
          });
    }
    if (album == null) return;
    final lift = _lifts.putIfAbsent(album, () {
      final controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 220),
      );
      return (
        controller: controller,
        slide: Tween<Offset>(
          begin: Offset.zero,
          end: widget.wallpaperKeys == null ? Offset.zero : _liftDirection,
        ).animate(controller),
        scale: controller.drive(
          Tween<double>(begin: 1, end: albumGridLiftScale),
        ),
      );
    });
    if (reduceMotion) {
      lift.controller.value = 1;
    } else if (album != previous) {
      lift.controller.animateTo(1, curve: Curves.easeOutCubic);
    }
  }

  void _selectFlatTile(int row, int column) {
    if (widget.layout.selectedAlbum != null) {
      _dismissCover();
      return;
    }
    _tileMotion.cancelAt((row, column));
    widget.onTileSelected(row, column);
  }

  void _dismissCover() {
    final album = _selectedAlbumKey;
    if (album == null || _popupCell != null) return;
    final lift = _lifts[album]?.controller;
    setState(() {
      _returningCurvedCover = lift == null ? null : (album: album, lift: lift);
      widget.layout.selectedAlbum = null;
      widget.interaction.selectionPaused = false;
      _syncLift();
    });
  }

  @override
  void initState() {
    super.initState();
    _wallpaperKeys = widget.wallpaperKeys?.listen(_handleWallpaperKey);
    _motionGridGeneration = widget.layout.gridGeneration;
    _motionColorOrganized = widget.layout.colorOrganized;
    _appResumed = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed => true,
      _ => false,
    };
    WidgetsBinding.instance.addObserver(this);
    widget.transform.addListener(_syncTileMotion);
    customArtworkMenuVisible.addListener(_syncTileMotion);
    widget.curvedWall?.active.addListener(_syncTileMotion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_waveZoom == null) _pauseTileMotion();
    CustomArtworkScope.watch(context);
    _syncAtlas();
    _syncLift();
    final sheets = BottomSheetScope.maybeOf(context)?.sheetStore;
    if (sheets != _sheets) {
      _sheets?.removeListener(_syncTileMotion);
      _sheets = sheets;
      sheets?.addListener(_syncTileMotion);
    }
    _routeVisible =
        ModalRoute.isCurrentOf(context) != false &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    final directory = DirectoryArtworkScope.watch(context);
    final config = createLocalImageConfiguration(context);
    final palette = widget.xerox ? XeroxPaletteScope.of(context) : null;
    _motionDirectory = directory;
    _motionImageConfig = config;
    _motionPalette = palette;
    _syncTileMotion();
  }

  @override
  void didUpdateWidget(covariant AlbumCanvasViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallpaperKeys != widget.wallpaperKeys) {
      _wallpaperCell = null;
      _wallpaperKeys?.cancel();
      _wallpaperKeys = widget.wallpaperKeys?.listen(_handleWallpaperKey);
    }
    if (oldWidget.curvedWall != widget.curvedWall) {
      oldWidget.curvedWall?.active.removeListener(_syncTileMotion);
      widget.curvedWall?.active.addListener(_syncTileMotion);
    }
    if (_waveZoom != null &&
        (!widget.shakeWaveEnabled ||
            oldWidget.interaction != widget.interaction)) {
      _pauseTileMotion();
    }
    if (oldWidget.transform != widget.transform) {
      oldWidget.transform.removeListener(_syncTileMotion);
      widget.transform.addListener(_syncTileMotion);
      _pauseTileMotion();
    }
    final layout = widget.layout;
    if (!identical(oldWidget.albums, widget.albums) ||
        _motionColorOrganized != layout.colorOrganized) {
      layout.clearMotionAlbums();
      _pauseTileMotion();
      _waveShake.reset();
    }
    if (_motionGridGeneration != layout.gridGeneration ||
        oldWidget.layout != layout ||
        oldWidget.xerox != widget.xerox) {
      _motionGridGeneration = layout.gridGeneration;
      _pauseTileMotion();
    }
    _motionColorOrganized = layout.colorOrganized;
    _motionPalette = widget.xerox ? XeroxPaletteScope.of(context) : null;
    _syncAtlas();
    final previousLift = _liftedAlbum;
    _syncLift();
    final selected = layout.selectedAlbum;
    if (selected != null && _liftedAlbum != previousLift) {
      if (_waveZoom != null) _pauseTileMotion();
      _tileMotion.cancelAt(selected);
    }
    _syncTileMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _syncTileMotion();
  }

  @override
  void didHaveMemoryPressure() {
    _pauseTileMotion();
    setState(_discardAtlas);
  }

  @override
  void dispose() {
    _wallpaperKeys?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    customArtworkMenuVisible.removeListener(_syncTileMotion);
    widget.transform.removeListener(_syncTileMotion);
    widget.curvedWall?.active.removeListener(_syncTileMotion);
    _sheets?.removeListener(_syncTileMotion);
    _stopWaveSamples();
    _pauseTileMotion();
    _tileMotion.dispose();
    _discardAtlas();
    _atlasGeneration.dispose();
    for (final lift in _lifts.values) {
      lift.controller.dispose();
    }
    _lifts.clear();
    super.dispose();
  }

  bool get _canStartTileMotion {
    final interaction = widget.interaction;
    return !interaction.touching &&
        interaction.pressedPointers.isEmpty &&
        interaction.drift.velocity.distance <= CanvasDrift.idleSpeed * 2;
  }

  bool get _motionAllowed =>
      widget.tileMotionEnabled &&
      widget.curvedWall?.active.value != true &&
      widget.artworkFamilyOf != null &&
      widget.albums.isNotEmpty &&
      _appResumed &&
      _routeVisible &&
      _sheets?.snapshot.isPresented != true &&
      !widget.interactionBlocked &&
      _popupCell == null &&
      !customArtworkMenuVisible.value;

  void _syncWallAvailability() {
    final wall = widget.curvedWall;
    if (wall == null) return;
    final binding = WidgetsBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_wallAvailabilityScheduled) return;
      _wallAvailabilityScheduled = true;
      // The lyrics overlay listens from outside the viewport's subtree.
      binding.addPostFrameCallback((_) {
        _wallAvailabilityScheduled = false;
        if (mounted) _syncWallAvailability();
      });
      return;
    }
    wall.setAvailability(
      available: !widget.interactionBlocked && widget.albums.isNotEmpty,
      visible:
          _appResumed &&
          _routeVisible &&
          !widget.interactionBlocked &&
          _popupCell == null &&
          _sheets?.snapshot.isPresented != true &&
          !customArtworkMenuVisible.value,
    );
  }

  void _syncTileMotion() {
    _syncWallAvailability();
    final allowed = _motionAllowed;
    _syncWaveSamples(allowed);
    if (!allowed) {
      _pauseTileMotion();
      return;
    }
    final projection = _tiltProjection;
    final transform = (_waveZoom?.transform ?? widget.transform).value;
    _tileMotion.updateViewport(
      _motionViewport,
      projection == null
          ? transform
          : (projection.clone()..multiply(transform)),
      canStart: _waveZoom == null && _canStartTileMotion,
    );
  }

  void _pauseTileMotion() {
    _waveZoom?.cancel();
    _finishWaveCoverWait();
    _tileMotion.pause();
  }

  void _finishWaveCoverWait() {
    _waveWaitingForCovers?.complete();
    _waveWaitingForCovers = null;
  }

  Future<void> _playShakeWave() async {
    if (_waveZoom != null ||
        !_canStartTileMotion ||
        FirstUseGestureGuide.blocksInput(context)) {
      return;
    }
    final interaction = widget.interaction;
    final zoom = CoverWaveZoom(
      vsync: this,
      original: widget.transform.value,
      center: _motionViewport.center(Offset.zero),
    );
    interaction.cancelFocus();
    interaction.waveZoomActive = true;
    _tileMotion.pause();
    setState(() => _waveZoom = zoom);
    try {
      _dismissCover();
      final coversLowered = _lifts.isEmpty ? null : Completer<void>();
      _waveWaitingForCovers = coversLowered;
      _syncTileMotion();
      if (coversLowered != null) await coversLowered.future;
      await zoom.play(() {
        // 缩放期间只改变视口；在最低倍率用最终矩阵计算可见格位。
        _syncTileMotion();
        return _tileMotion.playWindWave(widget.albums);
      });
    } finally {
      interaction.waveZoomActive = false;
      _waveZoom = null;
      zoom.dispose();
      if (mounted) {
        setState(() {});
        _publishReadyAtlas();
        _syncTileMotion();
      }
    }
  }

  void _syncWaveSamples(bool motionAllowed) {
    final supported =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    if (!motionAllowed ||
        _waveZoom != null ||
        !widget.shakeWaveEnabled ||
        !supported ||
        _motionViewport.isEmpty) {
      _stopWaveSamples();
      _waveSensorUnavailable = false;
      return;
    }
    if (_waveSamples != null || _waveSensorUnavailable) return;

    void unavailable([Object? _]) {
      _waveSensorUnavailable = true;
      _stopWaveSamples();
    }

    try {
      _waveSamples =
          userAccelerometerEventStream(
            samplingPeriod: const Duration(milliseconds: 24),
          ).listen(
            (event) {
              if (!mounted || !_motionAllowed) return;
              final ready = _waveShake.addSample(
                event.x,
                event.y,
                event.z,
                event.timestamp,
              );
              if (ready) unawaited(_playShakeWave());
            },
            onError: unavailable,
            onDone: unavailable,
          );
    } on UnimplementedError {
      unavailable();
    } on UnsupportedError {
      unavailable();
    }
  }

  void _stopWaveSamples() {
    final samples = _waveSamples;
    if (samples == null) return;
    _waveSamples = null;
    unawaited(samples.cancel());
    _waveShake.reset();
  }

  AlbumTileMotionCover? _borrowMotionCover(Map<String, dynamic> album) {
    final atlas = _motionAtlas;
    if (atlas != null) return AlbumTileMotionCover.fromAtlas(atlas, album);
    final config = _motionImageConfig;
    final directory = _motionDirectory;
    if (config == null || directory == null) return null;
    return AlbumTileMotionCover.borrow(
      request: ArtworkRequest(
        source: album['asset'] as String,
        identity: _artworkIdentityFor(album),
        fixedResolution: albumCanvasArtworkResolution,
      ),
      directories: directory.library,
      directoryRevision: directory.revision,
      configuration: config,
      xerox: widget.xerox,
      filter: _motionPalette?.filter,
    );
  }

  void _discardAtlas() {
    _atlasGeneration.value++;
    _readyAtlas?.dispose();
    _readyAtlas = null;
    final previous = _atlas;
    _atlas = null;
    // A picture from this frame can still refer to the outgoing texture.
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  void _syncAtlas() {
    final albums = widget.albums;
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        widget.xerox ||
        albums.isEmpty ||
        albums.length > CanvasArtworkAtlas.maxCovers) {
      _atlasInput = null;
      _atlasRequested = false;
      _discardAtlas();
      return;
    }
    final store = CustomArtworkScope.watch(context);
    final directory =
        albums.any(
          (album) => (album['asset'] as String).startsWith('directory:'),
        )
        ? DirectoryArtworkScope.watch(context)
        : (library: null, revision: 0);
    final config = createLocalImageConfiguration(context);
    final input = <Object?>[
      albums,
      config,
      directory.library,
      directory.revision,
      store,
      for (final album in albums)
        store?.revisionOf((album['id'] ?? album['asset']) as String),
    ];
    if (!listEquals(input, _atlasInput)) {
      _discardAtlas();
      _atlasInput = input;
      _atlasRequested = false;
    }
    if (_atlasRequested || widget.interactionBlocked) return;
    _atlasRequested = true;

    final generation = _atlasGeneration.value;
    final covers = [
      for (final album in albums)
        (
          album: album as Object,
          request: ArtworkRequest(
            source: album['asset'] as String,
            identity: _artworkIdentityFor(album),
            version: switch (album['artworkVersion']) {
              final String version => ArtworkVersion(version),
              _ => null,
            },
          ),
        ),
    ];
    bool isCurrent() => mounted && generation == _atlasGeneration.value;
    unawaited(() async {
      await WidgetsBinding.instance.endOfFrame;
      if (!isCurrent()) return;
      try {
        final atlas = await CanvasArtworkAtlas.load(
          covers: covers,
          directories: directory.library,
          configuration: config,
          isCurrent: isCurrent,
          onInvalidated: _atlasGeneration,
          onAccent: widget.onArtworkAccent == null
              ? null
              : (album, accent) => widget.onArtworkAccent!(
                  album as Map<String, dynamic>,
                  accent,
                ),
        );
        if (atlas == null) return;
        if (!isCurrent()) {
          atlas.dispose();
          return;
        }
        _readyAtlas = atlas;
        // Give decoded widget covers a frame to start their entrances first.
        await WidgetsBinding.instance.endOfFrame;
        if (isCurrent()) _publishReadyAtlas();
      } catch (error) {
        // Keep the ordinary artwork pipeline in charge of unavailable covers.
        debugPrint('Album atlas could not be prepared: $error');
      }
    }());
  }

  void _publishReadyAtlas() {
    final ready = _readyAtlas;
    if (!mounted ||
        ready == null ||
        _waveZoom != null ||
        _risingCovers != 0 ||
        widget.interaction.pressedPointers.isNotEmpty) {
      return;
    }
    _readyAtlas = null;
    setState(() => _atlas = ready);
  }

  void _coverMotionChanged(bool rising) {
    _risingCovers += rising ? 1 : -1;
    if (_risingCovers == 0 && _readyAtlas != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _publishReadyAtlas());
    }
  }

  ArtworkIdentity? _artworkIdentityFor(Map<String, dynamic> album) {
    final id = album['id'] as String?;
    return id == null ? null : ArtworkIdentity(id);
  }

  Future<void> _openAlbum(BuildContext source, int row, int col) async {
    if (_popupCell != null) return;
    final album = widget.layout.albumAt(row, col, widget.albums);
    final asset = album['asset'] as String;
    final title = album['title'] as String;
    final fromFloor = widget.curvedWall?.active.value == true;
    final lift = fromFloor ? _lifts[_selectedAlbumKey]?.controller : null;
    final pausedLift = lift?.isAnimating == true ? lift : null;
    pausedLift?.stop();
    final interaction = widget.interaction;
    interaction.setAlbumPopupOpen(true);
    setState(() => _popupCell = (row, col));
    _syncTileMotion();
    void restoreSource() {
      if (mounted && _popupCell != null) {
        setState(() => _popupCell = null);
        _syncTileMotion();
        if (pausedLift != null &&
            identical(_lifts[_selectedAlbumKey]?.controller, pausedLift)) {
          pausedLift.animateTo(1, curve: Curves.easeOutCubic);
        }
      }
    }

    try {
      await showAlbumCoverPopup(
        source: source,
        onReturned: restoreSource,
        aboveCoverFloor: fromFloor,
        coverLongPress: (close) => _albumLongPress(album, beforeDelete: close),
        artwork: albumArtwork(
          asset,
          artworkIdentity: _artworkIdentityFor(album),
          fit: BoxFit.cover,
          semanticLabel: title,
          xerox: widget.xerox,
        ),
        trackList: isPublishedCover(album) || albumHasSingleTrack(album)
            ? null
            : AlbumTrackList(
                album: album,
                playback: widget.playback,
                xerox: widget.xerox,
              ),
      );
    } finally {
      restoreSource();
      interaction.setAlbumPopupOpen(false);
      if (mounted) interaction.pauseForSelection();
    }
  }

  Positioned _tile(CanvasTileSlot slot, int row, int column) {
    final album = slot.album;
    final identity = _artworkIdentityFor(album);
    final asset = album['asset'] as String;
    final title = album['title'] as String;
    final store = CustomArtworkScope.read(context);
    final missing =
        asset.startsWith('local:') &&
        store?.revisionOf(identity?.value ?? asset) == null;
    final artwork = slot.artwork ??= missing
        ? Semantics(label: title, child: const ArtworkPlaceholder.canvasTile())
        : albumArtwork(
            asset,
            artworkIdentity: identity,
            fit: BoxFit.cover,
            xerox: widget.xerox,
            fixedResolution: albumCanvasArtworkResolution,
            semanticLabel: title,
            originalFrameBuilder: (context, child, frame, synchronous) =>
                widget.sourceEntering && frame == null
                ? const ArtworkPlaceholder.canvasTile()
                : AlbumCoverEntrance(
                    ready: frame != null,
                    animate:
                        !widget.interactionBlocked &&
                        !synchronous &&
                        !MediaQuery.disableAnimationsOf(context),
                    onMotionChanged: _coverMotionChanged,
                    child: child,
                  ),
            placeholder:
                widget.sourceEntering ||
                    asset.startsWith('media-store:') ||
                    asset.startsWith('local:')
                ? const ArtworkPlaceholder.canvasTile()
                : null,
            accentBuilder: widget.onArtworkAccent == null
                ? null
                : (context, artwork, accent) {
                    if (accent != null) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) widget.onArtworkAccent!(album, accent);
                      });
                    }
                    return artwork;
                  },
          );
    return Positioned(
      key: slot.key,
      left: column * albumGridExtent,
      top: row * albumGridExtent,
      width: albumGridExtent,
      height: albumGridExtent,
      child: widget.animateSourceTile(
        row,
        column,
        Listener(
          onPointerDown: slot.down,
          onPointerCancel: slot.up,
          onPointerUp: slot.up,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _selectFlatTile(row, column),
            onLongPressStart: _albumLongPress(album),
            child: artwork,
          ),
        ),
      ),
    );
  }

  GestureLongPressStartCallback? _longPressAt(int row, int column) =>
      _albumLongPress(widget.layout.albumAt(row, column, widget.albums));

  GestureLongPressStartCallback? _albumLongPress(
    Map<String, dynamic> album, {
    Future<void> Function()? beforeDelete,
  }) {
    final delete = widget.onDeleteAlbum;
    return customArtworkMenuAction(
      context,
      album['asset'] as String,
      _artworkIdentityFor(album),
      onDelete: delete == null
          ? null
          : () async {
              await beforeDelete?.call();
              await delete(album);
            },
    );
  }

  Widget _selectedTile(
    int row,
    int column,
    Animation<double> scale, {
    required Animation<Offset> slide,
    required bool acceptsInput,
  }) => Positioned(
    key: ValueKey(('selected', (row, column))),
    left: column * albumGridExtent,
    top: row * albumGridExtent,
    width: albumGridExtent,
    height: albumGridExtent,
    child: IgnorePointer(
      ignoring: !acceptsInput,
      child: widget.wallpaperKeys == null
          ? _selectedCover(row, column, scale)
          : SlideTransition(
              position: slide,
              child: _selectedCover(row, column, scale),
            ),
    ),
  );

  Widget _selectedCover(
    int row,
    int column,
    Animation<double> scale, {
    bool showShadow = true,
    bool template = false,
  }) {
    final album = widget.layout.albumAt(row, column, widget.albums);
    final cover = SelectedAlbum(
      key: template ? null : ValueKey(('selected-cover', (row, column))),
      onOpen: (context) => _openAlbum(context, row, column),
      onLongPress: _albumLongPress(album),
      onPlaybackPressed: widget.interaction.pauseForSelection,
      playback: isPublishedCover(album) ? null : widget.playback,
      liftScale: scale,
      showShadow: showShadow,
      xerox: widget.xerox,
      asset: album['asset'] as String,
      artworkIdentity: _artworkIdentityFor(album),
      title: album['title'] as String,
      artist: album['artist'] as String?,
    );
    return template ? cover : widget.animateSourceTile(row, column, cover);
  }

  @override
  Widget build(BuildContext context) =>
      AbsorbPointer(absorbing: _waveZoom != null, child: _buildCanvas(context));

  Widget _buildCanvas(BuildContext context) {
    final interaction = widget.interaction;
    final transform = _waveZoom?.transform ?? widget.transform;
    final popup = _popupCell;
    final selected = widget.layout.selectedAlbum;
    final atlas =
        widget.interactionBlocked ||
            AlbumCanvasViewport.useWidgetGridForBenchmark
        ? null
        : _atlas;
    final batch =
        atlas != null && widget.layout.gridAlbums.values.every(atlas.contains)
        ? atlas
        : null;
    if (!identical(batch, _motionAtlas)) {
      _pauseTileMotion();
      _motionAtlas = batch;
      _syncTileMotion();
    }
    final hiddenOffset = popup == null
        ? null
        : Offset(popup.$2 * albumGridExtent, popup.$1 * albumGridExtent);
    final wall = widget.curvedWall;
    final flat = ValueListenableBuilder(
      valueListenable: customArtworkMenuVisible,
      builder: (_, menuVisible, canvas) => TickerMode(
        enabled: !menuVisible,
        child: ListenableBuilder(
          listenable: wall?.active ?? const AlwaysStoppedAnimation(false),
          child: canvas,
          builder: (_, child) => PortraitTilt(
            baseAngle: widget.perspective,
            enabled: widget.perspectiveEnabled,
            sensorEnabled: widget.sensorEnabled,
            paused: menuVisible || wall?.active.value == true,
            freezeSensor: widget.sensorEnabled && _waveZoom != null,
            onProjection: (projection) {
              _tiltProjection = projection;
              wall?.configure(_motionViewport, projection);
              _syncTileMotion();
            },
            child: child!,
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          widget.onViewportSizeChanged(constraints.biggest);
          wall?.configure(constraints.biggest, _tiltProjection);
          if (_motionViewport != constraints.biggest) {
            if (_waveZoom == null) _pauseTileMotion();
            _motionViewport = constraints.biggest;
            _syncTileMotion();
          }
          final tiltPadding = widget.perspectiveEnabled
              ? PortraitTilt.viewportPadding(
                  constraints.biggest,
                  baseAngle: widget.perspective,
                )
              : Offset.zero;
          var tiles = const <Widget>[];
          if (batch != null) _tileWindow.clear();
          ({int left, int right, int top, int bottom})? previousBounds;
          (int, int)? previousSelection;
          bool? previousFloorOwnsLift;
          Set<AlbumGridCell>? previousCommit;
          Widget? previousCanvas;
          AlbumSpriteCanvas buildSprites({
            Set<(int, int)>? liftedCells,
            Widget? overlay,
          }) => AlbumSpriteCanvas(
            viewport: constraints.biggest,
            tiltPadding: tiltPadding,
            transform: transform,
            atlas: batch!,
            selected: selected,
            hidden: popup,
            liftedCells: liftedCells,
            albumAt: (row, column) =>
                widget.layout.albumAt(row, column, widget.albums),
            titleAt: (row, column) =>
                widget.layout.albumAt(row, column, widget.albums)['title']
                    as String,
            onTileSelected: _selectFlatTile,
            longPressAt: _longPressAt,
            tileMotion: _tileMotion,
            child: overlay,
          );
          void finishPointer(PointerEvent event) {
            interaction.pointerUp(event.pointer);
            _syncTileMotion();
            if (_readyAtlas != null && interaction.pressedPointers.isEmpty) {
              scheduleMicrotask(_publishReadyAtlas);
            }
          }

          return Listener(
            onPointerDown: (event) {
              interaction.pointerDown(event.pointer);
              _syncTileMotion();
            },
            onPointerUp: finishPointer,
            onPointerCancel: finishPointer,
            child: IgnorePointer(
              ignoring: widget.interactionBlocked || popup != null,
              child: InteractiveViewer(
                constrained: false,
                clipBehavior: Clip.none,
                transformationController: transform,
                // Use the smallest allowed coefficient to make the viewer's
                // fling zero-duration. CanvasDrift owns motion after release.
                interactionEndFrictionCoefficient: double.minPositive,
                onInteractionStart: (_) {
                  interaction.interactionStart();
                  _syncTileMotion();
                },
                onInteractionUpdate: interaction.interactionUpdate,
                onInteractionEnd: (details) {
                  interaction.interactionEnd(details);
                  _syncTileMotion();
                  widget.onViewportSettled?.call();
                },
                minScale: AlbumCanvasViewport.minScale,
                maxScale: AlbumCanvasViewport.maxScale,
                boundaryMargin: const EdgeInsets.all(double.infinity),
                // Pan and zoom update the tile window without a layout callback.
                child: batch != null && _lifts.isEmpty
                    ? buildSprites()
                    : ListenableBuilder(
                        listenable: Listenable.merge([
                          transform,
                          _tileMotion.commits,
                          if (wall != null) wall.active,
                        ]),
                        builder: (_, _) {
                          final matrix = transform.value;
                          final tileSize =
                              matrix.getColumn(0).length * albumGridExtent;
                          final x = matrix.entry(0, 3);
                          final y = matrix.entry(1, 3);
                          final previous = previousBounds;
                          final (left, right) = _mountedRange(
                            ((-tiltPadding.dx - x) / tileSize).floor(),
                            ((constraints.maxWidth + tiltPadding.dx - x) /
                                    tileSize)
                                .floor(),
                            previous == null
                                ? null
                                : (previous.left, previous.right),
                          );
                          final (top, bottom) = _mountedRange(
                            ((-tiltPadding.dy - y) / tileSize).floor(),
                            ((constraints.maxHeight + tiltPadding.dy - y) /
                                    tileSize)
                                .floor(),
                            previous == null
                                ? null
                                : (previous.top, previous.bottom),
                          );
                          final bounds = (
                            left: left,
                            right: right,
                            top: top,
                            bottom: bottom,
                          );
                          final selected = widget.layout.selectedAlbum;
                          final floorOwnsLift = wall?.active.value == true;
                          final commit = _tileMotion.commits.value;
                          final changed = identical(previousCommit, commit)
                              ? const <AlbumGridCell>{}
                              : commit;
                          if (bounds == previousBounds &&
                              selected == previousSelection &&
                              floorOwnsLift == previousFloorOwnsLift &&
                              changed.isEmpty) {
                            return previousCanvas!;
                          }
                          if (batch == null &&
                              (bounds != previous || changed.isNotEmpty)) {
                            tiles = _tileWindow.update(
                              bounds: bounds,
                              changed: changed,
                              refresh: previous == null,
                              recycle:
                                  !widget.interactionBlocked &&
                                  _risingCovers == 0 &&
                                  popup == null,
                              albumAt: (r, c) =>
                                  widget.layout.albumAt(r, c, widget.albums),
                              build: _tile,
                            );
                          }
                          previousBounds = bounds;
                          previousSelection = selected;
                          previousFloorOwnsLift = floorOwnsLift;
                          previousCommit = commit;
                          final liftedCells = <AlbumGridCell>{};
                          final returningTiles = <Widget>[];
                          final selectedTiles = <Widget>[];
                          final copies =
                              <Map<String, dynamic>, List<AlbumGridCell>>{};
                          final groupCopies =
                              !kIsWeb &&
                              !widget.interactionBlocked &&
                              widget.wallpaperKeys == null;
                          if (_lifts.isNotEmpty && !floorOwnsLift) {
                            for (var row = top; row <= bottom; row++) {
                              for (
                                var column = left;
                                column <= right;
                                column++
                              ) {
                                final cell = (row, column);
                                if (cell == popup) continue;
                                final album = widget.layout.albumAt(
                                  row,
                                  column,
                                  widget.albums,
                                );
                                final key = widget.wallpaperKeys == null
                                    ? _albumKey(album)
                                    : cell;
                                final lift = _lifts[key];
                                if (lift == null) continue;
                                final isSelected = key == _liftedAlbum;
                                final acceptsInput =
                                    cell == selected && isSelected;
                                if (acceptsInput) liftedCells.add(cell);
                                if (groupCopies && !acceptsInput) {
                                  (copies[album] ??= []).add(cell);
                                } else {
                                  (isSelected ? selectedTiles : returningTiles)
                                      .add(
                                        _selectedTile(
                                          row,
                                          column,
                                          lift.scale,
                                          slide: lift.slide,
                                          acceptsInput: acceptsInput,
                                        ),
                                      );
                                }
                              }
                            }
                          }
                          for (final entry in copies.entries) {
                            final album = entry.key;
                            final key = _albumKey(album);
                            final origin = Offset(
                              left * albumGridExtent,
                              top * albumGridExtent,
                            );
                            final sample = entry.value.first;
                            final group = Positioned(
                              key: ValueKey(('lifted copies', album)),
                              left: origin.dx,
                              top: origin.dy,
                              width: (right - left + 1) * albumGridExtent,
                              height: (bottom - top + 1) * albumGridExtent,
                              child: IgnorePointer(
                                child: ExcludeSemantics(
                                  child: FlatLiftedAlbumCopies(
                                    cells: entry.value,
                                    origin: origin,
                                    scale: _lifts[key]!.scale,
                                    cover: _selectedCover(
                                      sample.$1,
                                      sample.$2,
                                      const AlwaysStoppedAnimation(1),
                                      template: true,
                                    ),
                                    playback: isPublishedCover(album)
                                        ? null
                                        : widget.playback,
                                    asset: album['asset'] as String,
                                    title: album['title'] as String,
                                  ),
                                ),
                              ),
                            );
                            // The actual tapped cover stays above its passive copies.
                            (key == _liftedAlbum
                                    ? selectedTiles
                                    : returningTiles)
                                .insert(0, group);
                          }
                          final canvas = AlbumCanvas(
                            size: constraints.biggest,
                            transform: transform,
                            tiltPadding: tiltPadding,
                            isTransitioning: widget.interactionBlocked,
                            albumAt: (row, column) => widget.layout.albumAt(
                              row,
                              column,
                              widget.albums,
                            ),
                            hiddenTileOffset: hiddenOffset,
                            tileMotion: batch == null ? _tileMotion : null,
                            tiles: tiles,
                            selectedTiles: [
                              ...returningTiles,
                              ...selectedTiles,
                            ],
                          );
                          // 平面格子的播放按钮互不重叠，可共用同一次背景模糊。
                          final flatTiles = BackdropGroup(
                            backdropKey: _flatCoverBackdrop,
                            child: canvas,
                          );
                          return previousCanvas = batch == null
                              ? flatTiles
                              : buildSprites(
                                  liftedCells: liftedCells,
                                  overlay: flatTiles,
                                );
                        },
                      ),
              ),
            ),
          );
        },
      ),
    );
    if (wall == null) return flat;
    final directory = _motionDirectory;
    final config = _motionImageConfig;
    final customArtwork = CustomArtworkScope.watch(context);
    final returning = _returningCurvedCover;
    final selectedKey = _selectedAlbumKey;
    final curvedKey = selectedKey ?? returning?.album;
    return CurvedWallView(
      wall: wall,
      flat: flat,
      artworkKey: (
        widget.albums,
        batch,
        directory,
        config,
        widget.xerox,
        _motionPalette,
        // 详情弹层会改变路由依赖，曲面纹理只随封面资源版本更新。
        customArtwork,
        customArtwork?.revision,
      ),
      createArtwork: () => CurvedWallArtwork(
        configuration: config ?? ImageConfiguration.empty,
        directories: directory?.library,
        directoryRevision: directory?.revision ?? 0,
        xerox: widget.xerox,
        filter: _motionPalette?.filter,
        atlas: batch,
        borrow: _borrowMotionCover,
        requestOf: (album) => ArtworkRequest(
          source: album['asset'] as String,
          identity: _artworkIdentityFor(album),
          version: switch (album['artworkVersion']) {
            final String version => ArtworkVersion(version),
            _ => null,
          },
        ),
      ),
      albumAt: (cell) => widget.layout.albumAt(cell.$1, cell.$2, widget.albums),
      onSelect: (cell) => widget.onTileSelected(cell.$1, cell.$2),
      onDismiss: _dismissCover,
      onLongPress: (cell, event) => _longPressAt(cell.$1, cell.$2)?.call(event),
      matchesSelection: curvedKey == null
          ? null
          : (album) => _albumKey(album) == curvedKey,
      hidden: popup,
      selectionClosing: selectedKey == null && returning != null,
      selectionLift:
          returning?.lift ??
          _lifts[selectedKey]?.controller ??
          const AlwaysStoppedAnimation(1.0),
      buildSelectedCover: (cell) => _selectedCover(
        cell.$1,
        cell.$2,
        const AlwaysStoppedAnimation(1.0),
        showShadow: false,
      ),
    );
  }
}

// Moving past one guard ring edge does not reload the other axis.
(int, int) _mountedRange(int first, int last, (int, int)? previous) {
  const guard = 2;
  final span = last - first + guard * 2;
  if (previous != null) {
    final (start, end) = previous;
    if (end - start <= span + 1) {
      if (start < first && end > last) return previous;
      // Add the approaching row or column while the last buffered one is ready.
      if (start < first) return (last + 1 - span, last + 1);
      if (end > last) return (first - 1, first - 1 + span);
    }
  }
  return (first - guard, last + guard);
}
