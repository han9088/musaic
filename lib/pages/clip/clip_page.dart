import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/artwork/presentation/album_color_family.dart';
import '../../features/canvas/album_canvas_viewport.dart';
import '../../features/canvas/album_grid_snapshot.dart';
import '../../features/canvas/canvas_drift.dart';
import '../../features/canvas/canvas_interaction_state.dart';
import '../../features/canvas/home_album_layout_state.dart';
import '../../features/coverflow/album_coverflow.dart';
import '../../features/layout/album_layout_transition.dart';
import '../../features/music/playback/album_playback.dart';
import '../../features/music/playback/now_playing_controls.dart';
import '../../features/music/playback/playback_gesture_intro.dart';
import '../../features/settings/playback_drag_demo.dart';
import '../../ui/bottom_sheet/bottom_sheet.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../services/music/demo_music_provider.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../ui/theme/app_spacing.dart';

class ClipPage extends StatefulWidget {
  const ClipPage({super.key, required this.albums});

  final List<Map<String, dynamic>> albums;

  @override
  State<ClipPage> createState() => _ClipPageState();
}

class _ClipPageState extends State<ClipPage> with TickerProviderStateMixin {
  final _layout = HomeAlbumLayoutState();
  final _colors = AlbumColorFamilyIndex();
  final _transform = TransformationController();
  final _interaction = CanvasInteractionState(CanvasDrift());
  late final _demo = DemoMusicProvider(widget.albums);
  late final _playback = AlbumPlayback()..bind(_demo, _demo.albums);
  late final _rotation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  )..addStatusListener((_) => setState(() {}));
  late final _progress = _rotation.drive(
    CurveTween(curve: Curves.easeInOutCubic),
  );
  late final Ticker _ticker = createTicker(_advance);
  late final AppLifecycleListener _lifecycle;
  Size? _portraitSize;
  bool? _landscape;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onPause: () => unawaited(_demo.pause()));
    _playback.onError = () {
      if (mounted) {
        showAppNotification(
          context,
          message: AppLocalizations.of(context).musicPlaybackFailed,
          type: AppNotificationType.error,
        );
      }
    };
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (landscape != _landscape) {
      _interaction.resetForLayoutChange();
      if (_landscape != null && !_rotation.isAnimating) {
        if (landscape) {
          _layout.prepareExpansion(
            widget.albums,
            _portraitSize,
            _transform.value,
          );
        } else {
          _layout.prepareCollapse(
            widget.albums,
            MediaQuery.sizeOf(context),
            _transform.value,
            playingAsset: _playback.asset,
            playingTitle: _playback.title,
          );
        }
      }
      _landscape = landscape;
      if (!_reduceMotion && _layout.snapshot != null) {
        landscape ? _rotation.forward() : _rotation.reverse();
      } else {
        _rotation.value = landscape ? 1 : 0;
      }
    } else if (_reduceMotion && _rotation.isAnimating) {
      _rotation.value = landscape ? 1 : 0;
    }
    if (landscape || _reduceMotion) {
      _ticker.stop();
      _interaction.drift.lastTick = null;
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  void _advance(Duration elapsed) {
    _interaction.advanceFocus(elapsed, _transform);
    _interaction.drift.advance(
      elapsed,
      _transform,
      enabled:
          !_rotation.isAnimating &&
          !_interaction.touching &&
          _interaction.pressedPointers.isEmpty &&
          !_interaction.selectionPaused,
    );
  }

  void _locateAlbum() {
    final viewport = _portraitSize;
    final album = widget.albums
        .where((album) => album['id'] == _playback.currentCanvasAlbumId)
        .firstOrNull;
    if (viewport == null || album == null) return;
    final center = viewport.center(Offset.zero);
    setState(() {
      _layout.selectedAlbum = null;
      final cell = _layout.locateAlbum(
        album,
        widget.albums,
        _transform.toScene(center),
      );
      _interaction.centerOn(
        albumGridRect(cell).center,
        center,
        _transform,
        animate: !_reduceMotion,
      );
    });
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(backgroundColor: Colors.black, body: _buildAlbums());

  Widget _buildAlbums() {
    final flowAlbums = _layout.flowAlbums ?? widget.albums;
    if (_rotation.isAnimating && _layout.snapshot != null) {
      return AlbumLayoutTransition(
        albums: flowAlbums,
        snapshot: _layout.snapshot!,
        position: _layout.flowPosition,
        tilt: _layout.flowTilt,
        gridOffset: _layout.gridOffset,
        collapseReplacements: _layout.collapseReplacements,
        progress: _progress,
        retainLandscapeAlignment: true,
      );
    }
    if (_landscape!) {
      return AlbumCoverFlow(
        albums: flowAlbums,
        playback: _playback,
        allowPhotoCapture: false,
        initialPosition: _layout.flowPosition,
        initialTilt: _layout.flowTilt,
        onMotionChanged: (position, tilt) {
          _layout.flowPosition = position;
          _layout.flowTilt = tilt;
        },
      );
    }
    final canvas = AlbumCanvasViewport(
      albums: widget.albums,
      layout: _layout,
      transform: _transform,
      interaction: _interaction,
      playback: _playback,
      xerox: false,
      interactionBlocked: false,
      tileMotionEnabled: true,
      sensorEnabled: false,
      artworkFamilyOf: _colors.familyOf,
      onArtworkAccent: _colors.register,
      onViewportSizeChanged: (size) => _portraitSize = size,
      onTileSelected: (row, column) => setState(() {
        _layout.selectedAlbum = (row, column);
        _interaction.pauseForSelection();
      }),
      animateSourceTile: (_, _, child) => child,
    );
    const detent = BottomSheetDetentFraction(0.38);
    Widget guide() => SafeArea(
      top: false,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            AppLocalizations.of(context).usageGuidePlaybackTitle,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          const PlaybackDragDemo(),
        ],
      ),
    );
    final host = DeskBottomSheet.of(context);
    return PlaybackGestureIntro(
      enabled: true,
      sheetDetent: detent,
      sheetCaption: AppLocalizations.of(context).settingsUsageGuide,
      buildSheet: guide,
      builder: (_, preview) => Stack(
        fit: StackFit.expand,
        children: [
          canvas,
          Positioned(
            left: 16,
            right: 16,
            bottom: AppSpacing.playbackBottom,
            child: Center(
              child: NowPlayingControls(
                playback: _playback,
                visible: true,
                pullPreview: preview,
                onOpenSheet: () {
                  if (!host.isPresented) {
                    host.present(
                      guide(),
                      const BottomSheetOptions(
                        snapPoints: [detent],
                        enableDynamicSizing: false,
                        enablePanDownToClose: true,
                        dismissOnScrimPress: true,
                        showHandle: true,
                      ),
                    );
                  }
                },
                onLocatePlayingAlbum: _locateAlbum,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _playback.dispose();
    unawaited(_demo.dispose());
    _ticker.dispose();
    _rotation.dispose();
    _interaction.dispose();
    _transform.dispose();
    _colors.dispose();
    super.dispose();
  }
}
