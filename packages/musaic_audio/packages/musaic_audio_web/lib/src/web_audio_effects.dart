import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:musaic_audio_platform_interface/audio_effect_platform.dart';
import 'package:web/web.dart' as web;

class WebAudioEffects extends AudioEffectHostApi {
  final _owners = <String, _Sample>{};
  web.AudioContext? _context;
  bool _resuming = false;
  late final JSFunction _gesture = _resume.toJS;
  static const _gestures = ['pointerdown', 'pointerup', 'touchend', 'keydown'];

  web.AudioContext _open() {
    final current = _context;
    if (current != null) return current;
    final context = web.AudioContext(
        web.AudioContextOptions(latencyHint: 'interactive'.toJS));
    _context = context;
    for (final event in _gestures) {
      web.window.addEventListener(event, _gesture, true.toJS);
    }
    return context;
  }

  void _resume(web.Event event) {
    // Touch activation happens on release. Calling resume on touch-down can
    // leave its promise pending and block the subsequent unlocking gesture.
    if (!event.isTrusted ||
        (event.type == 'pointerdown' &&
            (event as web.PointerEvent).pointerType != 'mouse')) {
      return;
    }
    final context = _context;
    if (context == null || context.state == 'running' || _resuming) return;
    _resuming = true;
    // resume() must be invoked within a real browser gesture. Never enqueue
    // a source while suspended: every missed tick would sound on unlock.
    unawaited(context
        .resume()
        .toDart
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() {
      if (identical(_context, context)) _resuming = false;
    }));
  }

  @override
  Future<void> load(
      String id, String asset, int maxVoices, Uint8List? encoded) async {
    final context = _open();
    final sample = _Sample(maxVoices);
    _owners[id]?.stop();
    _owners[id] = sample;
    try {
      final data = await rootBundle.load(asset);
      // decodeAudioData detaches its input; keep Flutter's asset cache intact.
      final bytes = Uint8List.fromList(Uint8List.sublistView(data));
      final buffer = await context.decodeAudioData(bytes.buffer.toJS).toDart;
      if (identical(_owners[id], sample)) sample.buffer = buffer;
    } catch (_) {
      if (identical(_owners[id], sample)) await dispose(id);
      rethrow;
    }
  }

  @override
  Future<EffectStart> trigger(String id, double volume) async {
    final sample = _owners[id];
    final context = _context;
    if (context == null || sample?.buffer == null) return EffectStart.needsLoad;
    if (context.state != 'running') return EffectStart.dropped;
    sample!.play(context, volume);
    return EffectStart.accepted;
  }

  @override
  Future<void> stop(String id) async => _owners[id]?.stop();

  @override
  Future<void> dispose(String id) async {
    _owners.remove(id)?.stop();
    final context = _context;
    if (_owners.isNotEmpty || context == null) return;
    _context = null;
    _resuming = false;
    for (final event in _gestures) {
      web.window.removeEventListener(event, _gesture, true.toJS);
    }
    await context.close().toDart;
  }
}

class _Sample {
  _Sample(this.maxVoices);
  final int maxVoices;
  web.AudioBuffer? buffer;
  final _voices = <web.AudioBufferSourceNode, web.GainNode>{};

  void play(web.AudioContext context, double volume) {
    if (_voices.length >= maxVoices) _remove(_voices.keys.first, stop: true);
    final source = context.createBufferSource()..buffer = buffer;
    final gain = context.createGain();
    gain.gain.value = volume;
    source.connect(gain);
    gain.connect(context.destination);
    _voices[source] = gain;
    source.onended = ((web.Event _) => _remove(source, stop: false)).toJS;
    source.start();
  }

  void _remove(web.AudioBufferSourceNode source, {required bool stop}) {
    final gain = _voices.remove(source);
    if (gain == null) return;
    source.onended = null;
    if (stop) source.stop();
    source.disconnect();
    gain.disconnect();
  }

  void stop() {
    while (_voices.isNotEmpty) {
      _remove(_voices.keys.first, stop: true);
    }
  }
}
