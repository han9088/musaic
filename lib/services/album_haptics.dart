// 文件职责：应用级服务、平台适配与辅助能力。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pulsar_haptics/pulsar.dart';

import 'album_tick_sound.dart';

/// 封装专辑切换时的声音与触觉反馈，并隔离两类反馈的失败状态。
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

  Future<void>? _preparation;
  Future<void> _activityQueue = Future<void>.value();
  int _activityRevision = 0;
  bool _ready = false;
  bool _active = true;
  bool _disposed = false;
  bool _soundPlaying = false;
  bool _hapticPlaying = false;

  /// 共享同一次初始化，避免重复创建音效池或重复解析触觉模式。
  Future<void> prepare() => _preparation ??= _prepare();

  Future<void> _prepare() async {
    if (_disposed) return;
    if (!_usesSystemSound) await _sound.prepare();
    if (!_supportsHaptics) return;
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
    } catch (error) {
      debugPrint('Album haptics unavailable: $error');
    }
  }

  /// 只让最新的 active 状态生效；恢复时等待此前的停止操作完成。
  Future<void> setActive(bool active) {
    if (_disposed) return Future<void>.value();
    _active = active;
    final revision = ++_activityRevision;
    _activityQueue = _activityQueue
        .catchError((Object error) {
          debugPrint('Album feedback state transition failed: $error');
        })
        .then((_) async {
          if (revision != _activityRevision || active || _disposed) return;
          try {
            if (!_usesSystemSound) await _sound.stop();
          } catch (error) {
            debugPrint('Album tick sound stop failed: $error');
          }
          if (revision != _activityRevision ||
              _active ||
              _disposed ||
              !_ready) {
            return;
          }
          try {
            await _pulsar.stopHaptics();
          } catch (error) {
            debugPrint('Album haptics stop failed: $error');
          }
        });
    return _activityQueue;
  }

  /// 两类反馈分别调度、分别处理异常，任何一方都不会锁死另一方。
  Future<void> tick({required bool movingLeft, double strength = 1}) {
    if (!_active || _disposed) return Future<void>.value();
    final level = strength.clamp(0.0, 1.0);
    unawaited(_playSound(level));
    unawaited(_playHaptic(level, movingLeft));
    return Future<void>.value();
  }

  Future<void> _playSound(double level) async {
    if (_soundPlaying || !_active || _disposed) return;
    _soundPlaying = true;
    try {
      await _activityQueue;
      if (!_active || _disposed) return;
      if (_usesSystemSound) {
        await SystemSound.play(SystemSoundType.tick).timeout(
          const Duration(seconds: 1),
        );
      } else {
        await _sound.play(level).timeout(const Duration(seconds: 1));
      }
    } catch (error) {
      debugPrint('Album tick sound playback failed: $error');
    } finally {
      _soundPlaying = false;
    }
  }

  Future<void> _playHaptic(double level, bool movingLeft) async {
    if (_hapticPlaying || !_active || _disposed || !_ready) return;
    _hapticPlaying = true;
    try {
      await _activityQueue;
      if (!_active || _disposed || !_ready) return;
      final index = (level * 4).round() * 2 + (movingLeft ? 0 : 1);
      await _players[index].play().timeout(const Duration(seconds: 1));
    } catch (error) {
      // 保留 ready 状态：瞬时原生调用失败不应永久禁用后续震动。
      debugPrint('Album haptics playback failed: $error');
    } finally {
      _hapticPlaying = false;
    }
  }

  /// 释放资源前先阻止新反馈，并等待正在执行的状态切换。
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _active = false;
    ++_activityRevision;
    try {
      await _activityQueue;
      await _preparation;
    } catch (error) {
      debugPrint('Album feedback preparation failed: $error');
    }
    if (!_usesSystemSound) await _sound.dispose();
    for (final composer in _players) {
      try {
        await composer.dispose();
      } catch (error) {
        debugPrint('Album haptics release failed: $error');
      }
    }
    _ready = false;
  }
}
