// 文件职责：应用级服务、平台适配与辅助能力。

import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'audio/musaic_audio_platform.dart';
import 'audio/musaic_sound.dart';
import 'diagnostics/album_feedback_stall.dart';
import 'diagnostics/diagnostic_log.dart';

/// 封装或定义专辑刻度音音效相关类型与行为，负责应用级服务、平台适配与辅助能力。
class AlbumTickSound {
  static const _macChannel = MethodChannel(
    'com.deskbtm.musaic.album_tick_sound',
  );

  int? _macPlayer;
  AudioPool? _pool;
  final _sounds = <MusaicSound>[];
  final _available = <MusaicSound>[];
  final _stops = <StopFunction>{};
  final _startStall = AlbumFeedbackStall(
    DiagnosticOperation.playAlbumTickSound,
  );
  Future<StopFunction>? _starting;
  bool _disposed = false;

  /// 准备并调度后续任务，用于应用级服务、平台适配与辅助能力。
  Future<void> prepare() async {
    if (_disposed) return;
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
        final player = await _macChannel.invokeMethod<int>('prepare');
        if (_disposed && player != null) {
          await _macChannel.invokeMethod<void>('dispose', player);
        } else {
          _macPlayer = player;
        }
        return;
      }
      // Android's SoundPool plays the preloaded sample without a media seek.
      if (usesMusaicAudio && defaultTargetPlatform != TargetPlatform.android) {
        _sounds.addAll(List.generate(3, (_) => MusaicSound()));
        for (final sound in _sounds) {
          await sound.prepare('assets/sounds/ios_wheel_tick.m4a');
        }
        if (!_disposed) _available.addAll(_sounds);
        return;
      }
      _pool = await AudioPool.create(
        source: AssetSource('sounds/ios_wheel_tick.m4a'),
        minPlayers: 3,
        maxPlayers: 3,
        playerMode: defaultTargetPlatform == TargetPlatform.macOS
            ? PlayerMode.mediaPlayer
            : PlayerMode.lowLatency,
        audioContext: AudioContext(
          iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
          android: const AudioContextAndroid(
            audioFocus: AndroidAudioFocus.none,
            usageType: AndroidUsageType.assistanceSonification,
          ),
        ),
      );
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.albumFeedbackFailed,
        operation: DiagnosticOperation.prepareAlbumTickSound,
        error: error,
        stack: stack,
      );
    }
  }

  /// 执行当前模块中的播放操作，用于应用级服务、平台适配与辅助能力。
  Future<void> play(double volume) async {
    if (_disposed) return;
    if (_macPlayer case final player?) {
      try {
        await _macChannel.invokeMethod<bool>('play', {
          'id': player,
          'volume': volume,
        });
      } catch (error, stack) {
        _recordStartFailure(error, stack);
      }
      return;
    }
    if (_starting != null) {
      _startStall.check();
      return;
    }
    if (_stops.length >= 3) return;
    final pool = _pool;
    if (pool == null && _available.isEmpty) return;
    _startStall.start();
    try {
      final start = _starting =
          pool?.start(volume: volume) ?? _startNative(volume);
      final stop = await start;
      _stops.add(stop);
      // 低延迟播放模式不会提供完成回调；音效资源本身时长为 65 毫秒。
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 80), () async {
          if (_stops.remove(stop)) await _stopPlayback(stop);
        }),
      );
    } catch (error, stack) {
      _recordStartFailure(error, stack);
    } finally {
      _starting = null;
      _startStall.finish();
    }
  }

  void _recordStartFailure(Object error, StackTrace stack) {
    diagnosticLog.record(
      DiagnosticEvent.albumFeedbackFailed,
      operation: DiagnosticOperation.playAlbumTickSound,
      error: error,
      stack: stack,
    );
  }

  Future<StopFunction> _startNative(double volume) async {
    final sound = _available.removeLast();
    try {
      await sound.start(volume: volume);
    } catch (_) {
      if (!_disposed) _available.add(sound);
      rethrow;
    }
    return () async {
      try {
        await sound.pause();
      } finally {
        if (!_disposed) _available.add(sound);
      }
    };
  }

  /// 控制流程的开始、暂停、取消或结束，用于应用级服务、平台适配与辅助能力。
  Future<void> stop() async {
    if (_macPlayer case final player?) {
      await _stopPlayback(() => _macChannel.invokeMethod<void>('stop', player));
      return;
    }
    try {
      await _starting;
    } catch (_) {
      // 播放器会自行上报播放失败。
    }
    final stops = _stops.toList();
    _stops.clear();
    for (final stop in stops) {
      await _stopPlayback(stop);
    }
  }

  Future<void> _stopPlayback(StopFunction stop) async {
    try {
      await stop();
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.albumFeedbackFailed,
        operation: DiagnosticOperation.stopAlbumTickSound,
        error: error,
        stack: stack,
      );
    }
  }

  /// 释放控制器、订阅、动画及其他持有资源，用于应用级服务、平台适配与辅助能力。
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final macPlayer = _macPlayer;
    _macPlayer = null;
    final pool = _pool;
    _pool = null;
    if (macPlayer == null) await stop();
    _available.clear();
    try {
      await Future.wait([
        if (macPlayer != null)
          _macChannel.invokeMethod<void>('dispose', macPlayer),
        if (pool != null) pool.dispose(),
        for (final sound in _sounds) sound.dispose(),
      ]);
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.albumFeedbackFailed,
        operation: DiagnosticOperation.disposeAlbumTickSound,
        error: error,
        stack: stack,
      );
    }
  }
}
