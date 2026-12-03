import 'dart:async';

import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

/// An Android one-shot effect. Effects that use the same asset share decoding.
/// Each effect can stop or release its own streams independently.
final class AndroidSoundPool {
  AndroidSoundPool.asset(this.asset, {this.maxStreams = 3}) {
    RangeError.checkValueInInterval(maxStreams, 1, 32, 'maxStreams');
    if (asset.isEmpty) throw ArgumentError.value(asset, 'asset');
  }

  static const _channel = MethodChannel('com.deskbtm.musaic.audio.sound_pool');
  static const _decodeTimeout = Duration(seconds: 10);
  final String asset;
  final int maxStreams;
  final _id = const Uuid().v4();
  final _retryClock = Stopwatch();
  Future<void>? _preparation;
  Future<void>? _disposal;
  Completer<void>? _abortLoad;
  Timer? _deadline;
  bool _ready = false;
  bool _closed = false;
  int _generation = 0;

  /// Concurrent calls share one load. Disposal also cancels a pending load.
  Future<void> prepare() {
    if (_closed || _ready) return Future.value();
    return _preparation ??= _load();
  }

  Future<void> _load() async {
    _generation++;
    final abort = _abortLoad = Completer<void>();
    _deadline = Timer(_decodeTimeout, () {
      abort.completeError(TimeoutException(
          'SoundPool did not finish decoding', _decodeTimeout));
    });
    try {
      await Future.any<void>([
        _channel.invokeMethod<void>('load', {
          'id': _id,
          'asset': asset,
          'maxStreams': maxStreams,
        }),
        abort.future
      ]);
      _ready = !_closed;
    } catch (_) {
      if (_closed) return;
      _retryClock
        ..reset()
        ..start();
      // A decoder can fail to call back. Remove this owner before retrying.
      await _channel.invokeMethod<void>('dispose', {'id': _id});
      rethrow;
    } finally {
      _deadline?.cancel();
      _deadline = null;
      _abortLoad = null;
      _preparation = null;
    }
  }

  /// Returns true only if Android started a stream for this trigger.
  /// Ticks missed while preparing or recovering are never replayed.
  Future<bool> play({double volume = 1}) async {
    if (_closed) return false;
    if (!_ready) {
      await _prepareForNextTick();
      return false;
    }
    final generation = _generation;
    try {
      await _channel.invokeMethod<void>('play', {
        'id': _id,
        'volume': volume.clamp(0.0, 1.0),
      });
      return true;
    } on PlatformException catch (error) {
      if (_closed) return false;
      if (error.code != 'soundPoolNotReady') rethrow;
      if (generation != _generation) return false;
      _generation++;
      _ready = false;
      await _prepareForNextTick();
      return false;
    }
  }

  Future<void> _prepareForNextTick() async {
    if (_preparation != null) return;
    if (_retryClock.isRunning &&
        _retryClock.elapsed < const Duration(seconds: 1)) return;
    _retryClock
      ..reset()
      ..start();
    await prepare();
  }

  Future<void> stop() async {
    if (_ready && !_closed) {
      await _channel.invokeMethod<void>('stop', {'id': _id});
    }
  }

  Future<void> dispose() {
    _closed = true;
    _deadline?.cancel();
    final abort = _abortLoad;
    if (abort != null && !abort.isCompleted) abort.complete();
    return _disposal ??= _release();
  }

  Future<void> _release() async {
    try {
      await _channel.invokeMethod<void>('dispose', {'id': _id});
    } catch (_) {
      _disposal = null;
      rethrow;
    }
  }
}
