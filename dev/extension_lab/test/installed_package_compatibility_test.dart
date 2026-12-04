import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';
import 'package:test/test.dart';

void main() {
  for (final (directory, id, method, argument) in [
    ('audius_extension', 'audius', 'search', 'demo'),
    (
      'deezer_catalog',
      'deezer',
      'queryTracks',
      <String, dynamic>{'text': 'demo', 'limit': 10},
    ),
    ('record_shelf', 'record_shelf', 'currentUser', null),
    ('record_shelf_cookie', 'record_shelf_cookie', 'currentUser', null),
  ]) {
    test(
      'existing signed $id package executes with its original host bridge',
      () async {
        final key = SimplePublicKey(
          base64Decode(
            (await File(
              '../../assets/extension_lab/trust.pub',
            ).readAsString()).trim(),
          ),
          type: KeyPairType.ed25519,
        );
        final package = await ExtensionArtifact.read(
          File('examples/$directory/$id.musaic'),
          key,
        );
        final runtime = FlutterEvalRuntime();
        addTearDown(runtime.dispose);
        await runtime.initialize();
        var calls = 0;
        final host = ExtensionHost(
          package,
          logger: (_, _) {},
          transport: (_, _, _) async {
            calls++;
            return const NetworkReply(200, '{"data":[]}');
          },
        );
        final instance = await runtime.load(package, host);
        if (package.config.account == null) {
          for (var i = 0; i < host.network.rules.length; i++) {
            host.network.grant(i);
          }
          final result = await instance.invoke(method, argument);
          expect(result, isA<Map>());
          expect(calls, greaterThan(0));
        } else {
          await expectLater(
            instance.invoke(method, argument),
            throwsA(
              isA<ExtensionRuntimeException>().having(
                (e) => e.message,
                'reason',
                contains('Account unavailable'),
              ),
            ),
          );
        }
      },
    );
  }
}
