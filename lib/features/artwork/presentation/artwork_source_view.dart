// 文件职责：把 ArtworkRequest 转换为 Pipeline 资源，再交给纯渲染组件。

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../../services/music/directory_music_library.dart';
import '../model/artwork_request.dart';
import '../model/artwork_resource.dart';
import '../pipeline/artwork_pipeline.dart';
import '../pipeline/xerox_raster_resource.dart';
import '../xerox/xerox_raster_request.dart';
import 'artwork_accent.dart';
import 'artwork_renderer.dart';
import 'custom_artwork_scope.dart';
import 'directory_artwork.dart';

/// 负责资源请求与展示之间的生命周期，不直接接触下载器或缓存实现。
class ArtworkSourceView extends StatefulWidget {
  const ArtworkSourceView({
    super.key,
    required this.request,
    required this.placeholder,
    this.width,
    this.height,
    this.fit,
    this.filterQuality = FilterQuality.medium,
    this.semanticLabel,
    this.excludeFromSemantics = false,
    this.xerox = false,
    this.scale = 1,
    this.pipeline,
    this.accentBuilder,
    this.originalFrameBuilder,
    this.prepareXerox = true,
  });

  final ArtworkRequest request;
  final Widget placeholder;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final FilterQuality filterQuality;
  final String? semanticLabel;
  final bool excludeFromSemantics;
  final bool xerox;
  final double scale;
  final ArtworkPipeline? pipeline;
  final ArtworkAccentBuilder? accentBuilder;
  final ImageFrameBuilder? originalFrameBuilder;
  final bool prepareXerox;

  @override
  State<ArtworkSourceView> createState() => _ArtworkSourceViewState();
}

class _ArtworkSourceViewState extends State<ArtworkSourceView> {
  ArtworkPipeline get _pipeline => widget.pipeline ?? ArtworkPipeline.instance;
  int? get _fixedResolution =>
      widget.request.previewResolution ?? widget.request.fixedResolution;

  DirectoryMusicLibrary? _directories;
  int _directoryRevision = -1;
  int _resourceRevision = 0;
  int? _customArtworkRevision;
  ArtworkResourceLease? _resourceLease;
  int? _originalDecodeResolution;
  int? _xeroxResolution;
  XeroxRasterKey? _lastBackgroundKey;

  void _resolve() {
    _resourceRevision++;
    _customArtworkRevision = _pipeline.customArtworkRevision(widget.request);
    _originalDecodeResolution = null;
    _xeroxResolution = null;
    _lastBackgroundKey = null;
    final previous = _resourceLease;
    _resourceLease = _pipeline.acquireForDisplay(
      widget.request,
      directories: _directories,
      directoryRevision: _directoryRevision,
    );
    previous?.release();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    CustomArtworkScope.watch(context);
    final scope = DirectoryArtworkScope.watch(context);
    final directoryChanged =
        scope.library != _directories || scope.revision != _directoryRevision;
    final usesDirectorySource = widget.request.source.startsWith('directory:');

    _directories = scope.library;
    _directoryRevision = scope.revision;
    if (_resourceLease == null ||
        _customArtworkRevision !=
            _pipeline.customArtworkRevision(widget.request) ||
        (usesDirectorySource && directoryChanged)) {
      _resolve();
    }
  }

  @override
  void dispose() {
    _resourceLease?.release();
    super.dispose();
  }

  @override
  void didUpdateWidget(ArtworkSourceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request ||
        oldWidget.pipeline != widget.pipeline) {
      _resolve();
    } else if (oldWidget.xerox != widget.xerox) {
      // 模式准备按当前尺寸选档，交接时使用同一档位。
      _originalDecodeResolution = null;
      _xeroxResolution = null;
      _lastBackgroundKey = null;
    }
  }

  void _scheduleBackgroundXerox(ArtworkDisplayPlan plan) {
    if (widget.xerox || _lastBackgroundKey == plan.xeroxRequest.key) return;

    final key = plan.xeroxRequest.key;
    _lastBackgroundKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.xerox || _lastBackgroundKey != key) return;
      _pipeline.prepareXerox(plan);
    });
  }

  Widget _render(
    ArtworkResource resource,
    ArtworkDisplayPlan plan, {
    ui.Image? processedImage,
  }) {
    final artwork = ArtworkRenderer(
      resource: resource,
      plan: plan,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      filterQuality: widget.filterQuality,
      semanticLabel: widget.semanticLabel,
      excludeFromSemantics: widget.excludeFromSemantics,
      xerox: widget.xerox,
      placeholder: widget.placeholder,
      processedImage: processedImage,
      originalFrameBuilder: widget.originalFrameBuilder,
    );
    return _compose(artwork, image: artwork);
  }

  Widget _compose(Widget child, {ArtworkRenderer? image}) {
    final builder = widget.accentBuilder;
    if (builder == null) return child;
    final width = widget.width;
    final height = widget.height;
    return ArtworkAccent(
      sourceKey: image?.resource.sourceKey,
      image: image?.originalImageProvider,
      size: width == null || height == null ? null : Size(width, height),
      builder: builder,
      child: child,
    );
  }

  Widget _resourceView(double dpr, Size targetSize) =>
      FutureBuilder<ArtworkResource?>(
        key: ValueKey(_resourceRevision),
        future: _resourceLease?.future,
        builder: (context, snapshot) {
          final resource = snapshot.data;
          if (resource == null) return _compose(widget.placeholder);

          final plan = _pipeline.createDisplayPlan(
            resource: resource,
            targetSize: targetSize,
            devicePixelRatio: dpr,
            scale: widget.scale,
            fit: widget.fit ?? BoxFit.scaleDown,
            currentOriginalDecodeResolution: _originalDecodeResolution,
            currentXeroxResolution: _xeroxResolution,
            fixedResolution: _fixedResolution,
            priority: widget.xerox
                ? XeroxRasterPriority.visible
                : XeroxRasterPriority.background,
          );
          _originalDecodeResolution = plan.originalDecodeResolution;
          _xeroxResolution = plan.xeroxRequest.resolution;
          if (widget.prepareXerox && widget.request.previewResolution == null) {
            _scheduleBackgroundXerox(plan);
          }

          if (!widget.xerox) return _render(resource, plan);

          return XeroxRasterResource(
            request: plan.xeroxRequest,
            pipeline: _pipeline,
            builder: (image, _) =>
                _render(resource, plan, processedImage: image),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    if (_resourceLease?.isMissing == true) return _compose(widget.placeholder);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    if (_fixedResolution != null) {
      return _resourceView(dpr, Size.zero);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = widget.width ?? constraints.maxWidth;
        final height = widget.height ?? constraints.maxHeight;
        final extent = width.isFinite && height.isFinite
            ? (width > height ? width : height)
            : width.isFinite
            ? width
            : height.isFinite
            ? height
            : 100.0;
        return _resourceView(dpr, Size.square(extent > 0 ? extent : 100));
      },
    );
  }
}
