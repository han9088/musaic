// 文件职责：音乐源、媒体库、播放及切换流程。

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../ui/transitions/source_tile_motion.dart';

/// 封装或定义来源过渡phase相关类型与行为，负责音乐源、媒体库、播放及切换流程。
enum SourceTransitionPhase { exit, handoff, enter }

/// 封装或定义首页来源过渡相关类型与行为，负责音乐源、媒体库、播放及切换流程。
class HomeSourceTransition {
  HomeSourceTransition({
    required TickerProvider vsync,
    required this._isMounted,
    required this._notifyChanged,
    required this._onMotionChanged,
  }) {
    timeline = AnimationController(vsync: vsync)
      ..addListener(_advance)
      ..addStatusListener(_handleStatus);
  }

  final bool Function() _isMounted;
  final VoidCallback _notifyChanged;
  final VoidCallback _onMotionChanged;

  late final AnimationController timeline;
  final switching = ValueNotifier(false);
  List<Map<String, dynamic>>? targetAlbums;
  Map<(int, int), SourceTileMotion> exitMotions = const {};
  Map<(int, int), SourceTileMotion> enterMotions = const {};
  SourceTransitionPhase? phase;
  Completer<void>? _completer;
  Future<void>? _entranceReady;
  void Function(List<Map<String, dynamic>>)? _onHandoff;
  double _exitDurationMs = 0;
  double _enterDurationMs = 0;
  bool preparing = false;

  /// 控制流程的开始、暂停、取消或结束，用于音乐源、媒体库、播放及切换流程。
  Future<void> start({
    required List<Map<String, dynamic>> targetAlbums,
    required ({Map<(int, int), SourceTileMotion> tiles, double durationMs})
    exit,
    required ({Map<(int, int), SourceTileMotion> tiles, double durationMs})
    enter,
    required void Function(List<Map<String, dynamic>>) onHandoff,
    Future<void>? entranceReady,
  }) {
    _onHandoff = onHandoff;
    _entranceReady = entranceReady?.then<void>((_) {}, onError: (Object _) {});
    exitMotions = exit.tiles;
    enterMotions = enter.tiles;
    _exitDurationMs = exit.durationMs;
    _enterDurationMs = enter.durationMs;
    this.targetAlbums = targetAlbums;
    _completer = Completer<void>();
    timeline.duration = Duration(
      milliseconds: (_exitDurationMs + sourceHandoffMs).ceil(),
    );
    phase = SourceTransitionPhase.exit;
    _notifyChanged();
    _onMotionChanged();
    timeline.forward(from: 0);
    return _completer!.future;
  }

  /// 执行当前模块中的advance操作，用于音乐源、媒体库、播放及切换流程。
  void _advance() {
    if (_isMounted() &&
        phase == SourceTransitionPhase.exit &&
        _elapsedMs >= _exitDurationMs) {
      phase = SourceTransitionPhase.handoff;
      _notifyChanged();
    }
  }

  double get _elapsedMs => timeline.value * timeline.duration!.inMilliseconds;

  /// 处理对应事件并协调后续状态变化，用于音乐源、媒体库、播放及切换流程。
  void _handleStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_isMounted()) return;
    if (phase != SourceTransitionPhase.enter) {
      final readiness = _entranceReady;
      if (readiness == null) {
        _beginEntrance();
      } else {
        final current = _completer;
        unawaited(
          readiness.then((_) {
            if (_isMounted() && identical(current, _completer)) {
              _beginEntrance();
            }
          }),
        );
      }
      return;
    }
    phase = null;
    targetAlbums = null;
    exitMotions = const {};
    enterMotions = const {};
    preparing = false;
    _notifyChanged();
    _onMotionChanged();
    _finish();
  }

  void _beginEntrance() {
    _onHandoff!(targetAlbums!);
    phase = SourceTransitionPhase.enter;
    timeline.reset();
    timeline.duration = Duration(milliseconds: _enterDurationMs.ceil());
    _notifyChanged();
    // Mount the incoming tiles before the entrance clock starts.
    final current = _completer;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isMounted() && identical(current, _completer)) {
        timeline.forward();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// 控制流程的开始、暂停、取消或结束，用于音乐源、媒体库、播放及切换流程。
  void _finish() {
    _onHandoff = null;
    _entranceReady = null;
    final done = _completer;
    _completer = null;
    if (done != null && !done.isCompleted) done.complete();
  }

  /// 协调动画进度与状态过渡，用于音乐源、媒体库、播放及切换流程。
  Widget animateTile(
    int row,
    int column,
    Widget child, {
    required double Function() scale,
    required Size Function(BuildContext) viewport,
    required double tileSize,
  }) {
    final current = phase;
    final motion = current == SourceTransitionPhase.enter
        ? enterMotions[(row, column)]
        : exitMotions[(row, column)];
    return SourceTileMotion.wrap(
      timeline: timeline,
      child: child,
      frame: motion == null
          ? null
          : (context) {
              final zoom = scale();
              final window = viewport(context);
              return current == SourceTransitionPhase.enter
                  ? motion.enterTransform(
                      elapsedMs: _elapsedMs,
                      viewport: window,
                      scale: zoom,
                      tileSize: tileSize,
                    )
                  : motion.exitTransform(
                      elapsedMs: _elapsedMs,
                      viewport: window,
                      scale: zoom,
                      tileSize: tileSize,
                    );
            },
    );
  }

  /// 释放控制器、订阅、动画及其他持有资源，用于音乐源、媒体库、播放及切换流程。
  void dispose() {
    _finish();
    timeline.dispose();
    switching.dispose();
  }
}
