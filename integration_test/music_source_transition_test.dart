import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/bottom_sheet_host.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/pages/home/home_page.dart';
import 'package:musaic/pages/home/home_sheet.dart';
import 'package:musaic/services/mock_album_cache.dart';
import 'package:musaic/services/music/music_provider.dart';
import 'package:musaic/services/music/music_source_controller.dart';
import 'package:musaic/storage/settings/usage_guide_preference.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('switches the grid from local music to the demo source', (
    tester,
  ) async {
    final preferences = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
    await UsageGuidePreference.markIntroSeen(UsageGuideIntro.playback);
    final sources = MusicSourceController(createLocal: _LocalLibrary.new);
    addTearDown(sources.dispose);
    final demoCache = MockAlbumCache();
    final demoAlbums = await demoCache.load();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomePage(albumCache: demoCache, sources: sources),
        ),
      ),
    );

    final demo = find.byKey(const ValueKey('music-source-mock'));
    final local = find.byKey(const ValueKey('music-source-local'));
    final capsule = find.byType(NowPlayingCapsule);
    final settledSource = find.byWidgetPredicate(
      (widget) => widget is HomeSheet && widget.sourceSwitching?.value == false,
      description: 'settled music source',
    );
    final canvas = find.byType(AlbumCanvasViewport);
    List<Map<String, dynamic>> canvasAlbums() =>
        tester.widget<AlbumCanvasViewport>(canvas).albums;

    Future<void> waitFor(Finder target) async {
      final elapsed = Stopwatch()..start();
      while (target.evaluate().isEmpty &&
          elapsed.elapsed < const Duration(seconds: 10)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(target, findsWidgets);
    }

    Future<void> openMusicSources() async {
      await waitFor(settledSource);
      await waitFor(capsule.hitTestable());
      final l10n = AppLocalizations.of(tester.element(capsule));
      final source = find.widgetWithText(ListTile, l10n.musicSource);
      await tester.drag(capsule, const Offset(0, -140));
      await waitFor(source.hitTestable());
      expect(demo, findsNothing);
      await tester.tap(source);
      await waitFor(demo.hitTestable());
    }

    await waitFor(canvas);
    expect(canvasAlbums(), same(demoAlbums));
    await openMusicSources();
    await tester.tap(local);
    await waitFor(
      find.byWidgetPredicate(
        (widget) =>
            widget is AlbumCanvasViewport &&
            widget.albums.singleOrNull?['title'] ==
                _LocalLibrary.sampleAlbum.title,
      ),
    );
    await waitFor(settledSource);
    expect(sources.localSelected.value, isTrue);
    expect(canvasAlbums().single['title'], _LocalLibrary.sampleAlbum.title);

    await openMusicSources();
    expect(tester.widget<ListTile>(demo).selected, isFalse);
    await tester.tap(demo);
    await waitFor(
      find.byWidgetPredicate(
        (widget) =>
            widget is AlbumCanvasViewport &&
            identical(widget.albums, demoAlbums),
      ),
    );
    await waitFor(settledSource);
    expect(sources.localSelected.value, isFalse);
    expect(canvasAlbums(), same(demoAlbums));
    await openMusicSources();
    expect(tester.widget<ListTile>(demo).selected, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _LocalLibrary extends Fake implements MusicProvider {
  static const ProviderAlbum sampleAlbum = (
    reference: (
      provider: 'local',
      id: 'test-album',
      kind: MusicKind.album,
      source: MusicSource.library,
      storefront: null,
    ),
    title: 'Local test album',
    artist: 'Local test artist',
    artworkUrl: 'assets/albums/02_rooms_without_echo.jpg',
    trackCount: 1,
    tracks: null,
  );

  @override
  String get id => 'local';

  @override
  Future<void> initialize() async {}

  @override
  Future<MusicAccess> authorizationStatus() async => MusicAccess.authorized;

  @override
  Future<MusicPage<ProviderAlbum>> libraryAlbums({
    int limit = 25,
    String? cursor,
  }) async => (items: [sampleAlbum], nextCursor: null);

  @override
  Stream<MusicPlayback> get playback => const Stream.empty();

  @override
  Future<void> dispose() async {}
}
