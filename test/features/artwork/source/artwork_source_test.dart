import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/artwork/cache/original_artwork_cache.dart';
import 'package:musaic/features/artwork/model/artwork_identity.dart';
import 'package:musaic/features/artwork/model/artwork_source.dart';
import 'package:musaic/services/cache_size.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parses directory artwork and preserves its identity', () {
    final source = ArtworkSource.parse('directory:track%2F123');
    expect(source.type, ArtworkSourceType.directory);
    expect(source.value, 'track%2F123');
    expect(source.identity, 'directory:track%2F123');
    expect(source.isDirectory, isTrue);
  });

  test('keeps UI placeholders outside the Artwork source model', () {
    expect(() => ArtworkSource.parse('local:placeholder'), throwsArgumentError);

    final asset = ArtworkSource.parse('assets/albums/cover.png');
    expect(asset.type, ArtworkSourceType.asset);
    expect(asset.identity, 'assets/albums/cover.png');
  });

  test('recognizes only valid HTTP artwork URLs as network sources', () {
    final network = ArtworkSource.parse('https://example.com/cover.jpg');
    expect(network.type, ArtworkSourceType.network);
    expect(network.identity, 'https://example.com/cover.jpg');
  });

  test('keeps artwork identity stable while source version changes', () {
    final first = ArtworkSource.parse(
      'https://example.com/cover.jpg',
      identity: const ArtworkIdentity('apple:album:123'),
      version: const ArtworkVersion('etag-a'),
    );
    final second = ArtworkSource.parse(
      'https://example.com/cover.jpg',
      identity: const ArtworkIdentity('apple:album:123'),
      version: const ArtworkVersion('etag-b'),
    );

    expect(first.identity, second.identity);
    expect(first.cacheKey, isNot(second.cacheKey));
  });

  test(
    'network cache keys change when an explicit artwork version changes',
    () {
      final first = OriginalArtworkCache.cacheKeyFor(
        url: 'https://example.com/cover.jpg',
        identity: 'apple:album:123',
        version: const ArtworkVersion('v1'),
      );
      final second = OriginalArtworkCache.cacheKeyFor(
        url: 'https://example.com/cover.jpg',
        identity: 'apple:album:123',
        version: const ArtworkVersion('v2'),
      );

      expect(first, isNot(second));
      expect(
        OriginalArtworkCache.cacheKeyFor(
          url: 'https://example.com/cover.jpg',
          identity: 'https://example.com/cover.jpg',
        ),
        'https://example.com/cover.jpg',
      );
    },
  );

  test('Audius artwork cache shares a content rendition across nodes', () {
    String key(String host, String file, {String content = 'baeabc234'}) =>
        OriginalArtworkCache.cacheKeyFor(
          url: 'https://$host/content/$content/$file#audius-album',
          identity: 'audius:catalog:album',
        );

    final cover = key('first.example', '480x480.jpg');
    expect(cover, key('second.example', '480x480.jpg'));
    expect(cover, isNot(key('second.example', '150x150.jpg')));
    expect(
      cover,
      isNot(key('second.example', '480x480.jpg', content: 'baedef234')),
    );
  });

  test('the same network file is shared across album identities', () {
    const url = 'https://example.com/cover.jpg';
    expect(
      OriginalArtworkCache.cacheKeyFor(
        url: '$url#album-a',
        identity: 'album-a',
      ),
      OriginalArtworkCache.cacheKeyFor(
        url: '$url#album-b',
        identity: 'album-b',
      ),
    );
  });

  test('legacy album keys reuse an existing download across albums', () async {
    final previousHttp = HttpOverrides.current;
    HttpOverrides.global = _LocalHttpOverrides();
    addTearDown(() => HttpOverrides.global = previousHttp);
    final root = await Directory.systemTemp.createTemp('musaic-original-');
    addTearDown(() => root.delete(recursive: true));
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final legacy = CacheManager(Config('musaic_original_artwork_v2'));
    final bytes = Uint8List.fromList([1, 2, 3]);
    const url = 'https://example.com/shared.jpg';
    for (final album in ['first', 'second']) {
      final oldUrl = '$url#$album';
      final oldKey = base64Url.encode(
        utf8.encode(jsonEncode([album, null, oldUrl])),
      );
      await legacy.putFile(oldUrl, bytes, key: oldKey.replaceAll('=', ''));
    }
    await legacy.dispose();
    expect((await readCacheSizes())?.artwork, 2 * bytes.length);

    final cache = OriginalArtworkCache.instance;
    addTearDown(cache.dispose);
    final files = await Future.wait([
      cache.getArtwork(url, identity: 'first'),
      cache.getArtwork('$url#second', identity: 'second'),
    ]);
    expect(files.first.file.path, files.last.file.path);
    expect(await files.first.file.readAsBytes(), bytes);
    expect((await readCacheSizes())?.artwork, bytes.length);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requestStarted = Completer<void>();
    final allowResponse = Completer<void>();
    server.listen((request) async {
      requestStarted.complete();
      await allowResponse.future;
      request.response.statusCode = HttpStatus.notModified;
      request.response.headers.set(
        HttpHeaders.cacheControlHeader,
        'max-age=300',
      );
      await request.response.close();
    });
    addTearDown(() async {
      if (!allowResponse.isCompleted) allowResponse.complete();
      await server.close(force: true);
    });
    final expiredUrl = 'http://127.0.0.1:${server.port}/cover.jpg';
    final expired = await cache.putFile(
      expiredUrl,
      bytes,
      maxAge: const Duration(seconds: -1),
    );
    final artwork = await cache
        .getArtwork(expiredUrl, identity: 'expired')
        .timeout(const Duration(seconds: 2));
    expect(artwork.file.path, expired.path);
    expect(requestStarted.isCompleted, isFalse);
    final refresh = cache.revalidateArtwork(
      expiredUrl,
      key: expiredUrl,
      artwork: artwork,
    );
    await requestStarted.future.timeout(const Duration(seconds: 2));
    expect(await artwork.file.readAsBytes(), bytes);
    allowResponse.complete();
    await refresh;
    expect(
      (await cache.getFileFromCache(expiredUrl))!.validTill
          .isAfter(DateTime.now()),
      isTrue,
    );
    await cache.emptyCache();
    expect((await readCacheSizes())?.artwork, 0);
  });
}

class _LocalHttpOverrides extends HttpOverrides {}
