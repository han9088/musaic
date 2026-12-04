import 'dart:convert';

import 'package:audius_sdk/audius_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/music/account/audius_account_tab.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/services/music/audius_music_provider.dart';
import 'package:musaic/services/music/music_source_controller.dart';
import 'package:musaic/storage/music/audius_canvas_favorites_store.dart';
import 'package:musaic/storage/music/music_source_storage_web.dart' as browser;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

Map<String, Object> _album(String id, String title) => {
  'id': id,
  'playlist_name': title,
  'is_album': true,
};

void main() {
  testWidgets(
    'browses pages, searches three kinds and pins results to the canvas',
    (tester) async {
      final preferences = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
      final store = AudiusCanvasFavoritesStore(
        open: browser.openMusicSourceStorage,
      );
      final calls = <Uri>[];
      final client = MockClient((request) async {
        final url = request.url;
        calls.add(url);
        final query = url.queryParameters['query'];
        final offset = url.queryParameters['offset'];
        final data = switch (url.path) {
          '/v1/playlists/trending' => [
            _album('default', 'Default canvas album'),
          ],
          '/v1/search/full' => {
            'albums': [
              if (query == 'moon')
                _album('moon-album', 'Moon album')
              else if (offset == '20')
                _album('second-page', 'Second page album')
              else
                for (var i = 0; i < 20; i++) _album('album-$i', 'Album $i'),
            ],
          },
          '/v1/tracks/search' => <Object>[
            {'id': 'moon-track', 'title': 'Moon track'},
          ],
          '/v1/users/search' => <Object>[
            {'id': 'moon-artist', 'name': 'Moon artist'},
          ],
          '/v1/users/moon-artist/tracks' => <Object>[
            {'id': 'artist-track', 'title': 'Artist track'},
          ],
          _ => fail('Unexpected request $url'),
        };
        return http.Response(
          jsonEncode({'data': data}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);
      MusicSourceController create() => MusicSourceController(
        createAudius: () =>
            AudiusMusicProvider(sdk: AudiusSdk(httpClient: client)),
        audiusCanvasStore: store,
      );
      final sources = create();
      addTearDown(sources.dispose);
      await tester.runAsync(sources.selectAudius);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: AudiusAccountTab(sources: sources)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Album 0'), findsOneWidget);
      final next = find.byTooltip('Next page');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('Second page album'), findsOneWidget);
      expect(calls.last.queryParameters['offset'], '20');
      expect(calls.last.queryParameters['sort_method'], 'recent');

      await tester.enterText(find.byType(TextField), 'moon');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final favorite = find.byTooltip('Favorite on canvas');
      expect(find.text('Moon album'), findsOneWidget);
      await tester.ensureVisible(favorite);
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      expect(sources.catalog.value!.first.title, 'Moon album');

      await tester.tap(find.text('Tracks'));
      await tester.pumpAndSettle();
      expect(calls.last.queryParameters['query'], 'moon');
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      expect(sources.catalog.value!.first.tracks!.single.title, 'Moon track');

      await tester.tap(find.text('Artists'));
      await tester.pumpAndSettle();
      expect(calls.last.queryParameters['query'], 'moon');
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      expect(sources.catalog.value!.first.title, 'Moon artist');
      await tester.tap(find.text('Moon artist'));
      await tester.pumpAndSettle();
      expect(find.text('Artist track'), findsOneWidget);

      final reopened = create();
      addTearDown(reopened.dispose);
      await tester.runAsync(reopened.selectAudius);
      expect(reopened.catalog.value!.map((item) => item.title), [
        'Moon artist',
        'Moon track',
        'Moon album',
        'Default canvas album',
      ]);
      final album = reopened.audiusCanvasFavorites.value.last;
      await tester.runAsync(() => reopened.toggleAudiusCanvasFavorite(album));
      expect(reopened.catalog.value!.map((item) => item.title), [
        'Moon artist',
        'Moon track',
        'Default canvas album',
      ]);
    },
  );
}
