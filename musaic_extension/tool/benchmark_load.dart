import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';

/// 从实验根目录运行。首次样本用于预热，之后每次从文件验签、创建全新实例并卸载。
Future<void> main() async {
  final package = File('.lab/inbox/audius.musaic');
  final public = SimplePublicKey(
    base64Decode((await File('.lab/trust.pub').readAsString()).trim()),
    type: KeyPairType.ed25519,
  );
  final readTimes = <int>[], loadTimes = <int>[];
  for (var i = 0; i <= 15; i++) {
    final clock = Stopwatch()..start();
    final artifact = await ExtensionArtifact.read(package, public);
    if (i > 0) readTimes.add(clock.elapsedMicroseconds);
    final runtime = FlutterEvalRuntime();
    clock.reset();
    try {
      await runtime.initialize();
      await runtime.load(artifact, ExtensionHost(artifact, logger: (_, _) {}));
      if (i > 0) loadTimes.add(clock.elapsedMicroseconds);
    } finally {
      await runtime.dispose();
    }
  }
  void report(String label, List<int> samples) {
    samples.sort();
    final p90 = (samples.length * .9).ceil() - 1;
    stdout.writeln(
      '$label (µs, n=${samples.length})  p50=${samples[samples.length ~/ 2]}  p90=${samples[p90]}',
    );
  }

  report('读取和验签', readTimes);
  report('创建实例', loadTimes);
}
