import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/bottom_sheet_host.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/coverflow/album_coverflow.dart';
import 'package:musaic/features/coverflow/coverflow_flip_card.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/pages/home/home_page.dart';
import 'package:musaic/pages/home/home_sheet.dart';
import 'package:musaic/services/mock_album_cache.dart';
import 'package:musaic/services/music/audius_music_provider.dart';
import 'package:musaic/services/music/music_source_controller.dart';

import '../frame_sample.dart';
import '../home/home_benchmark.dart';
import '../interaction.dart';
import 'audius_fixture.dart';

Future<void> runAudius(
  WidgetTester tester,
  Map<String, Object> output,
  AudiusFixtureClient client,
) async {
  for (final allFailed in [false, true]) {
    final fixture = await AudiusArtworkFixture.load(allFailed: allFailed);
    client.active = fixture;
    try {
      output[allFailed ? 'failedCovers' : 'coldMixed'] = await _measureAudius(
        tester,
        MusicSourceController(createAudius: () => fixture.provider(client)),
        fixture,
      );
    } finally {
      client.active = null;
      fixture.releaseCovers();
    }
  }
}

Future<void> runLiveAudius(
  WidgetTester tester,
  Map<String, Object> output,
) async {
  output['trending'] = await _measureAudius(
    tester,
    MusicSourceController(),
    null,
  );
}

Future<Map<String, Object>> _measureAudius(
  WidgetTester tester,
  MusicSourceController sources,
  AudiusArtworkFixture? fixture,
) async {
  FrameSample? recording;
  try {
    await tester.pumpWidget(
      benchmarkApp(
        AppBottomSheetHost(
          child: HomePage(albumCache: MockAlbumCache(), sources: sources),
        ),
      ),
    );
    final canvas = find.byType(AlbumCanvasViewport);
    final capsule = find.byType(NowPlayingCapsule).hitTestable();
    await waitForState(
      'home canvas and playback capsule',
      () => canvas.evaluate().isNotEmpty && capsule.evaluate().isNotEmpty,
    );
    final hz = View.of(tester.element(canvas)).display.refreshRate;
    final frames = recording = FrameSample(hz);
    final switching = tester
        .widget<HomeSheet>(find.byType(HomeSheet))
        .sourceSwitching!;
    final l10n = AppLocalizations.of(tester.element(capsule));
    final picker = find
        .widgetWithText(ListTile, l10n.musicSource)
        .hitTestable();
    await tester.drag(capsule, const Offset(0, -140));
    await waitForState(
      'source picker entry',
      () => picker.evaluate().isNotEmpty,
    );
    await tester.tap(picker);
    final audius = find
        .byKey(const ValueKey('music-source-audius'))
        .hitTestable();
    await waitForState(
      'Audius in source picker',
      () => audius.evaluate().isNotEmpty,
    );
    final wallTime = Stopwatch()..start();
    await tester.tap(audius);
    await waitForState('Audius source transition start', () {
      if (sources.problem.value != null) {
        fail('Audius catalog: ${sources.problem.value}');
      }
      return switching.value;
    }, timeout: const Duration(seconds: 50));
    await frames.measure('sourceTransition', () async {
      await waitForState(
        'Audius source handoff',
        () => !switching.value && sources.audiusSelected,
      );
    });
    wallTime.stop();
    expect(sources.provider, isA<AudiusMusicProvider>());
    final viewport = tester.widget<AlbumCanvasViewport>(canvas);
    final albums = viewport.albums;
    expect(albums, isNotEmpty);
    expect(
      albums.map((a) => a['id']),
      everyElement(startsWith('audius:catalog:')),
    );
    final noCover = albums
        .where((a) => (a['asset'] as String).startsWith('local:'))
        .length;
    if (fixture != null) {
      expect(fixture.catalogs, 1);
      expect(fixture.failures, greaterThan(0));
      if (!fixture.allFailed) {
        expect(noCover, greaterThan(0));
        expect(fixture.pending, greaterThan(0));
      }
    }
    await frames.measure('pinchToMinimum', () async {
      final bounds = tester.getRect(canvas);
      final center = bounds.center;
      final side = Offset(bounds.width * .36, 0);
      final left = await touch(tester, center - side);
      final right = await touch(tester, center + side);
      for (var i = 1; i <= 40; i++) {
        final span = side * (1 - .87 * i / 40);
        await left.moveTo(center - span, timeStamp: pointerTime);
        await right.moveTo(center + span, timeStamp: pointerTime);
        await SchedulerBinding.instance.endOfFrame;
      }
      await left.up(timeStamp: pointerTime);
      await right.up(timeStamp: pointerTime);
      expect(
        viewport.transform.value.getColumn(0).length,
        closeTo(AlbumCanvasViewport.minScale, .005),
      );
    });
    await measureMinimumZoomPan(tester, frames);
    final pendingDuringPan = fixture?.pending ?? 0;
    if (fixture != null && !fixture.allFailed) {
      expect(
        pendingDuringPan,
        greaterThan(0),
        reason: 'Drag and coast must overlap pending covers.',
      );
      fixture.releaseCovers();
    }
    await measureLayoutSwitch(tester, frames, toCoverFlow: true);
    final flow = find.byType(AlbumCoverFlow);
    expect(
      tester.widget<AlbumCoverFlow>(flow).albums.map((a) => a['id']),
      everyElement(startsWith('audius:catalog:')),
    );
    final bounds = tester.getRect(flow);
    final centeredCover = find.ancestor(
      of: find.byType(CoverFlowFlipCard),
      matching: find.byWidgetPredicate(
        (w) =>
            w is Positioned &&
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('cover-'),
      ),
    );
    await frames.measure('coverFlowSwipe', () async {
      final before = tester.widget(centeredCover).key;
      final finger = await touch(tester, bounds.center);
      await moveFinger(
        finger,
        bounds.center,
        bounds.center - Offset(bounds.width * .38, 0),
        42,
      );
      await finger.up(timeStamp: pointerTime);
      expect(tester.widget(centeredCover).key, isNot(before));
    });
    if (fixture != null) {
      await waitForState(
        'retry of Audius covers',
        () => fixture.allFailed
            ? fixture.attempts.values.any((n) => n > 1)
            : fixture.recovered > 0,
      );
    }
    return {
      ...await frames.results(),
      'albumCount': albums.length,
      'withoutCoverUrl': noCover,
      'sourceSwitchMs': wallTime.elapsedMilliseconds,
      if (fixture != null) ...{
        'pendingDuringPan': pendingDuringPan,
        'http503s': fixture.failures,
        'retriedCovers': fixture.attempts.values.where((n) => n > 1).length,
        'recoveredResponses': fixture.recovered,
      },
    };
  } finally {
    fixture?.releaseCovers();
    recording?.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await sources.dispose();
  }
}
