// 文件职责：应用级服务、平台适配与辅助能力。

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pulsar_haptics/pulsar.dart';

import 'album_tick_sound.dart';
import 'diagnostics/album_feedback_stall.dart';
import 'diagnostics/diagnostic_log.dart';

/// 封装或定义专辑触觉反馈相关类型与行为，负责应用级服务、平台适配与辅助能力。
class AlbumHaptics {
  AlbumHaptics({AlbumTickSound? sound}) : _sound = sound ?? AlbumTickSound();

  final bool _usesSystemSound =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  final AlbumTickSound _sound;
  final bool _supportsHaptics =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  final _pulsar = Pulsar();
  late final _players = List.generate(
    _supportsHaptics ? 10 : 0,
    (_) => _pulsar.getPatternComposer(),
  );
  final _playStall = AlbumFeedbackStall(DiagnosticOperation.playAlbumHaptics);
  Future<void>? _preparation;
  bool _ready = false;
  bool _active = true;
  bool _disposed = false;
  bool _playing = false;
  bool _systemTickPending = false;

  /// 准备并调度后续任务，用于应用级服务、平台适配与辅助能力。
  Future<void> prepare() => _preparation ??= _prepare();

  /// 准备并调度后续任务，用于应用级服务、平台适配与辅助能力。
  Future<void> _prepare() async {
    if (_disposed) return;
    await Future.wait([
      if (!_usesSystemSound) _sound.prepare(),
      if (_supportsHaptics) _prepareHaptics(),
    ]);
  }

  Future<void> _prepareHaptics() async {
    try {
      if (_disposed || !await _pulsar.isHapticsSupported()) return;
      await _pulsar.enableSound(false);
      for (var i = 0; i < _players.length; i++) {
        final amplitude = (0.42 + (i ~/ 2) * 0.145) * (i.isEven ? 1.0 : 0.9);
        await _players[i].parsePattern(
          PatternData(
            continuousPattern: const ContinuousPattern(
              amplitude: [],
              frequency: [],
            ),
            discretePattern: [
              DiscretePoint(time: 0, amplitude: amplitude, frequency: 1),
            ],
          ),
        );
      }
      _ready = !_disposed;
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.albumFeedbackFailed,
        operation: DiagnosticOperation.prepareAlbumHaptics,
        error: error,
        stack: stack,
      );
    }
  }

  /// 应用选择并更新对应状态，用于应用级服务、平台适配与辅助能力。
  Future<void> setActive(bool active) async {
    if (_disposed || active == _active) return;
    _active = active;
    if (active) return;
    await Future.wait([
      if (_ready) _stopHaptics(),
      if (!_usesSystemSound) _sound.stop(),
    ]);
  }

  Future<void> _stopHaptics() async {
    try {
      await _pulsar.stopHaptics();
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.albumFeedbackFailed,
        operation: DiagnosticOperation.stopAlbumHaptics,
        error: error,
        stack: stack,
      );
    }
  }

  /// 执行当前模块中的刻度音操作，用于应用级服务、平台适配与辅助能力。
  Future<void> tick({required bool movingLeft, double strength = 1}) async {
    if (!_active || _disposed || _systemTickPending) return;
    final level = strength.clamp(0.0, 1.0);
    await Future.wait([
      _playHaptics(movingLeft, level),
      _usesSystemSound ? _playSystemTick() : _sound.play(level),
    ]);
  }

  Future<void> _playSystemTick() async {
    // Release the iOS sound as soon as the system has accepted it. Core Haptics
    // can take longer or stall independently during an interruption.
    _systemTickPending = true;
    try {
      await SystemSound.play(SystemSoundType.tick);
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.albumFeedbackFailed,
        operation: DiagnosticOperation.playAlbumTickSound,
        error: error,
        stack: stack,
      );
    } finally {
      _systemTickPending = false;
    }
  }

  Future<void> _playHaptics(bool movingLeft, double level) async {
    if (!_ready) return;
    if (_playing) {
      _playStall.check();
      return;
    }
    _playing = true;
    _playStall.start();
    try {
      // 复用已解析的原生播放器，不为错过的滚动刻度累积待播放音效。
      await _players[(level * 4).round() * 2 + (movingLeft ? 0 : 1)].play();
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.albumFeedbackFailed,
        operation: DiagnosticOperation.playAlbumHaptics,
        error: error,
        stack: stack,
      );
    } finally {
      _playStall.finish();
      _playing = false;
    }
  }

  /// 释放控制器、订阅、动画及其他持有资源，用于应用级服务、平台适配与辅助能力。
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await Future.wait([?_preparation, if (!_usesSystemSound) _sound.dispose()]);
    for (final composer in _players) {
      try {
        await composer.dispose();
      } catch (error, stack) {
        diagnosticLog.record(
          DiagnosticEvent.albumFeedbackFailed,
          operation: DiagnosticOperation.disposeAlbumHaptics,
          error: error,
          stack: stack,
        );
      }
    }
    _ready = false;
  }
}
