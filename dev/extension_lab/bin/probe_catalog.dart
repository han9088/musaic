import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';

/// Opt-in live regression through the same signed package and grants as Laboratory.
Future<NetworkReply> _publicProxy(
  String method,
  Uri uri,
  void Function() check,
) async {
  if (method != 'GET' || uri.origin != 'https://api.deezer.com') {
    throw StateError('Probe only supports public Deezer reads');
  }
  check();
  final result = await Process.run('curl', [
    '--silent',
    '--show-error',
    '--max-time',
    '15',
    '--max-filesize',
    '262144',
    '--proto',
    '=https',
    '--write-out',
    '\n%{http_code}',
    uri.toString(),
  ]);
  check();
  if (result.exitCode != 0)
    throw StateError('Public catalog HTTP request failed');
  final output = result.stdout as String, pos = output.lastIndexOf('\n');
  return NetworkReply(
    int.parse(output.substring(pos + 1)),
    output.substring(0, pos),
  );
}

Future<void> main(List<String> args) async {
  final key = SimplePublicKey(
    base64Decode(
      (await File(
        '../../assets/extension_lab/trust.pub',
      ).readAsString()).trim(),
    ),
    type: KeyPairType.ed25519,
  );
  final artifact = await ExtensionArtifact.read(
    File('examples/deezer_catalog/deezer.musaic'),
    key,
  );
  final host = ExtensionHost(
    artifact,
    logger: (_, _) {},
    transport: args.contains('--system-proxy') ? _publicProxy : null,
  )..network.grant(0);
  final runtime = FlutterEvalRuntime(timeout: const Duration(seconds: 30));
  try {
    await runtime.initialize();
    final source = await runtime.load(artifact, host);
    final album = (await source.queryAlbums(
      const CatalogQuery(
        item: ResourceId('deezer_catalog', MusicResourceKind.album, '302127'),
      ),
    )).items.single;
    final artist = (await source.queryArtists(
      const CatalogQuery(
        item: ResourceId('deezer_catalog', MusicResourceKind.artist, '27'),
      ),
    )).items.single;
    final playlist = (await source.queryPlaylists(
      const CatalogQuery(text: 'Daft Punk', limit: 1),
    )).items.single;
    final track = (await source.queryTracks(
      CatalogQuery(parent: album.ref, limit: 1),
    )).items.first;
    final cover = (await source.queryArtwork(
      CatalogQuery(parent: album.ref),
    )).items.single;
    final missing = await source.queryAlbums(
      const CatalogQuery(
        item: ResourceId(
          'deezer_catalog',
          MusicResourceKind.album,
          '999999999999999999',
        ),
      ),
    );
    if (missing.items.isNotEmpty)
      throw StateError('Expected an empty exact lookup');
    stdout.writeln(
      '${artist.title} / ${album.title} / ${track.title}\nPlaylist: ${playlist.title} (${playlist.ref.id})\nCover: ${cover.url}',
    );
  } finally {
    await runtime.dispose();
    host.close();
  }
}
