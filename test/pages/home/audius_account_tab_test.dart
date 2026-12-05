import 'dart:convert';

import 'package:audius_sdk/audius_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/bottom_sheet_host.dart';
import 'package:musaic/features/music/account/audius_account_tab.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/pages/home/home_sheet.dart';
import 'package:musaic/services/music/audius_account.dart';
import 'package:musaic/services/music/audius_music_provider.dart';
import 'package:musaic/services/music/music_source_controller.dart';
import 'package:musaic/services/music/music_models.dart';
import 'package:musaic/ui/bottom_sheet/bottom_sheet.dart';
import 'package:musaic/ui/theme/app_theme.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets(
    'Audius account tab is source-bound and changes the canvas only on request',
    (tester) async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      final redirect = Uri.parse('com.deskbtm.musaic.audius://oauth/callback');
      final client = MockClient((request) async {
        final response = switch (request.url.path) {
          '/v1/oauth/token' => {
            'access_token': 'access',
            'refresh_token': 'refresh',
            'expires_in': 3600,
            'refresh_expires_in': 86400,
            'scope': 'read',
          },
          '/v1/oauth/revoke' => <String, Object?>{},
          '/v1/me' => {
            'data': {
              'id': 'listener-id',
              'handle': 'listener',
              'profile_picture': {
                '_150x150': 'https://example.test/avatar.jpg',
              },
            },
          },
          '/v1/playlists/trending' => {
            'data': [
              {'id': 'trending', 'playlist_name': 'Trending', 'is_album': true},
            ],
          },
          '/v1/users/listener-id/library/tracks' => {
            'data': [
              {
                'item': {'id': 'saved-song', 'title': 'My saved song'},
              },
            ],
          },
          '/v1/users/listener-id/library/albums' => {
            'data': [
              {
                'item': {
                  'id': 'saved-album',
                  'playlist_name': 'My saved album',
                  'is_album': true,
                },
              },
            ],
          },
          '/v1/users/listener-id/playlists' => {
            'data': [
              {'id': 'own-list', 'playlist_name': 'My public list'},
              {
                'id': 'private-list',
                'playlist_name': 'Private list',
                'is_private': true,
              },
            ],
          },
          _ => throw StateError('Unexpected URL ${request.url}'),
        };
        return http.Response(jsonEncode(response), 200);
      });
      final store = _MemoryStore();
      var authorizations = 0;
      final account = AudiusAccount(
        oauth: AudiusOAuth(
          clientId: 'fake-client',
          redirectUri: redirect,
          client: client,
        ),
        store: store,
        openBrowser: (url) async {
          authorizations++;
          return redirect.replace(
            queryParameters: {
              'state': url.queryParameters['state'],
              'code': 'one-time-code',
            },
          );
        },
      );
      final sources = MusicSourceController(
        audiusAccount: account,
        createAudius: () =>
            AudiusMusicProvider(sdk: AudiusSdk(httpClient: client)),
      );
      addTearDown(client.close);
      addTearDown(account.dispose);
      addTearDown(sources.dispose);
      final playback = _PlayingTrack();
      addTearDown(playback.dispose);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(420, 950);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(
              sources: sources,
              playback: playback,
              playbackIntroReady: false,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      final host = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
      final control = find.byType(NowPlayingCapsule);
      expect(control, findsOneWidget);
      await tester.drag(control, const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(host.isPresented, isTrue);
      expect(find.byType(TabBar), findsNothing);
      host.topSheetController!.expand();
      await tester.pumpAndSettle();

      await sources.selectAudius();
      await tester.pumpAndSettle();
      final tabs = find.byType(TabBar);
      expect(tester.widget<TabBar>(tabs).tabs, hasLength(2));
      expect(sources.catalog.value!.single.title, 'Trending');
      final accountTab = find.descendant(
        of: tabs,
        matching: find.byType(Image),
      );
      final logo = tester.widget<Image>(accountTab);
      expect(logo.semanticLabel, 'Audius');
      expect(
        (logo.image as AssetImage).assetName,
        'assets/branding/audius_glyph_color.png',
      );
      expect(
        find.descendant(of: tabs, matching: find.text('Audius')),
        findsNothing,
      );
      final pages = find.byType(TabBarView);
      final visibleControl = find.byWidgetPredicate(
        (widget) => widget is NowPlayingCapsule && widget.visible,
      );
      expect(visibleControl, findsNothing);
      await tester.drag(pages, const Offset(-320, 0));
      await tester.pumpAndSettle();
      final connectRow = find.widgetWithText(ListTile, 'Connect Audius');
      final connectPlaceholder = find.descendant(
        of: connectRow,
        matching: find.byIcon(PhosphorIcons.userCircle),
      );
      expect(connectPlaceholder, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(visibleControl, findsOneWidget);
      expect(control, findsOneWidget);
      expect(
        tester.getBottomLeft(visibleControl).dy,
        lessThan(tester.getTopLeft(tabs).dy),
      );
      await tester.tap(
        find.descendant(of: visibleControl, matching: find.byTooltip('Play')),
      );
      await tester.pumpAndSettle();
      expect(playback.playing, isTrue);
      expect(host.isPresented, isTrue);
      await tester.drag(pages, const Offset(320, 0));
      await tester.pumpAndSettle();
      expect(find.text('Connect Audius'), findsNothing);
      expect(visibleControl, findsNothing);
      await tester.tap(accountTab);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Connect Audius'));
      await tester.pumpAndSettle();
      expect(find.text('@listener'), findsOneWidget);
      expect(_audiusAvatar(), findsOneWidget);
      expect(
        (tester.widget<Image>(accountTab).image as AssetImage).assetName,
        'assets/branding/audius_glyph_color.png',
      );
      expect(sources.catalog.value!.single.title, 'Trending');
      final savedSession = store.value;
      expect(savedSession, isNotNull);

      await sources.selectMock();
      await tester.pumpAndSettle();
      expect(tabs, findsNothing);
      expect(visibleControl, findsNothing);
      expect(store.value, savedSession);
      await sources.selectAudius();
      await tester.pumpAndSettle();
      await tester.tap(accountTab);
      await tester.pumpAndSettle();
      expect(find.text('@listener'), findsOneWidget);
      expect(authorizations, 1);
      expect(store.value, savedSession);

      expect(find.text('My saved song'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('My public playlists'));
      await tester.pumpAndSettle();
      expect(find.text('My public list'), findsOneWidget);
      expect(find.text('Private list'), findsNothing);
      await tester.tap(find.text('Favorite albums'));
      await tester.pumpAndSettle();
      expect(find.text('My saved album'), findsOneWidget);
      expect(sources.catalog.value!.single.title, 'Trending');
      await tester.tap(find.text('Show favorite albums on the canvas'));
      await tester.pumpAndSettle();
      expect(sources.catalog.value!.single.title, 'My saved album');
      final provider = sources.provider;
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(sources.provider, same(provider));
      expect(sources.catalog.value!.single.title, 'Trending');
      expect(connectPlaceholder, findsOneWidget);
      expect(_audiusAvatar(), findsNothing);
      expect(store.value, isNull);

      await sources.selectMock();
      await tester.pumpAndSettle();
      expect(tabs, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Audius hearts read the account and share confirmed additions and removals',
    (tester) async {
      final redirect = Uri.parse('com.deskbtm.musaic.audius://oauth/callback');
      final authorizations = <String>[];
      final writes = <String>[];
      final playback = _PlayingTrack();
      const saved = {'id': 'saved-song', 'title': 'Saved song'};
      const other = {'id': 'other-song', 'title': 'Another song'};
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/favorites')) {
          expect(request.headers['authorization'], 'Bearer access-write');
          expect(request.url.queryParameters['user_id'], 'listener');
          writes.add('${request.method} $path');
          return http.Response('{}', 200);
        }
        final query = request.url.queryParametersAll;
        if (path == '/v1/tracks') {
          expect(query['user_id'], ['listener']);
          expect(query['id'], unorderedEquals(['saved-song', 'other-song']));
        }
        final data = switch (path) {
          '/v1/oauth/token' => {
            'access_token': 'access-${authorizations.last}',
            'refresh_token': 'refresh-${authorizations.last}',
            'expires_in': 3600,
            'refresh_expires_in': 86400,
            'scope': authorizations.last,
          },
          '/v1/oauth/revoke' => <String, Object?>{},
          '/v1/me' => {
            'data': {
              'id': 'listener',
              'name': 'Listener',
              'handle': 'listener',
              'profile_picture': {
                '_150x150': 'https://example.test/avatar.jpg',
              },
            },
          },
          '/v1/playlists/trending' => {
            'data': [
              {'id': 'trending', 'playlist_name': 'Trending', 'is_album': true},
            ],
          },
          '/v1/search/full' => {
            'data': {'albums': <Object>[]},
          },
          '/v1/users/listener/library/tracks' => {
            'data': [
              // Model the provider's library taking time to index writes.
              {'item': saved},
            ],
          },
          '/v1/tracks/search' => {
            'data': [saved, other],
          },
          '/v1/tracks' => {
            'data': [
              {...saved, 'has_current_user_saved': true},
              {...other, 'has_current_user_saved': false},
            ],
          },
          _ => fail('Unexpected request ${request.url}'),
        };
        return http.Response(jsonEncode(data), 200);
      });
      final account = AudiusAccount(
        oauth: AudiusOAuth(
          clientId: 'fake-client',
          redirectUri: redirect,
          client: client,
        ),
        store: _MemoryStore(),
        openBrowser: (url) async {
          authorizations.add(url.queryParameters['scope']!);
          return redirect.replace(
            queryParameters: {
              'state': url.queryParameters['state'],
              'code': 'one-time-code',
            },
          );
        },
      );
      final sources = MusicSourceController(
        audiusAccount: account,
        createAudius: () =>
            AudiusMusicProvider(sdk: AudiusSdk(httpClient: client)),
      );
      addTearDown(client.close);
      addTearDown(account.dispose);
      addTearDown(sources.dispose);
      addTearDown(playback.dispose);
      await tester.binding.setSurfaceSize(const Size(330, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        await sources.selectAudius();
        await account.connect();
      });
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildSettingsContentTheme(ThemeData.dark()),
          home: Scaffold(
            body: AudiusAccountTab(sources: sources, playback: playback),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('@listener'), findsOneWidget);
      expect(_audiusAvatar(), findsOneWidget);
      final remove = find.byTooltip('Remove track from favorites');
      expect(find.text(playback.currentTitle), findsNothing);
      expect(remove, findsOneWidget);
      expect(find.text('Saved song'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(writes, ['DELETE /v1/tracks/saved-song/favorites']);
      expect(authorizations, ['read', 'write']);
      expect(find.text('Saved song'), findsNothing);

      final catalog = find.text('Audius catalog');
      final library = find.text('My Audius');
      await tester.tap(catalog);
      await tester.pumpAndSettle();
      expect(find.text('Favorite tracks'), findsNothing);
      await tester.tap(find.text('Tracks'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Another');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final addOther = find.descendant(
        of: find.ancestor(
          of: find.text('Another song'),
          matching: find.byType(ListTile),
        ),
        matching: find.byTooltip('Favorite track'),
      );
      await tester.ensureVisible(addOther);
      await tester.tap(addOther);
      await tester.pumpAndSettle();
      expect(writes.last, 'POST /v1/tracks/other-song/favorites');
      expect(find.text('Another song'), findsOneWidget);
      expect(remove, findsOneWidget);

      await tester.tap(library);
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Another song'), findsOneWidget);
      expect(remove, findsOneWidget);

      await tester.tap(catalog);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Another',
      );
      expect(find.text('Favorite tracks'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

class _MemoryStore implements AudiusSessionStore {
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String session) async => value = session;

  @override
  Future<void> clear() async => value = null;
}

class _PlayingTrack extends AlbumPlayback {
  @override
  MusicReference get currentTrack => (
    provider: AudiusMusicProvider.providerId,
    kind: MusicKind.song,
    id: 'playing-song',
    source: MusicSource.catalog,
    storefront: null,
  );

  @override
  String get currentTitle => 'Current playback';

  @override
  void toggleCurrent() {
    playing = !playing;
    notifyListeners();
  }
}

Finder _audiusAvatar() => find.byWidgetPredicate(
  (widget) =>
      widget is Image &&
      widget.image is ResizeImage &&
      ((widget.image as ResizeImage).imageProvider as NetworkImage).url ==
          'https://example.test/avatar.jpg',
);
