import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/artwork/xerox/xerox_disk_cache.dart';
import 'package:musaic/features/artwork/xerox/xerox_raster_request.dart';
import 'package:musaic/services/cache_size.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('musaic-raster-cache-');
    addTearDown(() => root.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  test('five covers keep five disk entries across raster variants', () async {
    final legacy = File('${root.path}/musaic_xerox_rasters_v2/old.png');
    await legacy.create(recursive: true);
    await legacy.writeAsBytes([0]);
    final cache = XeroxDiskCache();
    const entryBytes = 1024 * 1024;
    final bytes = Uint8List(entryBytes);
    for (var cover = 0; cover < 5; cover++) {
      for (var variant = 0; variant < 22; variant++) {
        final request = XeroxRasterRequest(
          identity: 'album-$cover',
          sourceKey: 'artwork-$cover',
          image: const AssetImage('cover.jpg'),
          resolution: variant.isEven ? 512 : 1024,
          originalDecodeResolution: 512,
          devicePixelRatio: 1 + variant / 10,
        );
        await cache.write(request.key, bytes);
      }
    }

    expect(await legacy.exists(), isFalse);
    expect((await readCacheSizes())?.artwork, 5 * (entryBytes + 32));
    await cache.clear();
    expect((await readCacheSizes())?.artwork, 0);
  });

  test(
    'a cold read only reuses the exact raster stored for that cover',
    () async {
      final cache = XeroxDiskCache();
      XeroxRasterKey key(int resolution) => XeroxRasterRequest(
        identity: 'album',
        sourceKey: 'cover',
        image: const AssetImage('cover.jpg'),
        resolution: resolution,
      ).key;

      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xffff0000), BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(16, 16);
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      picture.dispose();
      image.dispose();

      await cache.write(key(8), bytes);
      await cache.write(key(16), bytes);
      final cold = XeroxDiskCache();
      expect(await cold.read(key(8)), isNull);
      await cold.remove(key(8));
      final hit = await cold.read(key(16));
      expect(hit?.width, 16);
      hit?.dispose();
      await cold.remove(key(16));
      expect(await cold.read(key(16)), isNull);
    },
  );

  test('raster files are evicted by bytes as well as count', () async {
    final cache = XeroxDiskCache();
    const entryBytes = 1024 * 1024;
    final bytes = Uint8List(9 * entryBytes);
    for (var index = 0; index < 4; index++) {
      await cache.write(
        XeroxRasterRequest(
          identity: 'album-$index',
          image: const AssetImage('cover.jpg'),
          resolution: 512,
        ).key,
        bytes,
      );
    }
    expect((await readCacheSizes())?.artwork, 3 * (bytes.length + 32));
  });
}
