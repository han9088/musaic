import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/artwork/presentation/album_color_family.dart';
import 'package:musaic/features/canvas/album_artwork_atlas.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/canvas/album_cover_entrance.dart';
import 'package:musaic/features/canvas/album_grid_snapshot.dart';
import 'package:musaic/features/canvas/album_sprite_canvas.dart';
import 'package:musaic/features/canvas/canvas_drift.dart';
import 'package:musaic/features/canvas/canvas_interaction_state.dart';
import 'package:musaic/features/canvas/flat_lifted_album_copies.dart';
import 'package:musaic/features/canvas/home_album_layout_state.dart';
import 'package:musaic/features/canvas/portrait_tilt.dart';
import 'package:musaic/features/canvas/selected_album.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'wave_test_sensors.dart';

void main() {
  testWidgets(
    'a shake lowers every raised copy before zooming out, changing the wall and zooming back',
    (tester) async {
      final sensors = WaveTestSensors();
      final previousSensors = SensorsPlatform.instance;
      SensorsPlatform.instance = sensors;
      final cache = Directory.systemTemp.createTempSync('musaic-wave-test-');
      const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(pathChannel, (_) async => cache.path);
      final startView = Matrix4.identity()
        ..translateByDouble(-35, 21, 0, 1)
        ..scaleByDouble(1.25, 1.25, 1.25, 1);
      final transform = TransformationController(startView.clone());
      final playback = AlbumPlayback();
      final interaction = CanvasInteractionState(CanvasDrift());
      final layout = HomeAlbumLayoutState()..selectedAlbum = (0, 0);
      addTearDown(() async {
        SensorsPlatform.instance = previousSensors;
        await sensors.samples.close();
        messenger.setMockMethodCallHandler(pathChannel, null);
        cache.deleteSync(recursive: true);
        transform.dispose();
        playback.dispose();
        interaction.dispose();
      });

      const albums = [
        {'asset': 'assets/albums/02_rooms_without_echo.jpg', 'title': 'Rooms'},
        {'asset': 'assets/albums/03_ink_beneath_water.jpg', 'title': 'Ink'},
        {'asset': 'assets/albums/07_glass_hours.jpg', 'title': 'Glass'},
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumCanvasViewport(
            albums: albums,
            layout: layout,
            transform: transform,
            interaction: interaction,
            playback: playback,
            xerox: false,
            interactionBlocked: false,
            tileMotionEnabled: true,
            shakeWaveEnabled: true,
            perspectiveEnabled: false,
            artworkFamilyOf: (_) => null,
            onViewportSizeChanged: (_) {},
            onTileSelected: (_, _) {},
            animateSourceTile: (_, _, child) => child,
          ),
        ),
      );
      final batched = find.byType(AlbumSpriteCanvas);
      for (var i = 0; i < 25 && batched.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      final motion = tester.widget<AlbumSpriteCanvas>(batched).tileMotion!;
      TransformationController displayedView() =>
          tester.widget<AlbumSpriteCanvas>(batched).transform;
      double scale() => displayedView().value.getColumn(0).length;
      final bounds = Offset.zero & tester.getSize(batched);
      final sceneCenter = transform.toScene(bounds.center);
      Future<void> expectZoomLeg(double target) async {
        final start = scale();
        final distance = math.log(target / start);
        for (final (min, max) in [(0.04, 0.2), (0.55, 0.75), (0.9, 0.98)]) {
          await tester.pump(const Duration(milliseconds: 200));
          final progress = math.log(scale() / start) / distance;
          expect(progress, inExclusiveRange(min, max));
          expect(
            (displayedView().toScene(bounds.center) - sceneCenter).distance,
            lessThan(.00001),
          );
          expect(motion.isActive, isFalse);
        }
        await tester.pump(const Duration(milliseconds: 220));
        expect(scale(), closeTo(target, .00001));
      }

      final initialCells = AlbumGridSnapshot.intersectingCells(
        bounds,
        startView,
      ).toSet();

      final raised = find.byType(SelectedAlbum);
      await tester.pump(const Duration(milliseconds: 220));
      expect(raised.evaluate().length, greaterThan(1));
      final lift = tester
          .widget<FlatLiftedAlbumCopies>(find.byType(FlatLiftedAlbumCopies))
          .scale;
      expect(lift.value, closeTo(albumGridLiftScale, .001));

      final epoch = DateTime.utc(2026);
      sensors.shake(epoch, through: 1000);
      await tester.pump();
      expect(motion.isActive, isFalse);
      expect(layout.selectedAlbum, (0, 0));

      sensors.shake(epoch, from: 1025);
      await tester.pump();
      expect(motion.isActive, isFalse);
      expect(interaction.waveZoomActive, isTrue);
      expect(layout.selectedAlbum, isNull);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(lift.value, inExclusiveRange(1, albumGridLiftScale));
      expect(displayedView().value.storage, orderedEquals(startView.storage));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pump();
      expect(raised, findsNothing);
      expect(scale(), 1.25);
      await expectZoomLeg(.16);
      expect(motion.isActive, isTrue);
      final cells = AlbumGridSnapshot.intersectingCells(
        bounds,
        displayedView().value,
      ).toList();
      final original = {
        for (final cell in cells)
          cell: layout.albumAt(cell.$1, cell.$2, albums),
      };
      expect(initialCells.contains(cells.last), isFalse);
      await tester.pump();
      for (var i = 0; i < 13; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      final upperRow = cells
          .where((cell) => cell.$1 == cells.first.$1)
          .toList();
      final upper = upperRow[upperRow.length ~/ 2];
      final edge = upperRow.first;
      final lower = cells.last;
      expect(
        layout.albumAt(upper.$1, upper.$2, albums),
        isNot(same(original[upper])),
      );
      expect(
        layout.albumAt(edge.$1, edge.$2, albums),
        isNot(same(original[edge])),
      );
      expect(layout.albumAt(lower.$1, lower.$2, albums), same(original[lower]));

      expect(scale(), closeTo(.16, .00001));
      for (var i = 0; i < 120 && motion.isActive; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      expect(motion.isActive, isFalse);
      expect(
        layout.albumAt(lower.$1, lower.$2, albums),
        isNot(same(original[lower])),
      );
      expect(scale(), closeTo(.16, .00001));
      expect(raised, findsNothing);
      await expectZoomLeg(1.25);
      await tester.pump();
      expect(interaction.waveZoomActive, isFalse);
      expect(displayedView(), same(transform));
      expect(transform.value.storage, orderedEquals(startView.storage));

      final center = bounds.center;
      final left = await tester.startGesture(center - const Offset(180, 0));
      final right = await tester.startGesture(center + const Offset(180, 0));
      for (final radius in [150.0, 110.0, 70.0, 40.0, 16.0]) {
        await left.moveTo(center - Offset(radius, 0));
        await right.moveTo(center + Offset(radius, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(scale(), closeTo(.4, .00001));
      await left.up();
      await right.up();
      await tester.pump();

      sensors.shake(epoch.add(const Duration(seconds: 10)));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 820));
      expect(motion.isActive, isTrue);
      expect(scale(), closeTo(.16, .00001));
      expect(transform.value.getColumn(0).length, closeTo(.4, .00001));
      final userView = transform.value.clone();
      final finger = await tester.startGesture(center);
      await finger.moveBy(const Offset(120, 45));
      await finger.up();
      await tester.pump();
      expect(interaction.waveZoomActive, isTrue);
      expect(scale(), closeTo(.16, .00001));
      for (var i = 0; i < 150 && interaction.waveZoomActive; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      expect(interaction.waveZoomActive, isFalse);
      expect(displayedView(), same(transform));
      expect(transform.value.storage, orderedEquals(userView.storage));
      expect(scale(), closeTo(.4, .00001));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('touch cannot interrupt the lowering covers or zoom', (
    tester,
  ) async {
    final sensors = WaveTestSensors();
    final previousSensors = SensorsPlatform.instance;
    SensorsPlatform.instance = sensors;
    final layout = HomeAlbumLayoutState()..selectedAlbum = (0, 0);
    final transform = TransformationController();
    final playback = AlbumPlayback();
    final interaction = CanvasInteractionState(CanvasDrift());
    addTearDown(() async {
      SensorsPlatform.instance = previousSensors;
      await sensors.samples.close();
      transform.dispose();
      playback.dispose();
      interaction.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: AlbumCanvasViewport(
          albums: const [
            {'asset': 'local:missing', 'title': 'Album'},
          ],
          layout: layout,
          transform: transform,
          interaction: interaction,
          playback: playback,
          xerox: false,
          interactionBlocked: false,
          tileMotionEnabled: true,
          shakeWaveEnabled: true,
          perspectiveEnabled: false,
          artworkFamilyOf: (_) => null,
          onViewportSizeChanged: (_) {},
          onTileSelected: (_, _) {},
          animateSourceTile: (_, _, child) => child,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 220));
    final start = DateTime.utc(2026);
    sensors.shake(start);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(interaction.waveZoomActive, isTrue);
    final touch = await tester.startGesture(const Offset(30, 30));
    await tester.pump();
    expect(interaction.waveZoomActive, isTrue);
    await touch.moveBy(const Offset(80, 40));
    await touch.up();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(find.byType(SelectedAlbum), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    final view = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(
      view.transformationController!.value.getColumn(0).length,
      inExclusiveRange(.16, 1),
    );
    await tester.tapAt(const Offset(50, 50));
    await tester.pump();
    expect(interaction.waveZoomActive, isTrue);
    expect(transform.value, Matrix4.identity());
    await tester.pumpWidget(const SizedBox.shrink());
    expect(interaction.waveZoomActive, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('prepared assets switch the viewport to the batched renderer', (
    tester,
  ) async {
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    final cache = Directory.systemTemp.createTempSync('musaic-sprite-test-');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathChannel, (_) async => cache.path);
    addTearDown(() {
      messenger.setMockMethodCallHandler(pathChannel, null);
      cache.deleteSync(recursive: true);
    });
    final transform = TransformationController();
    final playback = AlbumPlayback();
    final layout = HomeAlbumLayoutState();
    final interaction = CanvasInteractionState(CanvasDrift());
    addTearDown(transform.dispose);
    addTearDown(playback.dispose);
    const preparedAlbums = [
      {'asset': 'assets/albums/02_rooms_without_echo.jpg', 'title': 'Album'},
    ];
    Widget app(String source) => MaterialApp(
      home: AlbumCanvasViewport(
        albums: source == 'assets/albums/02_rooms_without_echo.jpg'
            ? preparedAlbums
            : [
                {'asset': source, 'title': 'Album'},
              ],
        layout: layout,
        transform: transform,
        interaction: interaction,
        playback: playback,
        xerox: false,
        interactionBlocked: false,
        onViewportSizeChanged: (_) {},
        onTileSelected: (_, _) {},
        animateSourceTile: (_, _, child) => child,
      ),
    );

    await tester.pumpWidget(app('assets/albums/02_rooms_without_echo.jpg'));
    final batched = find.byType(AlbumSpriteCanvas);
    for (var i = 0; i < 25 && batched.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(batched, findsOneWidget);

    layout.selectedAlbum = (0, 0);
    await tester.pumpWidget(app('assets/albums/02_rooms_without_echo.jpg'));
    await tester.pump(const Duration(milliseconds: 220));
    final group = find.byType(FlatLiftedAlbumCopies);
    final scale = tester.widget<FlatLiftedAlbumCopies>(group).scale;
    expect(scale.value, closeTo(1.16, 0.001));
    expect(batched, findsOneWidget);
    transform.value = Matrix4.diagonal3Values(.4, .4, .4);
    await tester.pump();
    final beforeDrag = tester
        .widget<FlatLiftedAlbumCopies>(group)
        .cells
        .toSet();
    final groupState = tester.state(group);
    await tester.dragFrom(const Offset(180, 160), const Offset(-120, 90));
    await tester.pump();
    final afterDrag = tester.widget<FlatLiftedAlbumCopies>(group).cells.toSet();
    expect(afterDrag.length, greaterThan(100));
    expect(afterDrag.difference(beforeDrag), isNotEmpty);
    expect(afterDrag.intersection(beforeDrag), isNotEmpty);
    expect(tester.state(group), same(groupState));
    expect(find.byType(SelectedAlbum).evaluate().length, lessThanOrEqualTo(2));

    layout.selectedAlbum = null;
    await tester.pumpWidget(app('assets/albums/02_rooms_without_echo.jpg'));
    await tester.pump(const Duration(milliseconds: 70));
    expect(find.byType(SelectedAlbum), findsWidgets);
    expect(scale.value, greaterThan(1));
    expect(scale.value, lessThan(1.16));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.byType(SelectedAlbum), findsNothing);

    await tester.pumpWidget(app('local:missing'));
    expect(batched, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('album wall motion continues through a touch and drag', (
    tester,
  ) async {
    final cache = Directory.systemTemp.createTempSync('musaic-motion-test-');
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathChannel, (_) async => cache.path);
    addTearDown(() {
      messenger.setMockMethodCallHandler(pathChannel, null);
      cache.deleteSync(recursive: true);
    });
    final transform = TransformationController();
    final playback = AlbumPlayback();
    final interaction = CanvasInteractionState(CanvasDrift());
    addTearDown(transform.dispose);
    addTearDown(playback.dispose);
    addTearDown(interaction.dispose);
    const covers = [
      '02_rooms_without_echo',
      '03_ink_beneath_water',
      '07_glass_hours',
      '10_the_shape_of_silence',
      '15_fields_in_ochre_green',
      '18_the_house_of_warm_sand',
      '19_continuous_surface',
      '21_secondhand_sundays',
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: AlbumCanvasViewport(
          albums: [
            for (final cover in covers)
              {'asset': 'assets/albums/$cover.jpg', 'title': cover},
          ],
          layout: HomeAlbumLayoutState(),
          transform: transform,
          interaction: interaction,
          playback: playback,
          xerox: false,
          interactionBlocked: false,
          tileMotionEnabled: true,
          artworkFamilyOf: (_) => const AlbumColorFamily(
            id: 'red',
            label: 'Red',
            hue: 0,
            isNeutral: false,
          ),
          perspectiveEnabled: false,
          onViewportSizeChanged: (_) {},
          onTileSelected: (_, _) {},
          animateSourceTile: (_, _, child) => child,
        ),
      ),
    );
    final batched = find.byType(AlbumSpriteCanvas);
    for (var i = 0; i < 35 && batched.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
    final motion = tester.widget<AlbumSpriteCanvas>(batched).tileMotion!;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 80));
    expect(motion.isActive, isTrue);

    final gesture = await tester.startGesture(tester.getCenter(batched));
    await tester.pump();
    expect(motion.isActive, isTrue, reason: 'pointer down keeps the motion');

    final cell = AlbumGridSnapshot.fullyVisibleCells(
      Offset.zero & tester.getSize(batched),
      transform.value,
    ).firstWhere(motion.hidesStaticCover);
    final tile = albumGridRect(cell);
    await gesture.moveBy(const Offset(0, -24));
    await gesture.moveBy(Offset(0, -tile.top - 20));
    await tester.pump(const Duration(milliseconds: 200));
    expect(interaction.touching, isTrue);
    final clipped = MatrixUtils.transformRect(transform.value, tile);
    expect(clipped.top, lessThan(0));
    expect(clipped.bottom, greaterThan(0));
    expect(motion.isActive, isTrue, reason: 'dragging keeps the motion');

    await tester.pump(const Duration(seconds: 2));
    if (motion.isActive) {
      // The folder uses a real clock so it can sleep between animation phases.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2600)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(motion.isActive, isFalse);
    expect(motion.hidesStaticCover(cell), isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(motion.isActive, isFalse, reason: 'a held drag delays new motion');

    await gesture.up();
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a decoded cover grows from its center once', (tester) async {
    final changes = <bool>[];
    Future<void> show({required bool ready, bool animate = true}) =>
        tester.pumpWidget(
          Center(
            child: AlbumCoverEntrance(
              ready: ready,
              animate: animate,
              onMotionChanged: changes.add,
              child: const SizedBox.square(
                key: ValueKey('cover'),
                dimension: albumGridExtent,
              ),
            ),
          ),
        );
    final cover = find.byKey(const ValueKey('cover'));
    final transform = find.byType(Transform);
    double scale() => tester.widget<Transform>(transform).transform.entry(0, 0);

    await show(ready: false);
    expect(transform, findsNothing);
    final center = tester.getCenter(cover);
    await show(ready: true);
    expect(scale(), 0.72);
    expect(tester.getCenter(cover), center);
    expect(changes, [true]);
    await tester.pump(const Duration(milliseconds: 90));
    final growing = scale();
    expect(growing, inExclusiveRange(0.72, 1));
    expect(tester.getCenter(cover), center);
    await tester.pump(const Duration(milliseconds: 90));
    expect(scale(), inExclusiveRange(growing, 1));
    expect(tester.getCenter(cover), center);
    await tester.pump(const Duration(milliseconds: 200));
    expect(transform, findsNothing);
    expect(changes, [true, false]);
    await show(ready: true);
    expect(transform, findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await show(ready: true, animate: false);
    expect(transform, findsNothing);
    expect(changes, [true, false]);
  });

  testWidgets('only late covers reveal independently after a source flip', (
    tester,
  ) async {
    final motion = <(String, bool)>[];
    final ready = <String>{};
    var flipping = true;
    Future<void> show() => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          children: [
            for (final name in ['early', 'first', 'second'])
              AlbumCoverEntrance(
                key: ValueKey(name),
                ready: ready.contains(name),
                animate: !flipping,
                onMotionChanged: (moving) => motion.add((name, moving)),
                child: const SizedBox.square(dimension: albumGridExtent),
              ),
          ],
        ),
      ),
    );

    await show();
    ready.add('early');
    await show();
    expect(motion, isEmpty);
    flipping = false;
    await show();
    expect(motion, isEmpty);

    ready.add('first');
    await show();
    expect(motion, [('first', true)]);
    await tester.pump(const Duration(milliseconds: 400));
    expect(motion, [('first', true), ('first', false)]);

    ready.add('second');
    await show();
    expect(motion.last, ('second', true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(motion, [
      ('first', true),
      ('first', false),
      ('second', true),
      ('second', false),
    ]);
  });

  testWidgets(
    'batched covers retain gestures, selected hit targets and semantics',
    (tester) async {
      tester.view.physicalSize = const Size(344, 704);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();

      final atlas = (await tester.runAsync(() async {
        final images = <String, ui.Image>{};
        for (final (title, color) in [
          ('Red', Colors.red),
          ('Blue', Colors.blue),
        ]) {
          final recorder = ui.PictureRecorder();
          const extent = albumCanvasArtworkResolution;
          Canvas(recorder).drawRect(
            Rect.fromLTWH(0, 0, extent.toDouble(), extent.toDouble()),
            Paint()..color = color,
          );
          final picture = recorder.endRecording();
          images[title] = picture.toImageSync(extent, extent);
          picture.dispose();
        }
        try {
          return await CanvasArtworkAtlas.pack(images);
        } finally {
          for (final image in images.values) {
            image.dispose();
          }
        }
      }))!;
      addTearDown(atlas.dispose);
      final transform = TransformationController(
        Matrix4.diagonal3Values(.4, .4, .4)
          ..setEntry(0, 3, 13)
          ..setEntry(1, 3, 17),
      );
      addTearDown(transform.dispose);
      final taps = <(int, int)>[];
      final longPresses = <(int, int)>[];
      var opened = false;
      String album(int row, int column) =>
          gridAlbumIndex(row, column, 2) == 0 ? 'Red' : 'Blue';

      Widget app({(int, int)? selected, (int, int)? hidden}) => MaterialApp(
        home: PortraitTilt(
          child: InteractiveViewer(
            constrained: false,
            clipBehavior: Clip.none,
            transformationController: transform,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            child: AlbumSpriteCanvas(
              viewport: const Size(344, 704),
              tiltPadding: PortraitTilt.viewportPadding(const Size(344, 704)),
              transform: transform,
              atlas: atlas,
              albumAt: album,
              titleAt: album,
              onTileSelected: (row, column) => taps.add((row, column)),
              longPressAt: (row, column) =>
                  (_) => longPresses.add((row, column)),
              selected: selected,
              hidden: hidden,
              child: selected == null
                  ? null
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => opened = true,
                      child: const SizedBox.expand(),
                    ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(app());
      final red = find.semantics.byLabel('Red');
      final blue = find.semantics.byLabel('Blue');
      expect(red, findsOneWidget);
      expect(blue, findsOneWidget);
      final redNode = red.evaluate().single.id;

      await tester.tapAt(const Offset(2, 2));
      expect(taps.removeLast(), (-1, -1));
      await tester.longPressAt(const Offset(26, 41));
      expect(longPresses, [(0, 0)]);
      expect(taps, isEmpty);

      transform.value = transform.value.clone()..setEntry(0, 3, 13.25);
      await tester.pump();
      expect(red.evaluate().single.id, redNode);
      tester.semantics.tap(red);
      expect(taps, hasLength(1));

      await tester.pumpWidget(app(selected: (0, 0)));
      expect(red, findsOneWidget);
      expect(blue, findsOneWidget);
      await tester.tapAt(const Offset(26, 41));
      expect(opened, isTrue);
      expect(taps, hasLength(1));

      opened = false;
      await tester.pumpWidget(app(selected: (0, 0), hidden: (0, 0)));
      await tester.tapAt(const Offset(26, 41));
      expect(opened, isFalse);
      expect(taps, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
      semantics.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
