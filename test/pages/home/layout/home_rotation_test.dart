import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/bottom_sheet_host.dart';
import 'package:musaic/features/canvas/album_grid_snapshot.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/canvas/selected_album.dart';
import 'package:musaic/services/extensions/extension_library.dart';
import 'package:musaic/storage/extensions/extension_files.dart';
import 'package:musaic/storage/extensions/installed_extension.dart';
import 'package:musaic/storage/music/music_source_canvas.dart';
import 'package:musaic/storage/music/music_source_storage.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic/features/canvas/canvas_perspective_shadow.dart';
import 'package:musaic/features/coverflow/album_coverflow.dart';
import 'package:musaic/pages/home/home_page.dart';
import 'package:musaic/pages/home/home_sheet.dart';
import 'package:musaic/features/layout/album_layout_transition.dart';
import 'package:musaic/features/music/playback/album_play_button.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/services/mock_album_cache.dart';
import 'package:musaic/services/music/music_models.dart';
import 'package:musaic/services/music/music_source_controller.dart';
import 'package:musaic/storage/settings/canvas_perspective_preference.dart';
import 'package:musaic/ui/bottom_sheet/bottom_sheet.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:musaic/storage/settings/usage_guide_preference.dart';
import 'package:musaic/features/canvas/album_sprite_canvas.dart';
import 'package:musaic/features/canvas/album_canvas.dart';
import 'package:musaic/features/artwork/presentation/directory_artwork.dart';

import '../../../features/canvas/wave_test_sensors.dart';

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../../services/recording_effect_host.dart';

class RotationAlbumCache extends MockAlbumCache {
  @override
  Future<List<Map<String, dynamic>>> load() async => List.generate(
    17,
    (i) => {
      'id': 'test-album-$i',
      'asset': 'assets/albums/02_rooms_without_echo.jpg',
      'artist': 'Artist $i',
      'title': 'Album $i',
    },
  );
  @override
  Future<void> warmImages(
    Future<void> Function(ImageProvider) precache,
  ) async {}
}

void _mockRotationPlugins(WidgetTester tester) {
  final messenger = tester.binding.defaultBinaryMessenger;
  for (final name in [
    'dev.fluttercommunity.plus/sensors/method',
    'dev.fluttercommunity.plus/sensors/accelerometer',
    'pulsar',
  ]) {
    final channel = MethodChannel(name);
    messenger.setMockMethodCallHandler(channel, (_) async => 0);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final cache = Directory.systemTemp.createTempSync('musaic-rotation-');
  messenger.setMockMethodCallHandler(pathChannel, (_) async => cache.path);
  addTearDown(() {
    messenger.setMockMethodCallHandler(pathChannel, null);
    cache.deleteSync(recursive: true);
  });
}

class _CanvasFiles extends Fake implements ExtensionFiles {
  @override
  Future<List<InstalledExtension>> load() async => [
    for (final id in ['sourceA', 'sourceB'])
      (id: id, name: 'Same name', version: '1.0.0', iconBytes: null),
  ];
}

class _CanvasStorage extends Fake implements MusicSourceStorage {
  final values = <String, Object?>{};
  @override
  Future<Object?> read(String key) async => values[key];
  @override
  Future<void> write(String key, Object? value) async {
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

Future<void> _completeFirstUseGuides() async {
  final previous = SharedPreferencesAsyncPlatform.instance;
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  for (final intro in UsageGuideIntro.values) {
    await UsageGuidePreference.markIntroSeen(intro);
  }
}

void main() {
  testWidgets(
    'pinching a restored canvas stops at the original tile size',
    (tester) async {
      _mockRotationPlugins(tester);
      await _completeFirstUseGuides();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final savedScale in [.8, .4, .16]) {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: HomePage(
              key: ValueKey(savedScale),
              albumCache: RotationAlbumCache(),
              initialSession: (
                canvas: (
                  scale: savedScale,
                  x: 0,
                  y: 0,
                  perspective: Offset.zero,
                  coverFlow: false,
                  focusedAlbum: null,
                ),
                source: null,
                playback: null,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        final view = tester.widget<InteractiveViewer>(
          find.byType(InteractiveViewer),
        );
        double tileWidth() => MatrixUtils.transformRect(
          view.transformationController!.value,
          albumGridRect((0, 0)),
        ).width;
        expect(tileWidth(), closeTo(100 * savedScale.clamp(.4, 2.5), .001));
        final left = await tester.startGesture(const Offset(30, 350));
        final right = await tester.startGesture(const Offset(370, 350));
        for (final gap in [140.0, 110.0, 80.0, 50.0, 20.0, 8.0]) {
          await left.moveTo(Offset(200 - gap, 350));
          await right.moveTo(Offset(200 + gap, 350));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await left.up();
        await right.up();
        expect(
          tileWidth(),
          closeTo(40, .001),
          reason: 'restored scale $savedScale',
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'a shake holds the home controls and orientation until zoom returns',
    (tester) async {
      _mockRotationPlugins(tester);
      await _completeFirstUseGuides();
      final previousSensors = SensorsPlatform.instance;
      final sensors = WaveTestSensors();
      SensorsPlatform.instance = sensors;
      addTearDown(() async {
        SensorsPlatform.instance = previousSensors;
        await sensors.samples.close();
      });
      final requests = <List<String>>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          requests.add((call.arguments as List).cast<String>());
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DirectoryArtworkScope(
            library: null,
            child: AppBottomSheetHost(
              child: HomePage(albumCache: RotationAlbumCache()),
            ),
          ),
        ),
      );
      final sprites = find.byType(AlbumSpriteCanvas);
      final batched = defaultTargetPlatform == TargetPlatform.android;
      bool artworkReady() => batched
          ? sprites.evaluate().isNotEmpty
          : tester
                .widgetList<RawImage>(find.byType(RawImage))
                .any((image) => image.image != null);
      for (var i = 0; i < 35 && !artworkReady(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(artworkReady(), isTrue);
      final viewport = tester.widget<AlbumCanvasViewport>(
        find.byType(AlbumCanvasViewport),
      );
      final activity = viewport.interaction;
      sensors.shake(DateTime.utc(2026));
      await tester.pump();
      await tester.pump();
      expect(activity.waveZoomActive, isTrue);
      expect(requests.last, ['DeviceOrientation.portraitUp']);
      final button = find.byKey(const ValueKey('layout-switch'));
      expect(button.hitTestable(), findsNothing);
      await tester.tap(button, warnIfMissed: false);
      await tester.drag(
        find.byType(NowPlayingCapsule),
        const Offset(0, 140),
        warnIfMissed: false,
      );
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 820));
      expect(viewport.curvedWall!.active.value, isFalse);
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getColumn(0)
            .length,
        closeTo(.16, .00001),
      );
      tester.view.physicalSize = const Size(800, 400);
      await tester.pump();
      expect(activity.waveZoomActive, isTrue);
      expect(find.byType(AlbumCoverFlow), findsNothing);
      expect(find.byType(AlbumLayoutTransition), findsNothing);
      final motion = batched
          ? tester.widget<AlbumSpriteCanvas>(sprites).tileMotion!
          : tester.widget<AlbumCanvas>(find.byType(AlbumCanvas)).tileMotion!;
      expect(motion.isActive, isTrue);
      for (var i = 0; i < 93 && motion.isActive; i++) {
        await tester.pump(const Duration(milliseconds: 33));
      }
      expect(motion.isActive, isFalse);
      await tester.pump(const Duration(milliseconds: 180));
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getColumn(0)
            .length,
        greaterThan(.165),
      );
      expect(activity.waveZoomActive, isTrue);
      expect(find.byType(AlbumLayoutTransition), findsNothing);
      await tester.tapAt(const Offset(80, 60));
      await tester.pump(const Duration(milliseconds: 640));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      expect(activity.waveZoomActive, isFalse);
      expect(requests.last, isEmpty);
      expect(find.byType(AlbumCoverFlow), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'long press deletes an album from both layouts after confirmation',
    (tester) async {
      _mockRotationPlugins(tester);
      await _completeFirstUseGuides();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Widget app() => MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomePage(albumCache: RotationAlbumCache()),
        ),
      );
      Future<void> animate() async {
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
      }

      Future<void> openDeleteConfirmation() async {
        await animate();
        await tester.tap(find.text('Delete'));
        await animate();
        expect(find.text('Delete album?'), findsOneWidget);
      }

      List<Map<String, dynamic>> flowAlbums() =>
          tester.widget<AlbumCoverFlow>(find.byType(AlbumCoverFlow)).albums;
      AlbumCanvasViewport canvas() =>
          tester.widget<AlbumCanvasViewport>(find.byType(AlbumCanvasViewport));

      await tester.pumpWidget(app());
      await animate();
      final initial = flowAlbums();
      final cover = find.byKey(const ValueKey('cover-0'));
      expect(initial.first['id'], 'test-album-0');

      await tester.longPress(cover);
      await openDeleteConfirmation();
      await tester.tap(find.text('Cancel'));
      await animate();
      expect(flowAlbums(), initial);

      await tester.longPress(cover);
      await openDeleteConfirmation();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await animate();
      final remaining = initial.skip(1).map((album) => album['id']).toList();
      expect(flowAlbums().map((album) => album['id']), remaining);

      tester.view.physicalSize = const Size(400, 800);
      await animate();
      expect(canvas().albums.map((album) => album['id']), remaining);

      const tile = Offset(170, 330);
      await tester.longPressAt(tile);
      await openDeleteConfirmation();
      await tester.tap(find.text('Cancel'));
      await animate();

      await tester.tapAt(tile);
      await animate();
      final (row, column) = canvas().layout.selectedAlbum!;
      final selectedId = canvas().layout.albumAt(
        row,
        column,
        canvas().albums,
      )['id'];
      final selected = find.byKey(ValueKey(('selected-cover', (row, column))));
      tester.widget<SelectedAlbum>(selected).onOpen(tester.element(selected));
      await animate();
      final popup = find.byKey(const ValueKey('album-cover-popup'));
      await tester.longPress(popup);
      await openDeleteConfirmation();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await animate();
      await animate();
      expect(popup, findsNothing);
      final afterPopup = remaining.where((id) => id != selectedId).toList();
      expect(canvas().albums.map((album) => album['id']), afterPopup);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(app());
      await animate();
      expect(canvas().albums.map((album) => album['id']), afterPopup);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'canvas speed stays scoped to canvas after rotating to Cover Flow',
    (tester) async {
      _mockRotationPlugins(tester);
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomePage(albumCache: RotationAlbumCache()),
          ),
        ),
      );
      await tester.pump();
      final speed = tester
          .widget<HomeSheet>(find.byType(HomeSheet))
          .albumMovementSpeed!;
      await speed.select(200);
      tester.view.physicalSize = const Size(800, 400);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final flow = tester.widget<AlbumCoverFlow>(find.byType(AlbumCoverFlow));
      expect(speed.rate, 2);
      expect(flow.movementRate, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Home restores the selected source and switches its published covers in both layouts',
    (tester) async {
      _mockRotationPlugins(tester);
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final stores = <String, _CanvasStorage>{};
      MusicSourceCanvases reopen() => MusicSourceCanvases(
        openStorage: (s) =>
            stores.putIfAbsent(s.identifier, _CanvasStorage.new),
      );
      final initial = ExtensionLibrary(
        files: _CanvasFiles(),
        canvases: reopen(),
      );
      await initial.setEnabled(true);
      await initial.select('sourceA');
      final ref = ResourceId('sourceA', MusicResourceKind.playlist, 'same');
      await initial.canvases
          .forSource(const MusicSourceStorageScope.extension('sourceA'))
          .publish(PlaylistItem(ref, 'First cover'));
      final library = ExtensionLibrary(
        files: _CanvasFiles(),
        canvases: reopen(),
      );
      final sources = MusicSourceController(extensions: library);
      addTearDown(sources.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomePage(albumCache: RotationAlbumCache(), sources: sources),
          ),
        ),
      );
      await tester.pump();
      List<String> titles(List<Map<String, dynamic>> albums) =>
          albums.map((e) => e['title'] as String).toList();
      List<String> grid() => titles(
        tester
            .widget<AlbumCanvasViewport>(find.byType(AlbumCanvasViewport))
            .albums,
      );
      List<String> flow() => titles(
        tester.widget<AlbumCoverFlow>(find.byType(AlbumCoverFlow)).albums,
      );
      expect(grid(), ['First cover']);
      await library.select('sourceB');
      await tester.pump();
      expect(find.byType(AlbumCanvasViewport), findsNothing);
      final b = library.canvases.forSource(
        const MusicSourceStorageScope.extension('sourceB'),
      );
      const second = ResourceId('sourceB', MusicResourceKind.track, 'same');
      await b.publish(const PlaylistItem(second, 'Second cover'));
      await tester.pump();
      expect(grid(), ['Second cover']);
      tester.view.physicalSize = const Size(800, 400);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(flow().toSet(), {'Second cover'});
      await library.select('sourceA');
      await tester.pump();
      expect(flow().toSet(), {'First cover'});
      await b.remove(second);
      await tester.pump();
      expect(flow().toSet(), {'First cover'});
      await library.setEnabled(false);
      await tester.pump();
      expect(flow(), contains('Album 0'));
      expect(flow(), isNot(contains('First cover')));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('static shadow fades through Cover Flow, pages and sheets', (
    tester,
  ) async {
    _mockRotationPlugins(tester);
    final preferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
    const portrait = Size(400, 800);
    const landscape = Size(800, 400);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = portrait;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomePage(albumCache: RotationAlbumCache()),
        ),
      ),
    );
    await tester.pump();
    final shadow = find.byType(CanvasPerspectiveShadow);
    expect(shadow, findsNothing);
    tester
        .widget<HomeSheet>(find.byType(HomeSheet))
        .canvasPerspective!
        .preference
        .setMode(CanvasPerspectiveMode.fixed);
    await tester.pump();
    double opacity() => tester
        .widgetList<FadeTransition>(
          find.descendant(of: shadow, matching: find.byType(FadeTransition)),
        )
        .fold(1.0, (alpha, fade) => alpha * fade.opacity.value);
    expect(shadow, findsOneWidget);
    expect(opacity(), 1);

    tester.view.physicalSize = landscape;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 230));
    final outgoing = opacity();
    expect(outgoing, inExclusiveRange(0.0, 1.0));
    tester.view.physicalSize = portrait;
    await tester.pump();
    expect(opacity(), closeTo(outgoing, .001));
    await tester.pump(const Duration(milliseconds: 90));
    expect(opacity(), inExclusiveRange(outgoing, 1.0));
    await tester.pump(const Duration(milliseconds: 550));
    expect(opacity(), 1);

    tester.view.physicalSize = landscape;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 550));
    expect(shadow, findsNothing);
    tester.view.physicalSize = portrait;
    await tester.pump();
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 260));
    expect(opacity(), closeTo(.5, .03));
    await tester.pump(const Duration(milliseconds: 300));
    expect(opacity(), 1);

    final context = tester.element(shadow);
    final navigator = Navigator.of(context);
    navigator.push<void>(
      PageRouteBuilder(
        opaque: false,
        pageBuilder: (_, _, _) => const SizedBox.expand(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(opacity(), inExclusiveRange(0.0, 1.0));
    await tester.pump(const Duration(milliseconds: 350));
    expect(opacity(), 0);
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(opacity(), inExclusiveRange(0.0, 1.0));
    await tester.pump(const Duration(milliseconds: 350));
    expect(opacity(), 1);

    final sheets = DeskBottomSheet.of(context);
    final id = sheets.present(const SizedBox(height: 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(opacity(), inExclusiveRange(0.0, 1.0));
    await tester.pump(const Duration(seconds: 1));
    expect(opacity(), 0);
    sheets.dismiss(id);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester
        .pump(); // The host becomes visible after the last sheet closes.
    await tester.pump(const Duration(milliseconds: 150));
    expect(opacity(), inExclusiveRange(0.0, 1.0));
    await tester.pump(const Duration(milliseconds: 350));
    expect(opacity(), 1);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('warmed covers remain visible during rotation and handoff', (
    tester,
  ) async {
    _mockRotationPlugins(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomePage(albumCache: RotationAlbumCache()),
      ),
    );
    await tester.pump();
    final context = tester.element(find.byType(HomePage));
    await tester.runAsync(
      () => precacheImage(
        const ResizeImage(
          AssetImage('assets/albums/02_rooms_without_echo.jpg'),
          width: 128,
          height: 128,
          policy: ResizeImagePolicy.fit,
        ),
        context,
      ),
    );
    final covers = find.byWidgetPredicate(
      (widget) => widget is RawImage && widget.image != null,
    );
    await tester.pump();
    expect(covers, findsWidgets);

    final blankFrames = <String>[];
    for (final size in [const Size(800, 400), const Size(400, 800)]) {
      tester.view.physicalSize = size;
      for (var frame = 0; frame < 35; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (covers.evaluate().isEmpty) {
          blankFrames.add('${size.width}×${size.height}, frame $frame');
        }
      }
    }
    expect(blankFrames, isEmpty);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'return to canvas fits the landscape strip to the portrait viewport',
    (tester) async {
      _mockRotationPlugins(tester);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HomePage(albumCache: RotationAlbumCache()),
        ),
      );
      await tester.pump();
      expect(find.byType(AlbumCoverFlow), findsOneWidget);
      final capsule = find.byType(NowPlayingCapsule);
      final opacity = find.descendant(
        of: capsule,
        matching: find.byType(Opacity),
      );
      expect(capsule, findsNothing);

      tester.view.physicalSize = const Size(400, 800);
      await tester.pump();
      expect(find.byType(AlbumCoverFlow), findsNothing);
      final transition = find.byType(AlbumLayoutTransition);
      expect(transition, findsOneWidget);
      expect(tester.widget<Opacity>(opacity).opacity, 0);
      final transforms = tester.widgetList<Transform>(
        find.descendant(of: transition, matching: find.byType(Transform)),
      );
      final plane = transforms.singleWhere(
        (widget) => widget.transform.entry(3, 2) > 0,
      );
      expect(plane.alignment, const Alignment(0, 0.04));
      expect(plane.transform.entry(3, 2), closeTo(0.88 / 400, 0.000001));
      final coverWidths = transforms
          .where((widget) => widget.alignment == Alignment.topLeft)
          .map((widget) => widget.transform.entry(0, 0) * 142);
      expect(coverWidths, contains(closeTo(124, 0.01)));
      expect(coverWidths, everyElement(lessThanOrEqualTo(124.01)));

      await tester.pump(const Duration(milliseconds: 250));
      expect(transition, findsOneWidget);
      expect(tester.widget<Opacity>(opacity).opacity, 0);
      await tester.pump(const Duration(milliseconds: 300));
      expect(transition, findsNothing);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(tester.widget<Opacity>(opacity).opacity, 0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<Opacity>(opacity).opacity, closeTo(0.5, 0.01));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<Opacity>(opacity).opacity, 1);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('local covers stay visible when Cover Flow returns to canvas', (
    tester,
  ) async {
    _mockRotationPlugins(tester);
    final bytes = (await tester.runAsync(
      () => rootBundle.load('assets/albums/02_rooms_without_echo.jpg'),
    ))!.buffer.asUint8List();
    final messenger = tester.binding.defaultBinaryMessenger;
    var artworkReads = 0;
    const artwork = MethodChannel('com.deskbtm.muasic.query');
    messenger.setMockMethodCallHandler(artwork, (call) async {
      expect(call.method, 'queryArtwork');
      artworkReads++;
      await Future<void>.delayed(const Duration(milliseconds: 48));
      return bytes;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(artwork, null));
    final sources = MusicSourceController();
    addTearDown(sources.dispose);
    sources.catalog.value = const [
      (
        reference: (
          provider: 'local',
          id: '1',
          kind: MusicKind.album,
          source: MusicSource.library,
          storefront: null,
        ),
        title: 'Local album',
        artist: null,
        artworkUrl: 'media-store:1?modified=1',
        trackCount: 1,
        tracks: null,
      ),
    ];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomePage(albumCache: RotationAlbumCache(), sources: sources),
      ),
    );
    await tester.pump(const Duration(milliseconds: 48));
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image).first);
    await tester.runAsync(
      () => precacheImage(image.image, tester.element(find.byType(HomePage))),
    );
    await tester.pump();
    final covers = find.byWidgetPredicate(
      (widget) => widget is RawImage && widget.image != null,
    );
    expect(covers, findsWidgets);
    expect(artworkReads, 1);

    tester.view.physicalSize = const Size(400, 800);
    final blankFrames = <int>[];
    for (var frame = 0; frame < 35; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (covers.evaluate().isEmpty) blankFrames.add(frame);
    }
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(blankFrames, isEmpty, reason: '$artworkReads local artwork reads');
    expect(artworkReads, 1);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'layout buttons switch manually and phone rotation resets the layout',
    (tester) async {
      await _completeFirstUseGuides();
      final mobile =
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS;
      final orientationRequests = <List<String>>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientationRequests.add((call.arguments as List).cast<String>());
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = mobile
          ? const Size(400, 800)
          : const Size(1000, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomePage(albumCache: RotationAlbumCache()),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.byType(AlbumCoverFlow), findsNothing);
      if (!mobile) tester.view.physicalSize = const Size(1400, 800);
      await tester.pump();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      final wakeButton = find.byKey(const ValueKey('layout-switch-wake'));
      final button = find.byKey(const ValueKey('layout-switch'));
      expect(wakeButton, findsNothing);
      expect(button.hitTestable(), findsOneWidget);

      Future<void> changeSetting(bool enabled) async {
        final sheet = DeskBottomSheet.of(tester.element(find.byType(HomePage)));
        await tester.drag(
          find.byType(NowPlayingCapsule),
          const Offset(0, -150),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(sheet.isPresented, isTrue);
        expect(find.byType(TabBar), findsNothing);
        final music = find.widgetWithText(ListTile, 'Music');
        await tester.ensureVisible(music);
        await tester.tap(music);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        final tile = find.widgetWithText(
          SwitchListTile,
          'Show layout switcher',
        );
        expect(
          find.text('Switch to Cover Flow in portrait mode.'),
          findsOneWidget,
        );
        expect(tester.widget<SwitchListTile>(tile).value, !enabled);
        expect(tester.widget<SwitchListTile>(tile).secondary, isNull);
        await tester.tap(tile);
        await tester.pump();
        expect(tester.widget<SwitchListTile>(tile).value, enabled);
        await tester.tap(find.byIcon(PhosphorIcons.caretDownBold));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        sheet.dismiss();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      final capsule = tester.getRect(find.byType(NowPlayingCapsule));
      final switchButton = tester.getRect(button);
      expect(capsule.center.dx, tester.view.physicalSize.width / 2);
      expect(switchButton.center.dy, capsule.center.dy);
      expect(switchButton.height, capsule.height);
      expect(switchButton.left, greaterThan(capsule.right));
      if (mobile) {
        await tester.longPress(button);
        expect(orientationRequests, [
          [
            'DeviceOrientation.landscapeLeft',
            'DeviceOrientation.landscapeRight',
          ],
        ]);
        tester.view.physicalSize = const Size(800, 400);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(find.byType(AlbumCoverFlow), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsNothing);
        expect(
          find.descendant(
            of: button,
            matching: find.byIcon(PhosphorIcons.deviceRotate),
          ),
          findsOneWidget,
        );
        await tester.tap(button);
        expect(orientationRequests, hasLength(2));
        expect(orientationRequests.last, ['DeviceOrientation.portraitUp']);
        tester.view.physicalSize = const Size(400, 800);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(find.byType(InteractiveViewer), findsOneWidget);
      }
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump();
      expect(find.byType(AlbumCoverFlow), findsOneWidget);
      expect(find.byType(NowPlayingCapsule), findsNothing);
      expect(orientationRequests, hasLength(mobile ? 2 : 0));
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      await tester.pump();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      if (mobile) {
        tester.view.physicalSize = const Size(800, 400);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(find.byType(AlbumCoverFlow), findsOneWidget);
        expect(button, findsNothing);
        expect(wakeButton, findsNothing);

        tester.view.physicalSize = const Size(400, 800);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(find.byType(InteractiveViewer), findsOneWidget);
      }
      await changeSetting(false);
      expect(wakeButton, findsNothing);
      expect(button, findsNothing);
      if (mobile) {
        expect(orientationRequests, hasLength(3));
        expect(orientationRequests.last, isEmpty);
        tester.view.physicalSize = const Size(800, 400);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(find.byType(AlbumCoverFlow), findsOneWidget);
        expect(button, findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'transition stays separate from original CoverFlow (reduced=$reduced)',
      (tester) async {
        await _completeFirstUseGuides();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(400, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        RecordingEffectHost().install();
        const channel = MethodChannel('pulsar');
        final calls = <String>[];
        var handle = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call.method);
            if (call.method == 'Pulsar_hapticSupport') return 3;
            if (call.method == 'PatternComposer_parsePattern') return ++handle;
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
            home: HomePage(albumCache: RotationAlbumCache()),
          ),
        );
        await tester.pump();
        expect(handle, 10);
        // Exercise playback UI across rotation without loading native audio.
        tester
            .widget<HomeSheet>(find.byType(HomeSheet))
            .playback!
            .bind(null, null);
        Finder pauseIcon(Finder button) => find
            .descendant(
              of: button,
              matching: find.byIcon(PhosphorIcons.pauseFill),
            )
            .hitTestable();
        const tap = Offset(150, 250);
        final scene = tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .toScene(tap);
        final cell = (
          (scene.dy / albumGridExtent).floor(),
          (scene.dx / albumGridExtent).floor(),
        );
        await tester.tapAt(tap);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        final selectedButton = find.descendant(
          of: find.byKey(ValueKey(('selected-cover', cell))),
          matching: find.byType(AlbumPlayButton),
        );
        await tester.tap(selectedButton);
        await tester.pump();
        expect(pauseIcon(selectedButton), findsOneWidget);
        tester.view.physicalSize = const Size(800, 400);
        await tester.pump();
        if (!reduced) {
          expect(find.byType(AlbumCoverFlow), findsNothing);
          final transition = tester.widget<AlbumLayoutTransition>(
            find.byType(AlbumLayoutTransition),
          );
          await tester.pump(const Duration(milliseconds: 180));
          final before = transition.progress.value;
          expect(before, inExclusiveRange(0.0, 1.0));
          tester.view.physicalSize = const Size(400, 800);
          await tester.pump();
          expect(transition.progress.value, before);
          await tester.pump(const Duration(milliseconds: 550));
          await tester.pump();
          expect(find.byType(InteractiveViewer), findsOneWidget);
          tester.view.physicalSize = const Size(800, 400);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 550));
          await tester.pump();
        }
        expect(find.byType(AlbumLayoutTransition), findsNothing);
        expect(find.byType(AlbumCoverFlow), findsOneWidget);
        expect(calls.where((c) => c == 'PatternComposer_play'), isEmpty);
        final flowFinder = find.byType(AlbumCoverFlow);
        final flow = tester.widget<AlbumCoverFlow>(flowFinder);
        final flowButton = find
            .descendant(of: flowFinder, matching: find.byType(AlbumPlayButton))
            .hitTestable();
        expect(flow.playback!.playing, isTrue);
        final button = tester.widget<AlbumPlayButton>(flowButton);
        if (flow.playback!.isPlaying(button.asset, button.title)) {
          await tester.tap(flowButton);
          await tester.pump();
        }
        expect(
          find.byIcon(PhosphorIcons.playFill).hitTestable(),
          findsOneWidget,
        );
        final next = flow.initialPosition.round() + 1;
        final title = flow.albums[next % flow.albums.length]['title'] as String;
        if (!reduced) {
          await tester.tap(find.byKey(ValueKey('cover-$next')));
          await tester.pumpAndSettle();
          expect(find.text(title), findsOneWidget);
        }
        final nextButton = tester.widget<AlbumPlayButton>(flowButton);
        await tester.tap(flowButton);
        await tester.pump();
        expect(pauseIcon(flowButton), findsOneWidget);
        tester.view.physicalSize = const Size(400, 800);
        await tester.pump();
        if (!reduced) await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(find.byType(InteractiveViewer), findsOneWidget);
        expect(
          flow.playback!.isPlaying(nextButton.asset, nextButton.title),
          isTrue,
        );
        expect(handle, 10);
        expect(calls.where((c) => c == 'PatternComposer_release'), isEmpty);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(
          calls.where((c) => c == 'PatternComposer_release'),
          hasLength(10),
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }
}
