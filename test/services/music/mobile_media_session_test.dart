import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/services/cache_size.dart';
import 'package:musaic/services/music/demo_music_provider.dart';
import 'package:musaic/services/music/mobile_media_session.dart';
import 'package:musaic/services/music/music_models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const first = (
    provider: 'demo',
    id: '1',
    kind: MusicKind.song,
    source: MusicSource.catalog,
    storefront: null,
  );
  const second = (
    provider: 'demo',
    id: '2',
    kind: MusicKind.song,
    source: MusicSource.catalog,
    storefront: null,
  );
  MusicPlayback playing(
    MusicReference ref, {
    Duration position = Duration.zero,
  }) => (
    status: MusicPlaybackStatus.playing,
    currentItem: ref,
    position: position,
    duration: const Duration(minutes: 3),
    isPlaying: true,
    isBuffering: false,
    error: null,
  );

  test('background track changes retain the canvas, and a replaced source starts clean', () {
    final session = MobileMediaSession();
    final provider = DemoMusicProvider([]);
    final replacement = DemoMusicProvider([]);
    addTearDown(provider.dispose);
    addTearDown(replacement.dispose);
    session.bind(provider);
    final art = Uri.file('/canvas.png');
    session.update(playing(first));
    session.setArtwork(first, art);
    session.update(playing(second));
    session.setArtwork(first, Uri.file('/stale.png'));
    expect(session.mediaItem.value?.id, endsWith('/2'));
    expect(session.mediaItem.value?.artUri, art);

    session.bind(replacement);
    expect(
      session.playbackState.value.processingState,
      AudioProcessingState.idle,
    );
    expect(session.mediaItem.value, isNull);
    session.update(playing(first));
    expect(session.mediaItem.value?.artUri, isNull);
  });

  test(
    'position ticks reuse media metadata and seek updates the system clock',
    () {
      final session = MobileMediaSession();
      session.update(playing(first));
      final item = session.mediaItem.value;
      final state = session.playbackState.value;
      session.update(
        playing(first, position: const Duration(milliseconds: 120)),
      );
      expect(session.mediaItem.value, same(item));
      expect(session.playbackState.value, same(state));
      session.update(playing(first, position: const Duration(seconds: 20)));
      expect(
        session.playbackState.value.updatePosition,
        const Duration(seconds: 20),
      );
      expect(session.mediaItem.value, same(item));
    },
  );

  test(
    'identical lock screen frames reuse a URI and writes stay bounded',
    () async {
      final root = await Directory.systemTemp.createTemp('musaic-lock-screen-');
      addTearDown(() => root.delete(recursive: true));
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => root.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final session = MobileMediaSession()..update(playing(first));
      final frames = await Future.wait([
        session.cacheArtwork(Uint8List.fromList([1])),
        session.cacheArtwork(Uint8List.fromList([1])),
      ]);
      expect(frames.first, isNotNull);
      expect(frames.first, frames.last);
      expect((await readCacheSizes())?.artwork, 1);
      session.setArtwork(first, frames.first!);
      for (final value in [2, 3, 4, 5]) {
        expect(
          await session.cacheArtwork(Uint8List.fromList([value])),
          isNot(frames.first),
        );
      }
      expect(await File.fromUri(frames.first!).exists(), isTrue);
      expect((await readCacheSizes())?.artwork, 3);

      final pendingFrame = session.cacheArtwork(Uint8List.fromList([6]));
      final clearing = session.clearArtworkCache();
      expect(await pendingFrame, isNull);
      await clearing;
      expect((await readCacheSizes())?.artwork, 0);
    },
  );
}
