import 'diagnostic_log.dart';

class AlbumFeedbackStall {
  AlbumFeedbackStall(this.operation);

  final DiagnosticOperation operation;
  final _stopwatch = Stopwatch();

  void start() {
    _stopwatch
      ..reset()
      ..start();
  }

  void finish() => _stopwatch.stop();

  void check() {
    if (!_stopwatch.isRunning || _stopwatch.elapsedMilliseconds < 1000) return;
    // Report the pending request once, only if it blocks a later tick.
    _stopwatch.stop();
    diagnosticLog.record(
      DiagnosticEvent.albumFeedbackStalled,
      operation: operation,
      duration: _stopwatch.elapsed,
    );
  }
}
