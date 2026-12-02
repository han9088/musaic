// Device scenarios registered by the shared performance entry point.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/canvas/canvas_drift.dart';
import 'package:musaic/features/canvas/canvas_interaction_state.dart';
import 'package:musaic/features/canvas/home_album_layout_state.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/ui/transitions/source_tile_motion.dart';

import '../artwork_fixtures.dart';
import '../frame_sample.dart';

const _channel = MethodChannel('com.deskbtm.muasic.query');

Future<void> _frames(int count, void Function(int) update) {
  final done = Completer<void>();
  var index = 0;
  late final Ticker ticker;
  ticker = Ticker((_) {
    update(index++);
    if (index == count) {
      ticker.dispose();
      done.complete();
    }
  })..start();
  return done.future;
}

Future<void> runCanvas(WidgetTester tester, Map<String, Object> output) async {
  final fixtures = await ArtworkFixtures.start();
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, fixtures.readLocal);
  addTearDown(() async {
    messenger.setMockMethodCallHandler(_channel, null);
    await fixtures.close();
  });
  for (final sample in ArtworkSample.values) {
    fixtures.active = sample;
    final albums = fixtures.albums(sample);
    final transform = TransformationController();
    final interaction = CanvasInteractionState(CanvasDrift());
    final playback = AlbumPlayback();
    final layout = HomeAlbumLayoutState();
    final seen = <String>{};
    FrameSample? recording;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumCanvasViewport(
            key: ValueKey(sample),
            albums: albums,
            layout: layout,
            transform: transform,
            interaction: interaction,
            playback: playback,
            xerox: sample == ArtworkSample.xerox,
            interactionBlocked: false,
            onViewportSizeChanged: (_) {},
            onTileSelected: (_, _) {},
            animateSourceTile: (_, _, child) => SourceTileMotion.wrap(
              timeline: const AlwaysStoppedAnimation(0),
              frame: null,
              child: child,
            ),
            onArtworkAccent: (album, _) => seen.add(album['id'] as String),
          ),
        ),
      );
      final canvas = find.byType(AlbumCanvasViewport);
      final hz = View.of(tester.element(canvas)).display.refreshRate;
      if (sample == ArtworkSample.cached) {
        await precacheImage(
          const AssetImage(benchmarkCoverAsset),
          tester.element(canvas),
        );
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      final frames = recording = FrameSample(hz);
      await frames.measure(
        'zoomOut',
        () => _frames(30, (i) {
          final scale = 1 - .6 * i / 29;
          transform.value = Matrix4.diagonal3Values(scale, scale, scale);
        }),
      );
      await frames.measure(
        'panAtMinimum',
        () => _frames(300, (i) {
          final f = i + 30;
          transform.value = Matrix4.diagonal3Values(.4, .4, .4)
            ..setEntry(0, 3, -f * 8.2)
            ..setEntry(1, 3, -f * 4.1 + math.sin(f * .018) * 140);
        }),
      );
      // Exercise the same recognizers as touch input, in addition to the
      // deterministic camera trace used for frame-to-frame comparisons.
      final center = tester.getCenter(canvas);
      await frames.measure('pinchAndDrag', () async {
        final first = await tester.startGesture(center - const Offset(38, 0));
        final second = await tester.startGesture(center + const Offset(38, 0));
        for (var i = 1; i <= 32; i++) {
          final spread = 38.0 + i * 1.5;
          await first.moveTo(center - Offset(spread, 0));
          await second.moveTo(center + Offset(spread, 0));
          await SchedulerBinding.instance.endOfFrame;
        }
        expect(transform.value.getMaxScaleOnAxis(), greaterThan(.4));
        await first.up();
        await second.up();
        final drag = await tester.startGesture(center);
        final startX = transform.value.entry(0, 3);
        for (var i = 1; i <= 32; i++) {
          await drag.moveTo(center + Offset(-i * 2.5, i * 1.2));
          await SchedulerBinding.instance.endOfFrame;
        }
        await drag.up();
        expect(transform.value.entry(0, 3), isNot(startX));
      });
      if (sample == ArtworkSample.onlineRetry ||
          sample == ArtworkSample.corruptFile) {
        final deadline = Stopwatch()..start();
        while (seen.isEmpty && deadline.elapsed < const Duration(seconds: 20)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          seen,
          isNotEmpty,
          reason: 'The mounted cover must recover without switching sources',
        );
        expect(fixtures.requests['/${sample.name}/0'], greaterThanOrEqualTo(2));
      }
      final result = <String, Object>{
        ...await frames.results(),
        'decodedAlbumAccents': seen.length,
        'httpAttempts': fixtures.attemptsFor(sample),
        if (sample == ArtworkSample.mediaStore)
          'nativeArtworkReads': fixtures.nativeReads.values.fold<int>(
            0,
            (a, b) => a + b,
          ),
      };
      if (sample == ArtworkSample.mediaStore) {
        expect(fixtures.nativeReads, isNotEmpty);
      }
      if (sample == ArtworkSample.onlineSlow ||
          sample == ArtworkSample.mixed ||
          sample == ArtworkSample.onlineMissing) {
        expect(result['httpAttempts'], greaterThan(0));
      }
      output[sample.name] = result;
      debugPrint('CANVAS_PERF ${sample.name} $result', wrapWidth: 1600);
    } finally {
      fixtures.finishSample();
      recording?.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      transform.dispose();
      interaction.dispose();
      playback.dispose();
    }
  }
}
