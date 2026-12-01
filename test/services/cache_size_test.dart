import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/services/cache_size.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('counts only cache files and counts shared directories once', () async {
    final root = await Directory.systemTemp.createTemp('musaic-cache-size-');
    addTearDown(() => root.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    for (final (path, bytes) in [
      ('musaic_query_artwork/cover.png', 120),
      ('musaic_audio_cache/remote/track.mp3', 500),
      ('custom_artwork/cover.png', 999),
    ]) {
      final file = File('${root.path}/$path');
      await file.create(recursive: true);
      await file.writeAsBytes(List.filled(bytes, 0));
    }

    expect(await readCacheSizes(), (music: 500, artwork: 120));
    await Directory('${root.path}/musaic_query_artwork')
        .delete(recursive: true);
    expect(await readCacheSizes(), (music: 500, artwork: 0));
  });
}
