import 'package:audius_sdk/audius_sdk.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musaic/config/env.dart';
import 'package:musaic/services/music/audius_music_provider.dart';
import 'package:musaic/services/music/music_provider.dart';

void main() => runAudiusGaplessTest();

void runAudiusGaplessTest({bool clearTestCache = false}) {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Audius public streams advance in the native queue', (
    tester,
  ) async {
    await tester.runAsync(() async {
      if (clearTestCache) await AudiusMusicProvider.clearAudioCache();
      final provider = AudiusMusicProvider(
        sdk: AudiusSdk(apiKey: Env.audiusApiKey),
      );
      addTearDown(provider.dispose);
      final items = <MusicReference>[
        for (final id in ['Jpr6KYY', 'M2l69g9'])
          (
            provider: AudiusMusicProvider.providerId,
            id: id,
            kind: MusicKind.song,
            source: MusicSource.catalog,
            storefront: null,
          ),
      ];
      final events = <MusicPlayback>[];
      final clock = Stopwatch()..start();
      final timestamps = <Duration>[];
      final subscription = provider.playback.listen((event) {
        timestamps.add(clock.elapsed);
        events.add(event);
      });
      addTearDown(subscription.cancel);

      Future<MusicPlayback> playing(int index, Duration after) => provider
          .playback
          .firstWhere(
            (event) =>
                event.currentItem == items[index] &&
                event.status == MusicPlaybackStatus.playing &&
                event.duration != null &&
                event.position >= after,
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              final last = events.lastOrNull;
              throw StateError(
                'Audius track ${items[index].id} did not reach $after '
                '(status ${last?.status}, position ${last?.position}, duration ${last?.duration})',
              );
            },
          );

      await provider.play(items);
      final first = await playing(0, const Duration(milliseconds: 500));
      final nearEnd = first.duration! - const Duration(seconds: 8);
      expect(nearEnd, greaterThan(Duration.zero));
      await provider.seek(nearEnd);
      await playing(0, nearEnd + const Duration(seconds: 1));
      final transitionStart = events.length;
      final second = await playing(1, Duration.zero);
      expect(second.position, lessThan(const Duration(seconds: 1)));
      final transition = events.sublist(transitionStart);
      expect(transition, isNotEmpty);
      await playing(1, const Duration(milliseconds: 500));
      // Use observations on both sides of the boundary to subtract the music
      // still playing between callbacks. This measures the app timeline.
      final entered = events.indexWhere(
        (e) =>
            e.currentItem == items[1] &&
            e.status == MusicPlaybackStatus.playing,
        transitionStart,
      );
      final left = events.lastIndexWhere(
        (e) =>
            e.currentItem == items[0] &&
            e.position < first.duration! &&
            e.status == MusicPlaybackStatus.playing,
        entered - 1,
      );
      expect(left, greaterThanOrEqualTo(transitionStart));
      final boundary =
          (timestamps[entered] - events[entered].position) -
          (timestamps[left] + first.duration! - events[left].position);
      final interruptions = transition
          .where((event) => event.status != MusicPlaybackStatus.playing)
          .map((event) => (event.currentItem?.id, event.status, event.position))
          .toList();
      debugPrint(
        'Audius ${items[0].id} -> ${items[1].id}: '
        'timeline delta ${boundary.inMicroseconds / 1000} ms, '
        'first reported next position ${second.position.inMilliseconds} ms, '
        'non-playing events $interruptions.',
      );
      expect(interruptions, isEmpty);
      expect(
        boundary.abs(),
        lessThan(const Duration(milliseconds: 100)),
        reason: 'The app playback clock jumped at the Audius track boundary',
      );
      final previousStart = events.length;
      final elapsed = Stopwatch()..start();
      await provider.previous();
      await playing(0, const Duration(milliseconds: 100));
      final previous = events.skip(previousStart);
      expect(
        previous.any((event) => event.status == MusicPlaybackStatus.loading),
        isFalse,
      );
      expect(elapsed.elapsed, lessThan(const Duration(seconds: 1)));
    });
  }, skip: !const bool.fromEnvironment('MUSAIC_TEST_AUDIUS_LIVE'));
}
