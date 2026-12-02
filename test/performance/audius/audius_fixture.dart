import 'dart:async';
import 'dart:convert';

import 'package:audius_sdk/audius_sdk.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:musaic/features/artwork/cache/original_artwork_cache.dart';
import 'package:musaic/services/music/audius_music_provider.dart';
import 'package:musaic/storage/music/music_index.dart';

import '../artwork_fixtures.dart';

/// Only the fixture host is intercepted. The SDK, provider, disk cache and
/// decoders still handle the same catalog and HTTPS artwork URLs as the app.
class AudiusFixtureClient extends http.BaseClient {
  final _network = http.Client();
  static const host = 'audius-perf.invalid';
  AudiusArtworkFixture? active;

  void installForArtwork() {
    http.runWithClient(() => OriginalArtworkCache.instance, () => this);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.host != host) return _network.send(request);
    final fixture = active;
    if (fixture == null) return Future.value(_response(410));
    return fixture.serve(request.url);
  }

  @override
  void close() => _network.close();
}

class AudiusArtworkFixture {
  AudiusArtworkFixture(this.bytes, {required this.allFailed});
  final Uint8List bytes;
  final bool allFailed;
  final run = DateTime.now().microsecondsSinceEpoch.toString();
  final release = Completer<void>();
  final attempts = <int, int>{};
  int catalogs = 0, pending = 0, failures = 0, recovered = 0;

  static Future<AudiusArtworkFixture> load({required bool allFailed}) async {
    final data = await rootBundle.load(benchmarkCoverAsset);
    return AudiusArtworkFixture(
      Uint8List.sublistView(data),
      allFailed: allFailed,
    );
  }

  AudiusMusicProvider provider(AudiusFixtureClient client) =>
      AudiusMusicProvider(
        sdk: AudiusSdk(
          baseUrl: 'https://${AudiusFixtureClient.host}/v1',
          httpClient: client,
        ),
      );

  Future<http.StreamedResponse> serve(Uri uri) async {
    if (uri.path == '/v1/playlists/trending' &&
        uri.queryParameters['type'] == 'album') {
      catalogs++;
      final albums = [
        for (var i = 0; i < MusicIndex.audiusCatalogLimit; i++)
          {
            'id': 'perf-$run-$i',
            'playlist_name': 'Album $i',
            'is_album': true,
            'track_count': 2,
            'user': {'id': 'artist-$i', 'name': 'Artist $i'},
            if (allFailed || i % 4 != 0)
              'artwork': {
                '480x480':
                    'https://${AudiusFixtureClient.host}/content/b${String.fromCharCode(97 + i % 26)}/480x480.jpg?run=$run&id=$i',
              },
          },
      ];
      return _response(
        200,
        utf8.encode(jsonEncode({'data': albums})),
        'application/json',
      );
    }
    if (uri.queryParameters['run'] != run) return _response(410);
    final id = int.parse(uri.queryParameters['id']!);
    final attempt = attempts.update(id, (n) => n + 1, ifAbsent: () => 1);
    if (allFailed || (id % 4 == 2 && attempt == 1)) {
      failures++;
      return _response(503);
    }
    if (id % 4 == 1 && !release.isCompleted) {
      pending++;
      try {
        await release.future;
      } finally {
        pending--;
      }
    }
    if (id % 4 == 2 && attempt == 2) recovered++;
    return _response(200, bytes, 'image/jpeg');
  }

  void releaseCovers() {
    if (!release.isCompleted) release.complete();
  }
}

http.StreamedResponse _response(
  int code, [
  List<int> bytes = const [],
  String type = 'text/plain',
]) => http.StreamedResponse(
  Stream.value(bytes),
  code,
  contentLength: bytes.length,
  headers: {'content-type': type},
);
