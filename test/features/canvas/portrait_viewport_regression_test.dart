import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/bottom_sheet_host.dart';
import 'package:musaic/features/artwork/presentation/artwork_source_view.dart';
import 'package:musaic/features/artwork/presentation/custom_artwork_scope.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/canvas/album_grid_snapshot.dart';
import 'package:musaic/features/canvas/canvas_drift.dart';
import 'package:musaic/features/canvas/canvas_interaction_state.dart';
import 'package:musaic/features/canvas/curved_wall/curved_wall_controller.dart';
import 'package:musaic/features/canvas/curved_wall/curved_wall_projection.dart';
import 'package:musaic/features/canvas/empty_album_background.dart';
import 'package:musaic/features/canvas/home_album_layout_state.dart';
import 'package:musaic/features/canvas/portrait_tilt.dart';
import 'package:musaic/features/cover_floor_lyrics/cover_floor_lyrics_view.dart';
import 'package:musaic/features/coverflow/album_coverflow.dart';
import 'package:musaic/features/music/catalog/album_track_list.dart';
import 'package:musaic/features/music/playback/album_play_button.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/features/music/playback/screensaver/now_playing_screensaver.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/pages/home/home_page.dart';
import 'package:musaic/pages/home/home_sheet.dart';
import 'package:musaic/services/diagnostics/diagnostic_log.dart';
import 'package:musaic/services/mock_album_cache.dart';
import 'package:musaic/services/music/music_source_controller.dart';
import 'package:musaic/storage/music/custom_artwork_store.dart';
import 'package:musaic/ui/bottom_sheet/bottom_sheet.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _FixedAlbumCache extends MockAlbumCache {
  _FixedAlbumCache({
    this.trackCount,
    this.asset = 'assets/albums/02_rooms_without_echo.jpg',
    this.otherAlbums = const [],
  });

  final List<Map<String, dynamic>> otherAlbums;
  final int? trackCount;
  final String asset;

  @override
  Future<List<Map<String, dynamic>>> load() async => [
    {
      'asset': asset,
      'title': 'Album',
      'artist': 'Artist',
      if (trackCount != null) 'trackCount': trackCount,
    },
    ...otherAlbums,
  ];

  @override
  Future<void> warmImages(
    Future<void> Function(ImageProvider) precache,
  ) async {}
}

class _ControlledSensors extends SensorsPlatform {
  _ControlledSensors(this.events);

  final Stream<AccelerometerEvent> events;

  @override
  Stream<AccelerometerEvent> accelerometerEventStream({
    Duration samplingPeriod = SensorInterval.normalInterval,
  }) => events;
}

class _CountingAlbumLayout extends HomeAlbumLayoutState {
  int lookups = 0;

  @override
  Map<String, dynamic> albumAt(
    int row,
    int column,
    List<Map<String, dynamic>> albums,
  ) {
    lookups++;
    return super.albumAt(row, column, albums);
  }
}

void main() {
  testWidgets('tapping a paused song centers its cover without changing zoom', (
    tester,
  ) async {
    const size = Size(400, 800);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomePage(albumCache: _FixedAlbumCache()),
      ),
    );
    await tester.pump();

    final viewport = tester.widget<AlbumCanvasViewport>(
      find.byType(AlbumCanvasViewport),
    );
    final album = viewport.albums.single;
    final playback = viewport.playback..bind(null, null);
    for (var press = 0; press < 2; press++) {
      playback.toggle(
        album['asset'] as String,
        album['title'] as String,
        artist: album['artist'] as String,
      );
    }
    final transform = viewport.transform;
    const scale = 1.25;
    final viewportCenter = size.center(Offset.zero);
    const away = Offset(442, 772);
    final shift = viewportCenter - away * scale;
    transform.value = Matrix4.diagonal3Values(scale, scale, 1)
      ..setEntry(0, 3, shift.dx)
      ..setEntry(1, 3, shift.dy);
    await tester.pump();
    await tester.tap(find.text('Artist'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(transform.toScene(viewportCenter), isNot(away));
    await tester.pump(const Duration(milliseconds: 250));

    expect(transform.toScene(viewportCenter), const Offset(450, 750));
    expect(transform.value.getColumn(0).length, scale);
    expect(playback.playing, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final playing in [true, false]) {
    testWidgets(
      'locating a ${playing ? 'playing' : 'paused'} track stays on the rolling floor',
      (tester) async {
        const size = Size(400, 800);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: HomePage(
              albumCache: _FixedAlbumCache(
                otherAlbums: const [
                  {
                    'asset': 'assets/albums/03_ink_beneath_water.jpg',
                    'title': 'Second album',
                    'artist': 'Second artist',
                  },
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        final canvas = tester.widget<AlbumCanvasViewport>(
          find.byType(AlbumCanvasViewport),
        );
        final album = canvas.albums.last;
        final playback = canvas.playback..bind(null, null);
        playback.toggle(
          album['asset'] as String,
          album['title'] as String,
          artist: album['artist'] as String,
        );
        if (!playing) playback.toggleCurrent();
        await tester.pump();
        final wall = canvas.curvedWall!;
        expect(wall.beginPull(), isTrue);
        wall.updatePull(size.height);
        wall.endPull(0);
        for (var i = 0; i < 65; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(wall.scrollRows, greaterThan(0));
        final start = wall.anchor - Offset(0, wall.scrollScene);
        final cell = canvas.layout.locateAlbum(album, canvas.albums, start);
        final target = albumGridRect(cell).center;
        final flat = canvas.transform.value.clone();

        await tester.tap(find.text('Second artist'));
        await tester.pump(const Duration(milliseconds: 110));
        expect(wall.isExpanded, isTrue);
        final halfway = wall.anchor - Offset(0, wall.scrollScene);
        expect(
          (halfway - target).distance,
          lessThan((start - target).distance),
        );
        expect((halfway - target).distance, greaterThan(.1));
        await tester.pump(const Duration(milliseconds: 250));
        expect(wall.isExpanded, isTrue);
        expect(
          CurvedWallProjection(wall, size).hit(const Offset(200, 600)),
          cell,
        );
        expect(canvas.layout.selectedAlbum, cell);
        expect(
          canvas.layout.albumAt(cell.$1, cell.$2, canvas.albums),
          same(album),
        );
        expect(canvas.transform.value, flat);
        expect(playback.playing, playing);

        wall.returnToFlat();
        expect(
          (canvas.transform.toScene(size.center(Offset.zero)) - target)
              .distance,
          lessThan(.001),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('color organization keeps covers while no colors are indexed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomePage(
            albumCache: _FixedAlbumCache(asset: 'local:placeholder'),
          ),
        ),
      ),
    );
    await tester.pump();
    final settings = tester.widget<HomeSheet>(find.byType(HomeSheet));
    expect(find.byType(AlbumCanvasViewport), findsOneWidget);
    expect(settings.colorIndex!.availableFamilies, isEmpty);

    settings.onColorOrganizeChanged!(true);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
    final viewport = tester.widget<AlbumCanvasViewport>(
      find.byType(AlbumCanvasViewport),
    );
    expect(viewport.albums.single['title'], 'Album');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('color-organized canvas can switch to an empty local library', (
    tester,
  ) async {
    addTearDown(tester.pump);
    final preferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
    final sources = MusicSourceController();
    addTearDown(sources.dispose);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomePage(albumCache: _FixedAlbumCache(), sources: sources),
        ),
      ),
    );
    await tester.pump();
    final viewport = find.byType(AlbumCanvasViewport);
    final background = find.byType(EmptyAlbumBackground);
    expect(background, findsNothing);
    final sheet = tester.widget<HomeSheet>(find.byType(HomeSheet));
    final canvas = tester.widget<AlbumCanvasViewport>(viewport);
    final album = canvas.albums.single;
    canvas.transform.value = Matrix4.diagonal3Values(1.35, 1.35, 1);
    sheet.onColorOrganizeChanged!(true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(tester.widget<AlbumCanvasViewport>(viewport).albums, [album]);

    sheet.colorIndex!.register(album, Colors.red);
    await tester.pump();
    sheet.onColorFamilySelected!(sheet.colorIndex!.availableFamilies.single);
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester.widget<AlbumCanvasViewport>(viewport).layout.colorOrganized,
      isTrue,
    );

    final selection = sheet.onSourceSelection!(() async {
      sources.catalog.value = const [];
    });
    await tester.pump();
    expect(tester.takeException(), isNull);
    final outgoing = tester.widget<AlbumCanvasViewport>(viewport);
    expect(outgoing.albums, [album]);
    expect(outgoing.layout.colorOrganized, isTrue);
    for (var frame = 0; frame < 150 && sheet.sourceSwitching!.value; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(sheet.sourceSwitching!.value, isFalse);
    await selection;
    final localizations = AppLocalizations.of(
      tester.element(find.byType(HomePage)),
    );
    expect(find.text(localizations.musicSourceEmpty), findsOneWidget);
    expect(tester.getSize(background), const Size(400, 800));
    expect(tester.widget<EmptyAlbumBackground>(background).cellSize, 135);
    expect(viewport, findsNothing);
    expect(sheet.colorIndex!.availableFamilies, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    // Let artwork reads from the outgoing Android canvas reach their timeout.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('empty grid pauses and exits before the new albums enter', (
    tester,
  ) async {
    final preferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
    final sources = MusicSourceController()..catalog.value = const [];
    addTearDown(sources.dispose);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomePage(
            albumCache: _FixedAlbumCache(asset: 'local:placeholder'),
            sources: sources,
          ),
        ),
      ),
    );
    final background = find.byType(EmptyAlbumBackground);
    final viewport = find.byType(AlbumCanvasViewport);
    EmptyAlbumBackground grid() => tester.widget(background);
    final sheet = tester.widget<HomeSheet>(find.byType(HomeSheet));
    expect(grid().paused, isFalse);

    final ready = Completer<void>();
    final selection = sheet.onSourceSelection!(() async {
      await ready.future;
      sources.catalog.value = null;
    });
    await tester.pump();
    expect(grid().paused, isTrue);
    expect(grid().exitTimeline, isNull);
    final frozenGrid = tester.state<EmptyAlbumBackgroundState>(background);
    final frozenRects = frozenGrid
        .planExit()
        .tiles
        .values
        .map((tile) => tile.rect)
        .toList();
    expect(frozenRects, isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      frozenGrid.planExit().tiles.values.map((tile) => tile.rect),
      orderedEquals(frozenRects),
    );
    expect(viewport, findsNothing);

    ready.complete();
    for (var i = 0; i < 400 && grid().exitTimeline == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(grid().paused, isTrue);
    expect(grid().exitMotions, isNotEmpty);
    expect(grid().exitTimeline!.isAnimating, isTrue);
    expect(viewport, findsNothing);

    for (var i = 0; i < 150 && background.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(background, findsNothing);
    expect(viewport, findsNothing);

    for (var i = 0; i < 150 && viewport.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      tester.widget<AlbumCanvasViewport>(viewport).interactionBlocked,
      isTrue,
    );
    expect(background, findsNothing);
    for (var i = 0; i < 150 && sheet.sourceSwitching!.value; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(sheet.sourceSwitching!.value, isFalse);
    await selection;
    expect(
      tester.widget<AlbumCanvasViewport>(viewport).interactionBlocked,
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('artwork mode transition updates the Cover Floor lyrics safely', (
    tester,
  ) async {
    final transform = TransformationController();
    final interaction = CanvasInteractionState(CanvasDrift());
    final playback = AlbumPlayback();
    final wall = CurvedWallController(transform);
    final layout = HomeAlbumLayoutState();
    final interactionBlocked = ValueNotifier(false);
    addTearDown(transform.dispose);
    addTearDown(playback.dispose);
    addTearDown(wall.dispose);
    addTearDown(interactionBlocked.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          fit: StackFit.expand,
          children: [
            ValueListenableBuilder<bool>(
              valueListenable: interactionBlocked,
              builder: (_, blocked, _) => AlbumCanvasViewport(
                albums: const [
                  {'asset': 'local:placeholder', 'title': 'Album'},
                ],
                layout: layout,
                transform: transform,
                interaction: interaction,
                playback: playback,
                curvedWall: wall,
                xerox: true,
                interactionBlocked: blocked,
                perspectiveEnabled: false,
                sensorEnabled: false,
                onViewportSizeChanged: (_) {},
                onTileSelected: (_, _) {},
                animateSourceTile: (_, _, child) => child,
              ),
            ),
            CoverFloorLyricsView(wall: wall, playback: playback),
          ],
        ),
      ),
    );
    expect(wall.visible.value, isTrue);

    interactionBlocked.value = true;
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(wall.visible.value, isFalse);
    expect(wall.canPull, isFalse);

    interactionBlocked.value = false;
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(wall.visible.value, isTrue);
    expect(wall.canPull, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('two fingers scrub the Cover Floor exit before release', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final transform = TransformationController();
    final interaction = CanvasInteractionState(CanvasDrift());
    final playback = AlbumPlayback();
    final wall = CurvedWallController(transform);
    addTearDown(transform.dispose);
    addTearDown(interaction.dispose);
    addTearDown(playback.dispose);
    addTearDown(wall.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AlbumCanvasViewport(
          albums: const [
            {'asset': 'local:placeholder', 'title': 'Album'},
          ],
          layout: HomeAlbumLayoutState(),
          transform: transform,
          interaction: interaction,
          playback: playback,
          curvedWall: wall,
          xerox: false,
          interactionBlocked: false,
          perspectiveEnabled: false,
          sensorEnabled: false,
          onViewportSizeChanged: (_) {},
          onTileSelected: (_, _) {},
          animateSourceTile: (_, _, child) => child,
        ),
      ),
    );
    expect(wall.beginPull(), isTrue);
    wall.updatePull(400);
    wall.endPull(0);
    wall.advance(Duration.zero);
    wall.advance(const Duration(milliseconds: 50));
    await tester.pump();
    final floorScroll = wall.scrollScene;
    expect(floorScroll, greaterThan(0));

    const left = Offset(100, 650);
    const right = Offset(300, 650);
    await tester.dragFrom(left, const Offset(0, -120));
    expect(wall.isExpanded, isTrue);

    var first = await tester.startGesture(left);
    var second = await tester.startGesture(right);
    await first.moveBy(const Offset(0, -40));
    await second.moveBy(const Offset(0, 40));
    expect(wall.isExpanded, isTrue);
    await first.up();
    await second.up();

    first = await tester.startGesture(left);
    second = await tester.startGesture(right);
    await first.moveBy(const Offset(0, -80));
    expect(wall.progress, 1);
    await second.moveBy(const Offset(0, -80));
    expect(wall.progress, closeTo(.8, 1e-9));
    await first.moveBy(const Offset(0, 40));
    await second.moveBy(const Offset(0, 40));
    expect(wall.progress, closeTo(.9, 1e-9));
    expect(wall.active.value, isTrue);
    await first.up();
    await second.up();
    wall.advance(const Duration(milliseconds: 450));
    await tester.pump();
    expect(wall.isExpanded, isTrue);
    expect(transform.value, Matrix4.identity());

    first = await tester.startGesture(left);
    second = await tester.startGesture(right);
    await first.moveBy(const Offset(0, -410));
    await second.moveBy(const Offset(0, -410));
    await tester.pump();
    expect(wall.progress, 0);
    expect(wall.active.value, isTrue);
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(transform.value, Matrix4.identity());

    await first.up();
    await second.up();
    await tester.pump();
    expect(wall.active.value, isFalse);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(transform.value.entry(1, 3), closeTo(floorScroll, 1e-9));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the entire visible tilted canvas accepts pans at minimum zoom', (
    tester,
  ) async {
    final events = StreamController<AccelerometerEvent>.broadcast();
    final oldSensors = SensorsPlatform.instance;
    SensorsPlatform.instance = _ControlledSensors(events.stream);
    final transform = TransformationController();
    final interaction = CanvasInteractionState(CanvasDrift());
    final playback = AlbumPlayback();
    final selected = <(int, int)>[];
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      SensorsPlatform.instance = oldSensors;
      await events.close();
      transform.dispose();
      playback.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: AlbumCanvasViewport(
          albums: const [
            {'asset': 'local:placeholder', 'title': 'Album'},
          ],
          layout: HomeAlbumLayoutState(),
          transform: transform,
          interaction: interaction,
          playback: playback,
          xerox: false,
          interactionBlocked: false,
          onViewportSizeChanged: (_) {},
          onTileSelected: (row, column) => selected.add((row, column)),
          animateSourceTile: (_, _, child) => child,
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      events.add(AccelerometerEvent(0, 0, 9.81, DateTime(2026)));
      await tester.pump(const Duration(milliseconds: 32));
    }
    for (var i = 0; i < 20; i++) {
      events.add(AccelerometerEvent(6.4, 2.5, 7, DateTime(2026)));
      await tester.pump(const Duration(milliseconds: 32));
    }
    await tester.pump(const Duration(milliseconds: 180));

    final missed = <String>[];
    for (final x in [5.0, 18.0, 200.0, 382.0, 395.0]) {
      for (final y in [11.0, 400.0, 722.0]) {
        events.add(AccelerometerEvent(6.4, 2.5, 7, DateTime(2026)));
        transform.value = Matrix4.diagonal3Values(0.4, 0.4, 0.4);
        await tester.pump(const Duration(milliseconds: 16));
        final touch = await tester.startGesture(Offset(x, y));
        final pointerArrived = interaction.pressedPointers.isNotEmpty;
        final inward = Offset(x > 200 ? -1 : 1, y > 400 ? -1 : 1);
        await touch.moveBy(inward * 24);
        await tester.pump(const Duration(milliseconds: 12));
        await touch.moveBy(inward * 44);
        await tester.pump(const Duration(milliseconds: 12));
        final shift = transform.value.getTranslation().length;
        if (shift < 4) missed.add('$x,$y pointer=$pointerArrived');
        await touch.up();
        await tester.pump();
      }
    }
    expect(missed, isEmpty);

    const edge = Offset(395, 722);
    final projection = tester
        .widget<Transform>(find.byKey(const ValueKey('portrait-sensor-plane')))
        .transform;
    final centered = Matrix4.translationValues(200, 400, 0)
      ..multiply(projection)
      ..translateByDouble(-200, -400, 0, 1);
    final local = MatrixUtils.transformPoint(
      Matrix4.inverted(PointerEvent.removePerspectiveTransform(centered)),
      edge,
    );
    expect(local.dx, greaterThan(400));
    // Put a cell boundary between the nominal viewport and the actual tap.
    final shift = ((local.dx + 400) / 2) % 40;
    transform.value = Matrix4.diagonal3Values(0.4, 0.4, 0.4)
      ..setEntry(0, 3, shift);
    await tester.pump();
    await tester.tapAt(edge);
    expect(selected, [
      ((local.dy / 40).floor(), ((local.dx - shift) / 40).floor()),
    ]);

    final inner = await tester.startGesture(const Offset(205, 722));
    final outer = await tester.startGesture(edge);
    expect(interaction.pressedPointers, hasLength(2));
    await inner.moveBy(const Offset(-35, 0));
    await inner.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(transform.value.getColumn(0).length, greaterThan(0.45));
    await outer.up();
    await inner.up();
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'the canvas retains overlapping covers while panning at minimum zoom',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final transform = TransformationController();
      final playback = AlbumPlayback();
      addTearDown(transform.dispose);
      addTearDown(playback.dispose);
      var coverBuilds = 0;
      void moveTo(double zoom, double x) {
        transform.value = Matrix4.diagonal3Values(zoom, zoom, 1)
          ..setEntry(0, 3, x)
          ..setEntry(1, 3, 17);
      }

      moveTo(0.4, 13);
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumCanvasViewport(
            albums: const [
              {'asset': 'local:placeholder', 'title': 'Album'},
            ],
            layout: HomeAlbumLayoutState(),
            transform: transform,
            interaction: CanvasInteractionState(CanvasDrift()),
            playback: playback,
            xerox: false,
            interactionBlocked: false,
            onViewportSizeChanged: (_) {},
            onTileSelected: (_, _) {},
            animateSourceTile: (_, _, child) {
              coverBuilds++;
              return child;
            },
          ),
        ),
      );
      final initialBuilds = coverBuilds;
      expect(initialBuilds, greaterThan(300));

      coverBuilds = 0;
      moveTo(0.4, 14);
      await tester.pump();
      moveTo(0.4001, 14);
      await tester.pump();
      expect(
        coverBuilds,
        0,
        reason: 'the tile window and decode tiers are stable',
      );

      moveTo(0.4001, -120);
      await tester.pump();
      expect(coverBuilds, inExclusiveRange(0, initialBuilds ~/ 4));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('repeated covers keep one tappable semantic entry per album', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final transform = TransformationController(
      Matrix4.diagonal3Values(0.4, 0.4, 1)
        ..setEntry(0, 3, 13)
        ..setEntry(1, 3, 17),
    );
    final layout = _CountingAlbumLayout();
    final playback = AlbumPlayback();
    final selected = <String>[];
    const albums = [
      {'asset': 'local:one', 'title': 'First album'},
      {'asset': 'local:two', 'title': 'Second album'},
    ];
    addTearDown(transform.dispose);
    addTearDown(playback.dispose);
    Widget app() => MaterialApp(
      home: AlbumCanvasViewport(
        albums: albums,
        layout: layout,
        transform: transform,
        interaction: CanvasInteractionState(CanvasDrift()),
        playback: playback,
        xerox: false,
        interactionBlocked: false,
        onViewportSizeChanged: (_) {},
        onTileSelected: (row, column) => selected.add(
          layout.albumAt(row, column, albums)['title'] as String,
        ),
        animateSourceTile: (_, _, child) => child,
      ),
    );
    await tester.pumpWidget(app());

    final first = find.semantics.byLabel('First album');
    final second = find.semantics.byLabel('Second album');
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);

    final initialNode = first.evaluate().single.id;
    layout.lookups = 0;
    transform.value = transform.value.clone()..setEntry(0, 3, 13.25);
    await tester.pump();
    expect(layout.lookups, isZero);
    expect(first.evaluate().single.id, initialNode);

    transform.value = transform.value.clone()..setEntry(0, 3, -850);
    await tester.pump();
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);
    tester.semantics.tap(first);
    expect(selected, ['First album']);
    layout.selectedAlbum = (0, 22);
    await tester.pumpWidget(app());
    final selectedTitle = layout.albumAt(0, 22, albums)['title'];
    final other = selectedTitle == 'First album' ? second : first;
    expect(other, findsOneWidget);
    tester.semantics.tap(other);
    expect(layout.selectedAlbum, isNull);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    handle.dispose();
  });

  testWidgets('a vertical fling hands motion to canvas drift on release', (
    tester,
  ) async {
    final transform = TransformationController(
      Matrix4.diagonal3Values(0.4, 0.4, 1),
    );
    final drift = CanvasDrift();
    final playback = AlbumPlayback();
    addTearDown(transform.dispose);
    addTearDown(playback.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AlbumCanvasViewport(
          albums: const [
            {'asset': 'local:placeholder', 'title': 'Album'},
          ],
          layout: HomeAlbumLayoutState(),
          transform: transform,
          interaction: CanvasInteractionState(drift),
          playback: playback,
          xerox: false,
          interactionBlocked: false,
          onViewportSizeChanged: (_) {},
          onTileSelected: (_, _) {},
          animateSourceTile: (_, _, child) => child,
        ),
      ),
    );

    final placeholders = tester.widgetList<RawImage>(find.byType(RawImage));
    expect(placeholders.length, greaterThan(1));
    expect(placeholders.map((tile) => tile.image).toSet(), hasLength(1));

    await tester.fling(
      find.byType(AlbumCanvasViewport),
      const Offset(0, -180),
      2400,
    );
    expect(drift.velocity.dy, lessThan(-2000));
    await tester.pump();
    drift.advance(Duration.zero, transform, enabled: true);
    const frame = Duration(milliseconds: 8);
    drift.advance(frame, transform, enabled: true);
    final driftPosition = transform.value.entry(1, 3);
    await tester.pump(frame);

    expect(transform.value.entry(1, 3), driftPosition);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sensor shake does not reverse slow minimum-zoom drift', (
    tester,
  ) async {
    final events = StreamController<AccelerometerEvent>.broadcast();
    final originalSensors = SensorsPlatform.instance;
    SensorsPlatform.instance = _ControlledSensors(events.stream);
    final transform = TransformationController(
      Matrix4.diagonal3Values(0.4, 0.4, 1),
    );
    final drift = CanvasDrift()..velocity = const Offset(0, -12);
    final playback = AlbumPlayback();
    tester.view.physicalSize = const Size(1280, 2772);
    tester.view.devicePixelRatio = 3.25;
    addTearDown(() async {
      SensorsPlatform.instance = originalSensors;
      await events.close();
      transform.dispose();
      playback.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: AlbumCanvasViewport(
          albums: const [
            {'asset': 'local:placeholder', 'title': 'Album'},
          ],
          layout: HomeAlbumLayoutState(),
          transform: transform,
          interaction: CanvasInteractionState(drift),
          playback: playback,
          xerox: false,
          interactionBlocked: false,
          onViewportSizeChanged: (_) {},
          onTileSelected: (_, _) {},
          animateSourceTile: (_, _, child) => child,
        ),
      ),
    );

    void sample(double z) =>
        events.add(AccelerometerEvent(0, 9.81, z, DateTime(2026)));
    for (var i = 0; i < 4; i++) {
      sample(0);
      await tester.pump(const Duration(milliseconds: 32));
    }

    // A cover near the screen edge is most sensitive to perspective changes.
    final tile = find.byWidgetPredicate(
      (widget) =>
          widget is Positioned &&
          widget.left == 4 * albumGridExtent &&
          widget.top == 20 * albumGridExtent,
    );
    var previousY = tester.getCenter(tile).dy;
    var largestReverse = 0.0;
    const frame = Duration(microseconds: 8333);
    drift.advance(Duration.zero, transform, enabled: true);
    for (var i = 1; i <= 120; i++) {
      if (i % 4 == 0) sample(1.2 * math.sin(i * math.pi / 16));
      drift.advance(frame * i, transform, enabled: true);
      await tester.pump(frame);
      final y = tester.getCenter(tile).dy;
      largestReverse = math.max(largestReverse, y - previousY);
      previousY = y;
    }
    expect(largestReverse, lessThan(1e-6));
    expect(transform.value.entry(1, 3), closeTo(-12, 0.001));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  const mobilePlatforms = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });
  for (final transition in ['BottomSheet', 'Cover Flow', 'screen unlock']) {
    testWidgets('tilt responds after returning from $transition', (
      tester,
    ) async {
      var listens = 0;
      final events = StreamController<AccelerometerEvent>.broadcast(
        onListen: () => listens++,
      );
      final originalSensors = SensorsPlatform.instance;
      SensorsPlatform.instance = _ControlledSensors(events.stream);
      addTearDown(() {
        SensorsPlatform.instance = originalSensors;
        unawaited(events.close());
      });
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomePage(albumCache: _FixedAlbumCache()),
          ),
        ),
      );
      await tester.pump();

      Future<void> sample(double degrees) async {
        final radians = degrees * math.pi / 180;
        events.add(
          AccelerometerEvent(
            0,
            9.81 * math.cos(radians),
            9.81 * math.sin(radians),
            DateTime(2026),
          ),
        );
        await tester.pump(const Duration(milliseconds: 32));
      }

      Future<void> holdAt(double degrees) async {
        for (var i = 0; i < 24; i++) {
          await sample(degrees);
        }
        await tester.pump(const Duration(milliseconds: 160));
      }

      double signedPitch() => tester
          .widget<Transform>(
            find.byKey(const ValueKey('portrait-sensor-plane')),
          )
          .transform
          .entry(2, 1);
      double pitch() => signedPitch().abs();

      await holdAt(0);
      if (transition == 'BottomSheet') {
        final sheet = DeskBottomSheet.of(tester.element(find.byType(HomePage)));
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(NowPlayingCapsule)),
        );
        await gesture.moveBy(const Offset(0, -25));
        await gesture.moveBy(const Offset(0, -125));
        await gesture.up();
        await tester.pump();
        expect(sheet.isPresented, isTrue);
        await holdAt(60);
        final listensUnderSheet = listens;
        final coveredPitch = pitch();
        expect(coveredPitch, greaterThan(.1));
        var previousPitch = coveredPitch;
        var largestStep = 0.0;
        void recordPitch() {
          final current = pitch();
          largestStep = math.max(largestStep, (current - previousPitch).abs());
          previousPitch = current;
        }

        final canvas = find.byKey(const ValueKey('portrait-sensor-plane'));
        final centerBeforeDismiss = tester.getCenter(canvas);
        sheet.dismiss();
        await tester.pump();
        expect(
          tester.getCenter(canvas).dy,
          closeTo(centerBeforeDismiss.dy, .1),
          reason: 'the canvas must stay in place until the sheet moves',
        );
        for (var i = 0; i < 60 && sheet.isPresented; i++) {
          await sample(60);
          recordPitch();
        }
        expect(
          pitch(),
          lessThan(.001),
          reason: 'a steady hand must not start another tilt animation at fullscreen',
        );
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          recordPitch();
        }
        expect(
          largestStep / coveredPitch,
          lessThan(.5),
          reason: 'the canvas must not snap level as the Sheet closes',
        );
        expect(pitch(), closeTo(0, .001));
        expect(sheet.isPresented, isFalse);
        expect(listens, listensUnderSheet);
      } else if (transition == 'Cover Flow') {
        tester
            .widget<HomeSheet>(find.byType(HomeSheet))
            .manualRotation!
            .setEnabled(true);
        await tester.pump(const Duration(milliseconds: 200));
        final switchButton = find.byKey(const ValueKey('layout-switch'));
        bool screensaverEnabled() => tester
            .widget<NowPlayingScreensaver>(find.byType(NowPlayingScreensaver))
            .enabled;
        expect(screensaverEnabled(), isTrue);
        await tester.tap(switchButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        expect(find.byType(AlbumCoverFlow), findsOneWidget);
        expect(screensaverEnabled(), isFalse);
        expect(events.hasListener, isFalse);
        // Let the new scene apply its restored first-use guide state.
        await tester.pump();
        await tester.tap(switchButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        expect(screensaverEnabled(), isTrue);
      } else {
        await holdAt(60);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(events.hasListener, isFalse);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      }

      expect(events.hasListener, isTrue);
      await sample(0);
      await sample(15);
      await holdAt(30);
      expect(
        pitch(),
        lessThan(0.001),
        reason: 'canvas level at the returned pose',
      );
      await holdAt(90);
      final outward = signedPitch();
      final steep = pitch();
      expect(steep, greaterThan(0.1));
      await holdAt(75);
      expect(pitch(), lessThan(steep - 0.005), reason: '90° → 75°');
      await holdAt(30);
      expect(pitch(), lessThan(0.001));

      await holdAt(0);
      expect(pitch(), greaterThan(0.1));
      expect(signedPitch() * outward, lessThan(0));
      final listensBeforeStall = listens;
      if (transition == 'BottomSheet') {
        for (var i = 0; i < 40; i++) {
          events.add(AccelerometerEvent(0, 0, 0, DateTime(2026)));
          await tester.pump(const Duration(milliseconds: 32));
        }
      } else {
        await tester.pump(const Duration(seconds: 2));
      }
      await tester.pump(const Duration(milliseconds: 200));
      expect(pitch(), 0, reason: 'stale tilt must return to neutral');
      expect(listens - listensBeforeStall, transition == 'BottomSheet' ? 0 : 1);
      await holdAt(45);
      expect(pitch(), 0, reason: 'the first fresh pose becomes neutral');
      await holdAt(0);
      expect(pitch(), greaterThan(0.1));
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: mobilePlatforms);
  }

  for (final (showSheet, interruption) in [
    (true, 'error'),
    (false, 'changed pose'),
    (false, 'silence'),
    (false, 'invalid readings'),
  ]) {
    final overlay = showSheet ? 'Sheet' : 'album popup';
    testWidgets('tilt recovers from $interruption under the $overlay', (
      tester,
    ) async {
      diagnosticLog.talker.cleanHistory();
      addTearDown(diagnosticLog.talker.cleanHistory);
      var listens = 0;
      int? stalledSubscription;
      final events = StreamController<AccelerometerEvent>.broadcast(
        onListen: () => listens++,
      );
      final originalSensors = SensorsPlatform.instance;
      SensorsPlatform.instance = _ControlledSensors(events.stream);
      addTearDown(() {
        SensorsPlatform.instance = originalSensors;
        unawaited(events.close());
      });
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomePage(albumCache: _FixedAlbumCache()),
          ),
        ),
      );
      await tester.pump();

      Future<void> holdAt(double degrees) async {
        final angle = degrees * math.pi / 180;
        for (var i = 0; i < 24; i++) {
          if (listens != stalledSubscription) {
            events.add(
              AccelerometerEvent(
                0,
                9.81 * math.cos(angle),
                9.81 * math.sin(angle),
                DateTime(2026),
              ),
            );
          }
          await tester.pump(const Duration(milliseconds: 32));
        }
        await tester.pump(const Duration(milliseconds: 160));
      }

      double pitch() => tester
          .widget<Transform>(
            find.byKey(const ValueKey('portrait-sensor-plane')),
          )
          .transform
          .entry(2, 1)
          .abs();

      await holdAt(0);
      final sheet = DeskBottomSheet.of(tester.element(find.byType(HomePage)));
      final popup = find.byKey(const ValueKey('album-cover-popup'));
      if (showSheet) {
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(NowPlayingCapsule)),
        );
        await gesture.moveBy(const Offset(0, -25));
        await gesture.moveBy(const Offset(0, -125));
        await gesture.up();
      } else {
        const tap = Offset(150, 250);
        final transform = tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!;
        final scene = transform.toScene(tap);
        final cell = (
          (scene.dy / albumGridExtent).floor(),
          (scene.dx / albumGridExtent).floor(),
        );
        final cover = find.byKey(ValueKey(('selected-cover', cell)));
        await tester.tapAt(tap);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tapAt(tester.getTopLeft(cover) + const Offset(12, 12));
      }
      await tester.pump();
      await holdAt(0);
      if (showSheet) {
        expect(sheet.isPresented, isTrue);
      } else {
        expect(popup, findsOneWidget);
      }
      await holdAt(45);
      expect(pitch(), greaterThan(0.1));

      if (interruption == 'error') {
        events.addError(StateError('temporary sensor interruption'));
        await tester.pump();
      }
      final changedPose = interruption == 'changed pose';
      for (var i = 0; !changedPose && i < 80; i++) {
        if (interruption == 'invalid readings') {
          events.add(AccelerometerEvent(0, 0, 0, DateTime(2026)));
        }
        await tester.pump(const Duration(milliseconds: 32));
      }
      final listensBeforeReturn = listens;
      if (!changedPose) stalledSubscription = listensBeforeReturn;
      if (showSheet) {
        sheet.dismiss();
      } else {
        await tester.tapAt(const Offset(16, 20));
      }
      await tester.pump();
      for (
        var i = 0;
        i < 60 && (sheet.isPresented || popup.evaluate().isNotEmpty);
        i++
      ) {
        if (changedPose) {
          events.add(
            AccelerometerEvent(
              0,
              9.81 / math.sqrt2,
              9.81 / math.sqrt2,
              DateTime(2026),
            ),
          );
        }
        await tester.pump(const Duration(milliseconds: 32));
      }
      expect(sheet.isPresented, isFalse);
      expect(popup, findsNothing);

      await holdAt(45);
      expect(pitch(), closeTo(0, 0.001));
      await holdAt(0);
      expect(pitch(), greaterThan(0.1));
      await holdAt(45);
      expect(pitch(), closeTo(0, 0.001));
      if (changedPose) {
        expect(listens, listensBeforeReturn);
        await tester.pumpWidget(const SizedBox.shrink());
        return;
      }
      expect(listens, greaterThan(listensBeforeReturn));
      final log = (await diagnosticLog.recentEvents()).join('\n');
      final issue = switch (interruption) {
        'error' => 'canvasTiltStreamFailed error=state',
        'silence' => 'canvasTiltSamplesSilent',
        _ => 'canvasTiltSamplesInvalid',
      };
      expect(
        log,
        stringContainsInOrder([
          'canvasTiltSubscribed',
          'canvasTiltSamplesReady',
          showSheet ? 'canvasTiltSheetOpened' : 'canvasTiltRouteCovered',
          issue,
          if (interruption == 'silence') 'canvasTiltWatchdogRetry',
          showSheet ? 'canvasTiltSheetClosed' : 'canvasTiltRouteRevealed',
          'canvasTiltReturnRetry',
          'canvasTiltSubscribed',
          'canvasTiltSamplesReady',
          'canvasTiltMotionAfterReturn',
        ]),
      );
      if (!showSheet) {
        expect(
          log,
          stringContainsInOrder(['albumPopupOpened', 'albumPopupClosed']),
        );
      }
      if (interruption == 'invalid readings') {
        expect(issue.allMatches(log), hasLength(1));
      }
      expect(log, isNot(contains('temporary sensor interruption')));
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: mobilePlatforms);
  }

  testWidgets('the cover menu freezes canvas drift and tilt until it closes', (
    tester,
  ) async {
    final events = StreamController<AccelerometerEvent>.broadcast();
    final previousSensors = SensorsPlatform.instance;
    SensorsPlatform.instance = _ControlledSensors(events.stream);
    final store = CustomArtworkStore();
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() async {
      SensorsPlatform.instance = previousSensors;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await events.close();
      store.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CustomArtworkScope(
          store: store,
          child: HomePage(albumCache: _FixedAlbumCache()),
        ),
      ),
    );
    await tester.pump();
    final transform = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    Matrix4 tilt() => tester
        .widget<Transform>(find.byKey(const ValueKey('portrait-sensor-plane')))
        .transform;

    for (var i = 0; i < 4; i++) {
      events.add(AccelerometerEvent(0, 0, 9.81, DateTime(2026)));
      await tester.pump(const Duration(milliseconds: 32));
    }
    await tester.flingFrom(const Offset(200, 400), const Offset(0, -160), 2400);
    await tester.longPressAt(const Offset(200, 400));
    await tester.pump();
    expect(find.text('Add cover'), findsOneWidget);
    final frozenPosition = transform.value.clone();
    final frozenTilt = tilt().clone();
    for (var i = 0; i < 10; i++) {
      events.add(AccelerometerEvent(7, 0, 7, DateTime(2026)));
      await tester.pump(const Duration(milliseconds: 32));
      expect(transform.value, frozenPosition);
      expect(tilt(), frozenTilt);
    }

    await tester.tapAt(const Offset(24, 120));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(transform.value, frozenPosition);
    expect(tilt(), frozenTilt);

    await tester.pump(const Duration(milliseconds: 120));
    for (var i = 0; i < 8; i++) {
      events.add(AccelerometerEvent(0, 0, 9.81, DateTime(2026)));
      await tester.pump(const Duration(milliseconds: 32));
    }
    for (var i = 0; i < 8; i++) {
      events.add(AccelerometerEvent(7, 0, 7, DateTime(2026)));
      await tester.pump(const Duration(milliseconds: 32));
    }
    expect(find.text('Add cover'), findsNothing);
    expect(transform.value, isNot(frozenPosition));
    expect(tilt(), isNot(frozenTilt));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final (description, openPopup, pressPlay) in [
    ('while a selected cover stays lifted', false, false),
    ('after playing a lifted album', false, true),
    ('after the album popup returns', true, false),
  ]) {
    testWidgets('canvas drifts again $description', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HomePage(albumCache: _FixedAlbumCache(trackCount: 1)),
        ),
      );
      await tester.pump();
      final transform = tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!;
      const tap = Offset(150, 250);
      final scene = transform.toScene(tap);
      final cell = (
        (scene.dy / albumGridExtent).floor(),
        (scene.dx / albumGridExtent).floor(),
      );
      final cover = find.byKey(ValueKey(('selected-cover', cell)));
      await tester.tapAt(tap);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final selected = transform.value.clone();
      await tester.pump(const Duration(milliseconds: 500));
      expect(transform.value, selected);

      var pausedPosition = selected;
      AlbumPlayButton? playbackButton;
      if (pressPlay) {
        // The drift timer depends on the UI action, independent of native audio.
        tester
            .widget<HomeSheet>(find.byType(HomeSheet))
            .playback!
            .bind(null, null);
        await tester.pump(const Duration(seconds: 3));
        pausedPosition = transform.value.clone();
        expect(pausedPosition, isNot(selected));
        final play = find.descendant(
          of: cover,
          matching: find.byType(AlbumPlayButton),
        );
        playbackButton = tester.widget<AlbumPlayButton>(play);
        await tester.tap(play);
        await tester.pump();
        expect(playbackButton.playback.playing, isTrue);
        await tester.pump(const Duration(milliseconds: 2900));
        expect(
          transform.value,
          pausedPosition,
          reason: 'Playing the lifted cover pauses the moving canvas again',
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (openPopup) {
        await tester.tapAt(tester.getTopLeft(cover) + const Offset(12, 12));
        await tester.pump();
        final popup = find.byKey(const ValueKey('album-cover-popup'));
        expect(popup, findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
        expect(transform.value, selected);
        await tester.tapAt(const Offset(16, 20));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(transform.value, selected);
        await tester.pump(const Duration(milliseconds: 250));
        expect(popup, findsNothing);
        await tester.pump(const Duration(seconds: 2));
        expect(
          transform.value,
          pausedPosition,
          reason: 'The canvas stays still briefly after the cover returns',
        );
        await tester.pump(const Duration(seconds: 1));
      } else if (!pressPlay) {
        await tester.pump(const Duration(seconds: 3));
      }

      await tester.pump(const Duration(milliseconds: 50));
      expect(transform.value, isNot(pausedPosition));
      expect(cover, findsOneWidget);
      if (playbackButton != null) {
        expect(playbackButton.playback.playing, isTrue);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }

  testWidgets('a single track keeps its artwork in the canvas preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomePage(albumCache: _FixedAlbumCache(trackCount: 1)),
      ),
    );
    await tester.pump();
    const tap = Offset(150, 250);
    final scene = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .toScene(tap);
    final cell = ((scene.dy / 100).floor(), (scene.dx / 100).floor());
    await tester.tapAt(tap);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    final cover = tester.getRect(
      find.byKey(ValueKey(('selected-cover', cell))),
    );
    await tester.tapAt(cover.topLeft + const Offset(12, 12));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final popup = find.byKey(const ValueKey('album-cover-popup'));
    Finder inPopup(Type type) =>
        find.descendant(of: popup, matching: find.byType(type));
    expect(inPopup(ArtworkSourceView), findsOneWidget);
    expect(inPopup(AlbumTrackList), findsNothing);
    expect(inPopup(AlbumPlayButton), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('HomePage keeps the sensor plane inside the infinite viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomePage(albumCache: _FixedAlbumCache()),
      ),
    );
    await tester.pump();
    expect(find.byType(PortraitTilt), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlbumCanvasViewport),
        matching: find.byType(PortraitTilt),
      ),
      findsOneWidget,
    );
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'the canvas preserves the portrait sensor plane across rebuilds',
    (tester) async {
      final events = StreamController<AccelerometerEvent>.broadcast();
      addTearDown(events.close);
      final originalSensors = SensorsPlatform.instance;
      final originalPlatformOverride = debugDefaultTargetPlatformOverride;
      SensorsPlatform.instance = _ControlledSensors(events.stream);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        SensorsPlatform.instance = originalSensors;
        debugDefaultTargetPlatformOverride = originalPlatformOverride;
      });
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final transform = TransformationController();
      final playback = AlbumPlayback();
      addTearDown(transform.dispose);
      addTearDown(playback.dispose);
      final layout = HomeAlbumLayoutState();
      final interaction = CanvasInteractionState(CanvasDrift());

      Widget canvas({bool xerox = false}) => MaterialApp(
        home: AlbumCanvasViewport(
          albums: const [
            {
              'asset': 'assets/albums/02_rooms_without_echo.jpg',
              'title': 'Album',
              'artist': 'Artist',
            },
          ],
          layout: layout,
          transform: transform,
          interaction: interaction,
          playback: playback,
          xerox: xerox,
          interactionBlocked: false,
          onViewportSizeChanged: (_) {},
          onTileSelected: (_, _) {},
          animateSourceTile: (_, _, child) => child,
        ),
      );

      await tester.pumpWidget(canvas());
      expect(find.byType(PortraitTilt), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(events.hasListener, isTrue);

      void emit(double x, double y, double z) {
        events.add(AccelerometerEvent(x, y, z, DateTime(2026)));
      }

      for (var i = 0; i < 4; i++) {
        emit(0, 9.81, 0);
        await tester.pump(const Duration(milliseconds: 32));
      }
      for (var i = 0; i < 12; i++) {
        emit(4, 8, 4);
        await tester.pump(const Duration(milliseconds: 32));
      }
      await tester.pumpAndSettle();

      Matrix4 matrix() => tester
          .widget<Transform>(
            find.byKey(const ValueKey('portrait-sensor-plane')),
          )
          .transform;
      final tilted = matrix().entry(0, 2);
      expect(tilted.abs(), greaterThan(0.01));

      await tester.pumpWidget(canvas(xerox: true));
      await tester.pump();
      expect(events.hasListener, isTrue);
      expect(matrix().entry(0, 2), closeTo(tilted, 1e-6));
      expect(find.byType(PortraitTilt), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(events.hasListener, isFalse);
      SensorsPlatform.instance = originalSensors;
      debugDefaultTargetPlatformOverride = originalPlatformOverride;
    },
  );
}
