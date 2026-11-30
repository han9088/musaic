import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'shader_controller.dart';
import 'shader_program_cache.dart';

typedef ShaderErrorBuilder = Widget Function(
  BuildContext context,
  Object error,
  StackTrace stackTrace,
  VoidCallback retry,
);

/// 在公共八个 float 之后绑定额外参数或纹理；不要释放借入的图片。
typedef ShaderUniformBinder = void Function(
  ui.FragmentShader shader,
  Size logicalSize,
  ShaderController controller,
);

/// 绘制使用本仓库公共八个 float 场景布局的 .frag 资源。
///
/// 父组件必须提供有限宽高。uSize 使用局部逻辑尺寸，uMouse 转换为左下原点。
/// 不使用该布局的任意 .frag 应编写自己的 CustomPainter，不能直接传给此组件。
/// renderScale < 1 或 maxRasterDimension 会创建降采样离屏图；它减少片元数量，
/// 但增加离屏分配与合成开销，应在目标设备上按实际效果选择。
class ShaderSurface extends StatefulWidget {
  const ShaderSurface({
    super.key,
    required this.asset,
    this.controller,
    this.animate = true,
    this.visible = true,
    this.respectReducedMotion = true,
    this.renderScale = 1,
    this.maxRasterDimension,
    this.cache,
    this.loadingBuilder,
    this.errorBuilder,
    this.bindAdditionalUniforms,
    this.semanticLabel,
  })  : assert(renderScale > 0 && renderScale <= 1),
        assert(maxRasterDimension == null || maxRasterDimension > 0);

  final String asset;
  final ShaderController? controller;
  final bool animate;

  /// false 时保留资源并停止绘制和计时；列表可见性需要调用方明确传入。
  final bool visible;
  final bool respectReducedMotion;
  final double renderScale;
  final int? maxRasterDimension;
  final ShaderProgramCache? cache;
  final WidgetBuilder? loadingBuilder;
  final ShaderErrorBuilder? errorBuilder;
  final ShaderUniformBinder? bindAdditionalUniforms;
  final String? semanticLabel;

  @override
  State<ShaderSurface> createState() => _ShaderSurfaceState();
}

class _ShaderSurfaceState extends State<ShaderSurface>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late ShaderController _controller;
  late Ticker _ticker;
  ui.FragmentShader? _shader;
  _ShaderPainter? _painter;
  Duration? _lastTick;
  AppLifecycleState? _lifecycle;
  Object? _error;
  StackTrace? _errorStack;
  int _loadGeneration = 0;
  int? _activePointer;
  bool _loading = true;
  bool _tickerMode = true;
  bool _reduceMotion = false;
  double _devicePixelRatio = 1;

  ShaderProgramCache get _cache => widget.cache ?? ShaderProgramCache.shared;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? ShaderController();
    _controller.addListener(_syncTicker);
    _ticker = createTicker(_onTick);
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    _load(notify: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mediaQuery = MediaQuery.maybeOf(context);
    // 保留 Flutter 3.22 基线；valuesOf 仅在较新 SDK 提供。
    // ignore: deprecated_member_use
    _tickerMode = TickerMode.of(context);
    _reduceMotion = mediaQuery?.disableAnimations ?? false;
    _devicePixelRatio =
        mediaQuery?.devicePixelRatio ?? View.of(context).devicePixelRatio;
    _syncTicker();
  }

  @override
  void didUpdateWidget(ShaderSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      final previous = _controller;
      previous.removeListener(_syncTicker);
      _controller = widget.controller ?? ShaderController();
      _controller.addListener(_syncTicker);
      _lastTick = null;
      _activePointer = null;
      if (oldWidget.controller == null) previous.dispose();
    }
    if (oldWidget.asset != widget.asset || oldWidget.cache != widget.cache) {
      _load(notify: false);
    }
    if (!widget.visible) {
      _activePointer = null;
      _controller.releasePointer();
    }
    _syncTicker();
  }

  @override
  void reassemble() {
    super.reassemble();
    // 热重载后重新获取程序，避免应用级缓存继续引用旧 shader。
    _cache.evict(widget.asset);
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (state != AppLifecycleState.resumed) {
      _activePointer = null;
      _controller.releasePointer();
    }
    _syncTicker();
  }

  Future<void> _load({bool notify = true}) async {
    final generation = ++_loadGeneration;
    void begin() {
      _loading = true;
      _error = null;
      _errorStack = null;
    }

    if (notify) {
      setState(begin);
    } else {
      begin();
    }
    _syncTicker();
    try {
      final program = await _cache.load(widget.asset);
      // 资源切换或销毁后，旧请求只能结束，不能写回当前画布。
      if (!mounted || generation != _loadGeneration) return;
      final shader = program.fragmentShader();
      setState(() {
        _releasePaintResources();
        _shader = shader;
        _loading = false;
      });
      _syncTicker();
    } catch (error, stackTrace) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _releasePaintResources();
        _loading = false;
        _error = error;
        _errorStack = stackTrace;
      });
      _syncTicker();
    }
  }

  void _retry() {
    _cache.evict(widget.asset);
    _load();
  }

  void _syncTicker() {
    final shouldRun = mounted &&
        !_loading &&
        _shader != null &&
        _error == null &&
        widget.visible &&
        widget.animate &&
        _controller.isPlaying &&
        _tickerMode &&
        !(widget.respectReducedMotion && _reduceMotion) &&
        (_lifecycle == null || _lifecycle == AppLifecycleState.resumed);
    if (shouldRun && !_ticker.isActive) {
      _lastTick = null;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
      _lastTick = null;
    }
  }

  void _onTick(Duration elapsed) {
    final previous = _lastTick;
    _lastTick = elapsed;
    if (previous != null) _controller.advance(elapsed - previous);
  }

  void _updatePointer(
    PointerEvent event, {
    required bool down,
    bool begin = false,
  }) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return;
    _controller.updatePointer(
      Offset(
        event.localPosition.dx / box.size.width,
        event.localPosition.dy / box.size.height,
      ),
      isDown: down,
      beginPress: begin,
    );
  }

  void _paintError(
    ui.FragmentShader shader,
    Object error,
    StackTrace stackTrace,
  ) {
    // 绘制期间不 setState；下一帧显示兜底，并只处理仍属于当前资源的错误。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_shader, shader)) return;
      setState(() {
        _releasePaintResources();
        _error = error;
        _errorStack = stackTrace;
      });
      _syncTicker();
    });
  }

  void _releasePaintResources() {
    _painter?.dispose();
    _painter = null;
    _shader?.dispose();
    _shader = null;
  }

  @override
  void dispose() {
    ++_loadGeneration;
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _controller.removeListener(_syncTicker);
    _releasePaintResources();
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible) return const SizedBox.expand();
    if (_error != null) {
      return widget.errorBuilder?.call(
            context,
            _error!,
            _errorStack ?? StackTrace.empty,
            _retry,
          ) ??
          _ShaderStatus(
            message: 'Unable to load shader. Tap to retry.',
            onTap: _retry,
          );
    }
    if (_loading || _shader == null) {
      return widget.loadingBuilder?.call(context) ??
          const _ShaderStatus(message: 'Loading shader…');
    }

    final shader = _shader!;
    _painter?.dispose();
    _painter = _ShaderPainter(
      shader: shader,
      controller: _controller,
      devicePixelRatio: _devicePixelRatio,
      renderScale: widget.renderScale,
      maxRasterDimension: widget.maxRasterDimension,
      bindAdditionalUniforms: widget.bindAdditionalUniforms,
      onError: (error, stack) => _paintError(shader, error, stack),
    );

    return Semantics(
      label: widget.semanticLabel,
      image: true,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (_activePointer != null) return;
          _activePointer = event.pointer;
          _updatePointer(event, down: true, begin: true);
        },
        onPointerMove: (event) {
          if (_activePointer == event.pointer) _updatePointer(event, down: true);
        },
        onPointerUp: (event) {
          if (_activePointer != event.pointer) return;
          _activePointer = null;
          _updatePointer(event, down: false);
        },
        onPointerCancel: (event) {
          if (_activePointer != event.pointer) return;
          _activePointer = null;
          _controller.releasePointer();
        },
        onPointerHover: (event) {
          if (_activePointer == null) _updatePointer(event, down: false);
        },
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _painter,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }
}

class _ShaderPainter extends CustomPainter {
  _ShaderPainter({
    required this.shader,
    required this.controller,
    required this.devicePixelRatio,
    required this.renderScale,
    required this.maxRasterDimension,
    required this.bindAdditionalUniforms,
    required this.onError,
  }) : super(repaint: controller);

  final ui.FragmentShader shader;
  final ShaderController controller;
  final double devicePixelRatio;
  final double renderScale;
  final int? maxRasterDimension;
  final ShaderUniformBinder? bindAdditionalUniforms;
  final void Function(Object, StackTrace) onError;
  final Paint _shaderPaint = Paint();
  final Paint _imagePaint = Paint()..filterQuality = FilterQuality.low;
  ui.Image? _intermediate;
  bool _failed = false;

  @override
  void paint(Canvas canvas, Size size) {
    if (_failed || size.isEmpty || !size.width.isFinite || !size.height.isFinite) {
      return;
    }
    try {
      _bindUniforms(size);
      _shaderPaint.shader = shader;
      final rect = Offset.zero & size;
      var pixelScale = devicePixelRatio * renderScale;
      final cap = maxRasterDimension;
      if (cap != null) {
        pixelScale = math.min(pixelScale, cap / size.longestSide);
      }
      if (pixelScale >= devicePixelRatio) {
        _intermediate?.dispose();
        _intermediate = null;
        canvas.drawRect(rect, _shaderPaint);
        return;
      }

      // 降低实际渲染目标尺寸，而不是只改 uSize 假装降低分辨率。
      final width = math.max(1, (size.width * pixelScale).ceil());
      final height = math.max(1, (size.height * pixelScale).ceil());
      final recorder = ui.PictureRecorder();
      final offscreen = Canvas(recorder)
        ..scale(width / size.width, height / size.height);
      offscreen.drawRect(rect, _shaderPaint);
      final picture = recorder.endRecording();
      late final ui.Image image;
      try {
        image = picture.toImageSync(width, height);
      } finally {
        picture.dispose();
      }
      final previous = _intermediate;
      _intermediate = image;
      previous?.dispose();
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        rect,
        _imagePaint,
      );
    } catch (error, stackTrace) {
      _failed = true;
      onError(error, stackTrace);
    }
  }

  void _bindUniforms(Size size) {
    final pointer = controller.pointer;
    final origin = controller.pressOrigin;
    final sign = controller.isPointerDown ? 1.0 : -1.0;
    // z/w 的正负表示按下与释放；避免边缘坐标为 0 时丢失符号。
    final originX =
        origin == null ? 0.0 : math.max(0.0001, origin.dx * size.width);
    final originY =
        origin == null ? 0.0 : math.max(0.0001, (1.0 - origin.dy) * size.height);
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, controller.time)
      ..setFloat(3, controller.frame.toDouble())
      ..setFloat(4, pointer == null ? 0.0 : pointer.dx * size.width)
      ..setFloat(5, pointer == null ? 0.0 : (1.0 - pointer.dy) * size.height)
      ..setFloat(6, origin == null ? 0.0 : sign * originX)
      ..setFloat(7, origin == null ? 0.0 : sign * originY);
    bindAdditionalUniforms?.call(shader, size, controller);
  }

  @override
  bool shouldRepaint(covariant _ShaderPainter oldDelegate) =>
      shader != oldDelegate.shader ||
      controller != oldDelegate.controller ||
      devicePixelRatio != oldDelegate.devicePixelRatio ||
      renderScale != oldDelegate.renderScale ||
      maxRasterDimension != oldDelegate.maxRasterDimension ||
      bindAdditionalUniforms != oldDelegate.bindAdditionalUniforms;

  void dispose() {
    _intermediate?.dispose();
    _intermediate = null;
  }
}

class _ShaderStatus extends StatelessWidget {
  const _ShaderStatus({required this.message, this.onTap});

  final String message;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: ColoredBox(
          color: const Color(0xFF151820),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFFE7E8EC), fontSize: 14),
              ),
            ),
          ),
        ),
      );
}
