import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/canvas/album_artwork_atlas.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/canvas/album_cover_entrance.dart';
import 'package:musaic/features/canvas/album_grid_snapshot.dart';
import 'package:musaic/features/canvas/album_sprite_canvas.dart';
import 'package:musaic/features/canvas/canvas_drift.dart';
import 'package:musaic/features/canvas/canvas_interaction_state.dart';
import 'package:musaic/features/canvas/home_album_layout_state.dart';
import 'package:musaic/features/canvas/portrait_tilt.dart';
import 'package:musaic/features/canvas/selected_album.dart';
import 'package:musaic/features/music/playback/album_playback.dart';

void main() {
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
    final lifted = tester.widgetList<SelectedAlbum>(find.byType(SelectedAlbum));
    expect(lifted.length, greaterThan(1));
    final scale = lifted.first.liftScale;
    expect(scale.value, closeTo(1.16, 0.001));
    expect(lifted.every((album) => identical(album.liftScale, scale)), isTrue);
    expect(batched, findsOneWidget);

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
