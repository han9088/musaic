import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:musaic_audio_platform_interface/audio_effect_platform.dart';
import 'package:uuid/uuid.dart';

/// A preloaded, independently owned one-shot sound that can overlap itself.
/// Music playback, queues and audio focus belong to the regular audio player.
final class SoundEffect {
  SoundEffect.asset(this._asset, {int maxVoices = 3})
      : _maxVoices = RangeError.checkValueInInterval(maxVoices, 1, 32) {
    if (_asset.isEmpty) throw ArgumentError.value(_asset, 'asset');
  }

  static Future<SoundEffect> loadAsset(String asset,
      {int maxVoices = 3}) async {
    final effect = SoundEffect.asset(asset, maxVoices: maxVoices);
    await effect.prepare();
    return effect;
  }

  final String _asset;
  final int _maxVoices;
  final _host = AudioEffectPlatform.instance;
  final _id = const Uuid().v4();
  final _retryClock = Stopwatch();
  Future<void>? _preparation;
  Future<void>? _disposal;
  Completer<void>? _abort;
  Timer? _deadline;
  int _generation = 0;
  bool _ready = false;
  bool _closed = false;

  /// Concurrent preparations share one load. Disposal cancels a pending load.
  Future<void> prepare() {
    if (_closed || _ready) return Future.value();
    return _preparation ??= _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final abort = _abort = Completer<void>();
    _deadline = Timer(const Duration(seconds: 10), () {
      abort.completeError(
          TimeoutException('Audio effect preparation timed out'));
    });
    try {
      await Future.any<void>([_loadAsset(generation), abort.future]);
      _ready = !_closed;
    } catch (_) {
      if (_closed) return;
      ++_generation;
      _retryClock
        ..reset()
        ..start();
      await _host.dispose(_id);
      rethrow;
    } finally {
      _deadline?.cancel();
      _deadline = null;
      _abort = null;
      _preparation = null;
    }
  }

  Future<void> _loadAsset(int generation) async {
    // The Windows embedding has no registrar asset lookup. Send the encoded
    // asset once during preparation, never across the channel for a trigger.
    Uint8List? encoded;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      final data = await rootBundle.load(_asset);
      encoded = Uint8List.sublistView(data);
    }
    if (!_closed && generation == _generation) {
      await _host.load(_id, _asset, _maxVoices, encoded);
    }
  }

  /// Returns when the backend accepts or drops this trigger. A late reply
  /// never serializes later triggers. Missed sounds are never queued.
  Future<bool> trigger({double volume = 1}) async {
    if (_closed || !volume.isFinite) return false;
    if (!_ready) {
      _prepareForNextTrigger();
      return false;
    }
    final generation = _generation;
    final start = await _host.trigger(_id, volume.clamp(0, 1).toDouble());
    if (start == EffectStart.needsLoad &&
        !_closed &&
        generation == _generation) {
      ++_generation;
      _ready = false;
      _prepareForNextTrigger();
    }
    return start == EffectStart.accepted;
  }

  void _prepareForNextTrigger() {
    if (_preparation != null ||
        (_retryClock.isRunning &&
            _retryClock.elapsed < const Duration(seconds: 1))) {
      return;
    }
    _retryClock
      ..reset()
      ..start();
    // Recovery prepares the next interaction. This trigger has already been
    // dropped, even if the decoder takes a long time to answer.
    unawaited(prepare().onError((Object _, StackTrace __) {}));
  }

  /// Stops this owner's active voices and keeps the sample ready for reuse.
  Future<void> stop() async {
    if (_ready && !_closed) await _host.stop(_id);
  }

  Future<void> dispose() {
    _closed = true;
    _deadline?.cancel();
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete();
    _abort = null;
    return _disposal ??= _release();
  }

  Future<void> _release() async {
    try {
      await _host.dispose(_id);
    } catch (_) {
      _disposal = null;
      rethrow;
    }
  }
}
