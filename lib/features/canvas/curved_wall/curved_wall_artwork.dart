// 文件职责：为可见曲面格位借用 Artwork Pipeline 资源，限制解码与纹理驻留量。
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show Matrix4, WidgetsBinding;

import '../../../services/music/directory_music_library.dart';
import '../../artwork/model/artwork_request.dart';
import '../../artwork/pipeline/artwork_pipeline.dart';
import '../../artwork/presentation/artwork_placeholder.dart';
import '../../artwork/xerox/xerox_raster_cache.dart';
import '../../artwork/xerox/xerox_raster_request.dart';
import '../album_artwork_atlas.dart';
import '../album_tile_motion_artwork.dart';

typedef WallAlbum = Map<String, dynamic>;

class WallTexture {
  WallTexture(this.image, VoidCallback release, {ColorFilter? filter})
    : _release = release,
      paint = Paint()
        ..isAntiAlias = false
        ..colorFilter = filter {
    shader = ui.ImageShader(
      image,
      TileMode.clamp,
      TileMode.clamp,
      Matrix4.identity().storage,
      // 远处封面压缩到几像素高，直接给图像采样器启用 mipmap。
      filterQuality: FilterQuality.medium,
    );
    paint.shader = shader;
  }

  final ui.Image image;
  final VoidCallback _release;
  final Paint paint;
  late final ui.ImageShader shader;

  Rect get square {
    final w = image.width.toDouble();
    final h = image.height.toDouble();
    final size = w < h ? w : h;
    return Rect.fromCenter(
      center: Offset(w / 2, h / 2),
      width: size,
      height: size,
    );
  }

  void dispose() {
    shader.dispose();
    _release();
  }
}

class CurvedWallArtwork extends ChangeNotifier {
  CurvedWallArtwork({
    required this.configuration,
    required this.directories,
    required this.directoryRevision,
    required this.xerox,
    required this.filter,
    required this.requestOf,
    required this.borrow,
    required this.atlas,
  }) : _atlas = atlas == null ? null : _atlasTexture(atlas);

  static const maxTextures = 96;
  static const _maxRequests = 3;
  static final _pipeline = ArtworkPipeline.instance;

  final ImageConfiguration configuration;
  final DirectoryMusicLibrary? directories;
  final int directoryRevision;
  final bool xerox;
  final ColorFilter? filter;
  final ArtworkRequest Function(WallAlbum) requestOf;
  final AlbumTileMotionCover? Function(WallAlbum) borrow;
  final CanvasArtworkAtlas? atlas;
  final WallTexture? _atlas;
  final _textures = <WallAlbum, WallTexture>{};
  final _wanted = <WallAlbum, double>{};
  final _inFlight = <WallAlbum>{};
  final _failed = <WallAlbum, DateTime>{};
  final _cancel = <void Function()>{};
  bool _scheduled = false;
  bool _disposed = false;
  bool _enabled = true;
  WallTexture? _placeholder;

  static WallTexture _atlasTexture(CanvasArtworkAtlas atlas) {
    final image = atlas.image.clone();
    return WallTexture(image, image.dispose);
  }

  void beginFrame() => _wanted.clear();

  ({WallTexture texture, Rect source}) textureFor(
    WallAlbum album,
    double extent,
  ) {
    final packed = _atlas;
    final source = atlas?.sources[album];
    if (packed != null && source != null) {
      return (texture: packed, source: source);
    }

    // 保留每帧最靠近的可视资源，预算与曲库规模无关。
    if (_wanted.length < maxTextures || _wanted.containsKey(album)) {
      final previous = _wanted[album];
      if (previous == null || extent > previous) _wanted[album] = extent;
    }
    var texture = _textures.remove(album);
    if (texture == null &&
        _wanted.containsKey(album) &&
        !_inFlight.contains(album)) {
      final frame = borrow(album);
      if (frame != null) {
        texture = WallTexture(frame.image, frame.release, filter: frame.filter);
      }
    }
    if (texture != null) _textures[album] = texture;
    // 缺图格也走封面纹理绘制，复用平面画布的黑胶占位图。
    texture ??= _placeholder ??= _createPlaceholder();
    return (texture: texture, source: texture.square);
  }

  static WallTexture _createPlaceholder() {
    final image = ArtworkPlaceholder.cloneCanvasTile();
    return WallTexture(image, image.dispose);
  }

  void finishFrame() {
    _trim();
    _schedule();
  }

  void setEnabled(bool enabled) {
    _enabled = enabled;
    if (!enabled) {
      _wanted.clear();
      for (final cancel in _cancel.toList()) {
        cancel();
      }
    }
  }

  void _schedule() {
    if (_disposed ||
        !_enabled ||
        _scheduled ||
        _inFlight.length >= _maxRequests) {
      return;
    }
    final now = DateTime.now();
    final pending = _wanted.keys.any(
      (album) =>
          !_textures.containsKey(album) &&
          !_inFlight.contains(album) &&
          !(_failed[album]?.isAfter(now) ?? false),
    );
    if (!pending) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_disposed || !_enabled) return;
      for (final entry in _wanted.entries) {
        if (_inFlight.length >= _maxRequests) break;
        if (_textures.containsKey(entry.key) ||
            _inFlight.contains(entry.key) ||
            (_failed[entry.key]?.isAfter(now) ?? false)) {
          continue;
        }
        _inFlight.add(entry.key);
        unawaited(_load(entry.key, entry.value));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _trim() {
    while (_textures.length > maxTextures) {
      final key = _textures.keys.firstWhere(
        (album) => !_wanted.containsKey(album),
        orElse: () => _textures.keys.first,
      );
      _releaseAfterPaint(_textures.remove(key)!);
    }
    _failed.removeWhere((key, _) => !_wanted.containsKey(key));
  }

  Future<void> _load(WallAlbum album, double extent) async {
    ArtworkResourceLease? source;
    bool current() => !_disposed && _enabled && _wanted.containsKey(album);
    ui.Image? image;
    try {
      source = _pipeline.acquireForDisplay(
        requestOf(album),
        directories: directories,
        directoryRevision: directoryRevision,
      );
      final resource = await source.future;
      if (resource == null || !current()) return;
      // 首次取已有显示档位。新进远处格位按投影尺寸选档，并在本次展示中锁定。
      final plan = _pipeline.createDisplayPlan(
        resource: resource,
        targetSize: Size.square(extent.clamp(1, 256)),
        devicePixelRatio: (configuration.devicePixelRatio ?? 1).clamp(1, 1.5),
        priority: XeroxRasterPriority.visible,
      );
      if (xerox) {
        final cached = _pipeline.tryAcquireXerox(plan.xeroxRequest);
        if (cached != null) {
          image = cached.image.clone();
          cached.release();
        } else {
          final task = _pipeline.requestXerox(plan.xeroxRequest);
          _cancel.add(task.cancel);
          try {
            final lease = await task.future;
            image = lease.image.clone();
            lease.release();
          } finally {
            _cancel.remove(task.cancel);
          }
        }
      } else {
        final provider = ResizeImage(
          resource.image,
          width: plan.originalDecodeResolution,
          height: plan.originalDecodeResolution,
          policy: ResizeImagePolicy.fit,
        );
        image = await _read(provider);
      }
      final bitmap = image;
      if (bitmap == null || !current()) return;
      _textures[album] = WallTexture(
        bitmap,
        bitmap.dispose,
        filter: xerox ? filter : null,
      );
      image = null;
      _trim();
      notifyListeners();
    } on XeroxRasterCancelled {
      // 退出或换源时取消排队中的光栅任务。
    } catch (_) {
      if (current()) {
        _failed[album] = DateTime.now().add(const Duration(seconds: 5));
      }
    } finally {
      image?.dispose();
      source?.release();
      _inFlight.remove(album);
      if (current() && !_textures.containsKey(album)) {
        _failed.putIfAbsent(
          album,
          () => DateTime.now().add(const Duration(seconds: 3)),
        );
      }
      _schedule();
    }
  }

  Future<ui.Image?> _read(ImageProvider<Object> provider) async {
    final stream = provider.resolve(configuration);
    final result = Completer<ui.Image?>();
    void cancel() {
      if (!result.isCompleted) result.complete(null);
    }

    final listener = ImageStreamListener((frame, _) {
      if (!result.isCompleted) result.complete(frame.image.clone());
      frame.dispose();
    }, onError: (_, _) => cancel());
    _cancel.add(cancel);
    stream.addListener(listener);
    try {
      return await result.future.timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          cancel();
          return null;
        },
      );
    } finally {
      stream.removeListener(listener);
      _cancel.remove(cancel);
    }
  }

  static void _releaseAfterPaint(WallTexture texture) {
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) => texture.dispose());
    binding.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    setEnabled(false);
    for (final texture in _textures.values) {
      _releaseAfterPaint(texture);
    }
    _textures.clear();
    final atlas = _atlas;
    if (atlas != null) _releaseAfterPaint(atlas);
    if (_placeholder case final placeholder?) _releaseAfterPaint(placeholder);
    super.dispose();
  }
}
