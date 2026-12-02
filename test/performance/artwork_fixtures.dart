import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:musaic/services/mock_album_cache.dart';

enum ArtworkSample {
  cached,
  localMissing,
  mediaStore,
  onlineSlow,
  onlineRetry,
  corruptFile,
  onlineMissing,
  mixed,
  largeLibrary,
  xerox,
}

const benchmarkCoverAsset = 'assets/albums/02_rooms_without_echo.jpg';

class ArtworkFixtures {
  ArtworkFixtures(this._server, this._bytes, this.catalog);
  final List<Map<String, dynamic>> catalog;
  final HttpServer _server;
  final Uint8List _bytes;
  final requests = <String, int>{};
  final nativeReads = <int, int>{};
  ArtworkSample? active;
  Completer<void> _finished = Completer();
  void finishSample() {
    active = null;
    _finished.complete();
    _finished = Completer();
  }

  static Future<ArtworkFixtures> start() async {
    final data = await rootBundle.load(benchmarkCoverAsset);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixtures = ArtworkFixtures(
      server,
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      await MockAlbumCache().load(),
    );
    server.listen(fixtures.serve);
    return fixtures;
  }

  Future<void> serve(HttpRequest request) async {
    final path = request.uri.pathSegments;
    final id = int.parse(path.last);
    final sample = ArtworkSample.values.byName(path.first);
    final attempt = requests.update(
      request.uri.path,
      (n) => n + 1,
      ifAbsent: () => 1,
    );
    final response = request.response;
    try {
      if (active == sample &&
          (sample == ArtworkSample.mixed ||
              sample == ArtworkSample.onlineSlow)) {
        await Future.any([
          Future<void>.delayed(Duration(milliseconds: id.isEven ? 600 : 6000)),
          _finished.future,
        ]);
      }
      if (active != sample) {
        response.statusCode = HttpStatus.gone;
      } else if (sample == ArtworkSample.onlineMissing ||
          (sample == ArtworkSample.onlineRetry && attempt == 1) ||
          (sample == ArtworkSample.mixed && id % 3 != 0)) {
        response.statusCode = HttpStatus.serviceUnavailable;
      } else {
        response.headers.contentType = ContentType('image', 'jpeg');
        response.add(
          sample == ArtworkSample.corruptFile && attempt == 1
              ? [1, 2, 3]
              : _bytes,
        );
      }
      await response.close();
    } on IOException {
      // A sample can end before a delayed transfer finishes.
    }
  }

  Future<Uint8List?> readLocal(MethodCall call) async {
    if (call.method != 'queryArtwork') throw MissingPluginException();
    final id = call.arguments['id'] as int;
    final attempt = nativeReads.update(id, (n) => n + 1, ifAbsent: () => 1);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (id % 3 == 0 || (id % 3 == 1 && attempt == 1)) return null;
    return _bytes;
  }

  Future<void> close() async {
    finishSample();
    await _server.close(force: true);
  }

  int attemptsFor(ArtworkSample sample) => requests.entries
      .where((entry) => entry.key.startsWith('/${sample.name}/'))
      .fold(0, (count, entry) => count + entry.value);

  List<Map<String, dynamic>> albums(ArtworkSample sample) {
    if (sample == ArtworkSample.largeLibrary) {
      return List.generate(
        512,
        (i) => {...catalog[i % catalog.length], 'id': 'library-$i'},
      );
    }
    if (sample == ArtworkSample.xerox) return catalog;
    // One cover repeats across many cells in the recovery cases. The other
    // catalogs exceed the small-atlas limit and exercise the widget grid.
    final count = switch (sample) {
      ArtworkSample.cached => 1,
      ArtworkSample.onlineRetry || ArtworkSample.corruptFile => 1,
      _ => 64,
    };
    return List.generate(
      count,
      (id) => {
        'id': '${sample.name}-$id',
        'title': 'Album $id',
        'artist': 'Artist $id',
        'asset': switch (sample) {
          ArtworkSample.cached => benchmarkCoverAsset,
          ArtworkSample.localMissing => 'local:$id',
          ArtworkSample.mediaStore => 'media-store:$id?modified=1',
          _ => 'http://127.0.0.1:${_server.port}/${sample.name}/$id',
        },
      },
    );
  }
}
