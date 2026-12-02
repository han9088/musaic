import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/artwork/presentation/artwork_renderer.dart';
import 'package:musaic/features/coverflow/album_coverflow.dart';
import 'package:musaic/features/coverflow/coverflow_flip_card.dart';
import 'package:musaic/features/music/catalog/album_track_list.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/services/music/music_models.dart';

import '../artwork_fixtures.dart';
import '../frame_sample.dart';
import '../interaction.dart';

Future<void> runCoverFlow(
  WidgetTester tester,
  Map<String, Object> output,
) async {
  final fixtures = await ArtworkFixtures.start();
  addTearDown(fixtures.close);
  final catalog = fixtures.catalog;
  final tracks = catalog
      .expand((a) => a['tracks'] as List<ProviderSong>)
      .take(80)
      .toList();
  final flow = find.byType(AlbumCoverFlow);
  for (final sample in ['original', 'missing', 'mixed', 'xerox', 'trackList']) {
    final playback = AlbumPlayback();
    if (sample == 'mixed') fixtures.active = ArtworkSample.mixed;
    final albums = switch (sample) {
      'mixed' => fixtures.albums(ArtworkSample.mixed),
      'missing' => [
        for (final a in catalog) {...a, 'asset': 'local:${a['id']}'},
      ],
      'trackList' => [
        {...catalog.first, 'tracks': tracks},
      ],
      _ => catalog,
    };
    var position = 0.0;
    FrameSample? recording;
    try {
      await tester.pumpWidget(
        benchmarkApp(
          AlbumCoverFlow(
            albums: albums,
            playback: playback,
            xerox: sample == 'xerox',
            onMotionChanged: (p, _) => position = p,
          ),
        ),
      );
      if (sample == 'xerox') {
        await waitForState(
          'decoded Xerox covers',
          () => tester
              .widgetList<ArtworkRenderer>(find.byType(ArtworkRenderer))
              .any((w) => w.processedImage != null),
        );
      }
      final viewport = tester.getRect(flow);
      final center = viewport.center;
      final side = Offset(viewport.width * .36, 0);
      final frames = recording = FrameSample(
        View.of(tester.element(flow)).display.refreshRate,
      );
      if (sample == 'trackList') {
        final flip = find.byType(CoverFlowFlipCard);
        expect(flip, findsOneWidget, reason: 'Run the flip sample in portrait');
        final list = find.byType(AlbumTrackList);
        final flipCard = tester.widget<CoverFlowFlipCard>(flip);
        final source = flipCard.source;
        final card =
            tester.getTopLeft(find.byKey(const ValueKey('cover-0'))) +
            Offset(source.width / 2, source.height / 2);
        await frames.measure('flipOpen', () async {
          final finger = await touch(tester, card);
          await moveFinger(finger, card, card - const Offset(0, 150), 26);
          await finger.up(timeStamp: pointerTime);
          await waitForState(
            'opened track list',
            () => flipCard.progress.isCompleted,
          );
          expect(list, findsOneWidget);
        });
        final scroll = find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        );
        final scrollPosition = tester.state<ScrollableState>(scroll).position;
        await frames.measure('scrollTracks', () async {
          final middle = tester.getCenter(scroll);
          final delta = Offset(0, tester.getSize(scroll).height * .38);
          final finger = await touch(tester, middle + delta);
          await moveFinger(finger, middle + delta, middle - delta, 40);
          await finger.up(timeStamp: pointerTime);
          expect(scrollPosition.pixels, greaterThan(0));
        });
        await frames.measure('flipClosed', () async {
          final finger = await touch(tester, card);
          await moveFinger(finger, card, card + const Offset(0, 92), 22);
          await finger.up(timeStamp: pointerTime);
          await waitForState(
            'dismissed card',
            () => flipCard.progress.isDismissed,
          );
          expect(list, findsNothing);
        });
      } else {
        await frames.measure('reverseDrag', () async {
          final finger = await touch(tester, center);
          final start = position;
          await moveFinger(finger, center, center - side, 32);
          final turn = position;
          expect(turn, greaterThan(start));
          await moveFinger(finger, center - side, center + side, 48);
          expect(position, lessThan(turn));
          await finger.up(timeStamp: pointerTime);
        });
        await frames.measure('shortSwipes', () async {
          final start = position;
          for (var i = 0; i < 3; i++) {
            final finger = await touch(tester, center);
            await moveFinger(finger, center, center - side * .55, 10);
            await finger.up(timeStamp: pointerTime);
          }
          expect(position, greaterThan(start));
        });
        final finger = await touch(tester, center + side);
        await frames.measure('flingDrag', () async {
          await moveFinger(finger, center + side, center - side * .6, 20);
          await flingTail(finger, center - side * .6, center - side);
        });
        final release = position;
        await frames.measure('coast', () async {
          await finger.up(timeStamp: pointerTime);
          await Future<void>.delayed(const Duration(milliseconds: 500));
          expect(
            position,
            greaterThan(release + .05),
            reason: 'The strip must keep travelling in the release direction',
          );
        });
      }
      final result = await frames.results();
      if (sample == 'mixed') {
        final reads = fixtures.attemptsFor(ArtworkSample.mixed);
        expect(
          reads,
          greaterThan(0),
          reason: 'Scroll through pending HTTP covers',
        );
        result['httpAttempts'] = reads;
      }
      output[sample] = result;
    } finally {
      fixtures.finishSample();
      recording?.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
    }
  }
}
