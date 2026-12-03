import 'package:musaic_audio/musaic_audio.dart';

import 'diagnostics/diagnostic_log.dart';

class AlbumTickSound {
  final _effect = SoundEffect.asset('assets/sounds/ios_wheel_tick.m4a');

  Future<void> prepare() =>
      _run(DiagnosticOperation.prepareAlbumTickSound, _effect.prepare);
  Future<void> play(double volume) =>
      _run(DiagnosticOperation.playAlbumTickSound, () async {
        await _effect.trigger(volume: volume);
      });
  Future<void> stop() =>
      _run(DiagnosticOperation.stopAlbumTickSound, _effect.stop);
  Future<void> dispose() =>
      _run(DiagnosticOperation.disposeAlbumTickSound, _effect.dispose);

  Future<void> _run(
    DiagnosticOperation operation,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (error, stack) {
      diagnosticLog.record(
        DiagnosticEvent.albumFeedbackFailed,
        operation: operation,
        error: error,
        stack: stack,
      );
    }
  }
}
