import 'dart:async';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter/widgets.dart';

import '../../services/music/music_models.dart';
import '../../storage/session/app_session_store.dart';
import '../music/playback/album_playback.dart';

/// Captures settled canvas changes and playback without listening to render
/// ticks. Lifecycle flushes also capture the final position on both surfaces.
final class SessionCheckpoint {
  SessionCheckpoint({
    required this._store,
    required AppSession? initial,
    required AlbumPlayback playback,
    required this._readCanvas,
  }) : _playback = playback,
       _canvas = initial?.canvas,
       _savedPlayback = initial?.playback,
       _source = initial?.source,
       _lastWritten = initial,
       _pendingRestore = initial?.playback {
    _lifecycle = AppLifecycleListener(onHide: flush, onDetach: flush);
    playback.onCheckpointChanged = _capturePlayback;
  }

  final AppSessionStore _store;
  final AlbumPlayback _playback;
  final CanvasCheckpoint Function() _readCanvas;
  late final AppLifecycleListener _lifecycle;
  CanvasCheckpoint? _canvas;
  PlaybackCheckpoint? _savedPlayback;
  PlaybackCheckpoint? _pendingRestore;
  String? _source;
  AppSession? _lastWritten;
  AppSession? _nextWrite;
  bool _writing = false;
  Timer? _progressTimer;
  Timer? _viewTimer;

  void restorePlayback(String? provider) {
    final saved = _pendingRestore;
    if (saved == null || provider != saved.provider) return;
    _pendingRestore = null;
    unawaited(_playback.restore(saved));
  }

  void switchWebSource(String source) {
    _source = source;
    _clearPlayback();
    _save();
  }

  void clearPlayback() {
    _pendingRestore = null;
    if (_savedPlayback == null) return;
    _clearPlayback();
    _save();
  }

  void _clearPlayback() {
    _pendingRestore = null;
    _savedPlayback = null;
    _progressTimer?.cancel();
    _progressTimer = null;
  }

  void captureCanvas() {
    _canvas = _readCanvas();
    _save();
  }

  void scheduleCanvasCapture() {
    _viewTimer?.cancel();
    _viewTimer = Timer(const Duration(milliseconds: 300), captureCanvas);
  }

  void _capturePlayback() {
    final current = _playback.checkpoint;
    if (current?.playing == true) {
      _progressTimer ??= Timer.periodic(
        const Duration(seconds: 5),
        (_) => _capturePlayback(),
      );
    } else {
      _progressTimer?.cancel();
      _progressTimer = null;
    }
    if (current != null) {
      _savedPlayback = current;
      _save();
    } else if (_playback.queueEnded) {
      clearPlayback();
    }
  }

  void flush() {
    _canvas = _readCanvas();
    _capturePlayback();
    _save();
  }

  void _save() {
    _nextWrite = (canvas: _canvas, playback: _savedPlayback, source: _source);
    if (!_writing) unawaited(_writeLatest());
  }

  Future<void> _writeLatest() async {
    _writing = true;
    while (_nextWrite != null) {
      final session = _nextWrite!;
      _nextWrite = null;
      if (session == _lastWritten) continue;
      try {
        await _store.write(session);
        _lastWritten = session;
      } on MissingPluginException {
        // The session continues to work in memory without a platform store.
      } catch (error) {
        debugPrint('Could not write app session: ${error.runtimeType}');
      }
    }
    _writing = false;
  }

  void dispose() {
    flush();
    _lifecycle.dispose();
    _viewTimer?.cancel();
    _progressTimer?.cancel();
    _playback.onCheckpointChanged = null;
  }
}
