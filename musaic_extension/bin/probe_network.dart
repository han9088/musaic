import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';

/// 仅为样例中的 GET https://example.com/ 授权，并经真实 TLS 连接执行一次。
Future<void> main() async {
  const target = 'https://example.com/';
  final key = SimplePublicKey(
    base64Decode(await File('.lab/trust.pub').readAsString()),
    type: KeyPairType.ed25519,
  );
  final artifact = await ExtensionArtifact.verify(
    await File('.lab/inbox/catalog.musaic').readAsBytes(),
    key,
  );
  final rule = artifact.config.permissions.single;
  if (rule.origin != 'https://example.com' ||
      rule.methods.single.name != 'get' ||
      rule.paths.single != '/') {
    throw StateError('Unexpected permission declaration');
  }
  final host = ExtensionHost(
    artifact,
    logger: (id, message) => stdout.writeln('$id $message'),
  );
  final runtime = FlutterEvalRuntime(timeout: const Duration(seconds: 15));
  await runtime.initialize();
  try {
    final instance = await runtime.load(artifact, host);
    host.network.grant(0);
    final body = await instance.invoke('fetch', target) as String;
    if (!body.contains('Example Domain'))
      throw StateError(
        'Unexpected HTTPS response (length ${body.length}, prefix ${body.substring(0, body.length.clamp(0, 120))})',
      );
    stdout.writeln(
      'PASS: verified TLS and example.com response through signed extension',
    );
  } finally {
    await runtime.dispose();
  }
}
