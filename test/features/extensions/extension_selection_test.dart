@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/extensions/extension_lab_settings.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/features/music/presentation/music_source_picker.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/services/extensions/extension_library.dart';
import 'package:musaic/services/music/music_source_controller.dart';
import 'package:musaic/services/music/music_provider.dart';
import 'package:musaic/storage/extensions/extension_files.dart';
import 'package:musaic/storage/extensions/installed_extension.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _SourceFiles extends Fake implements ExtensionFiles {
  final entries = <InstalledExtension>[];
  final audiusIcon = File(
    'dev/extension_lab/examples/audius_extension/icon.png',
  ).readAsBytesSync();
  @override
  Future<List<InstalledExtension>> load() async => entries;
  @override
  Future<InstalledExtension> install(String name, String path) async {
    final entry = name == 'apple.musaic'
        ? (
            id: 'apple_music',
            name: 'Apple Music',
            version: '1.0.0',
            iconBytes: null,
          )
        : (
            id: 'audius',
            name: 'Audius',
            version: '1.0.0',
            iconBytes: audiusIcon,
          );
    entries.add(entry);
    return entry;
  }
}

class _PlayingSource extends Fake implements RestorableMusicQueue {
  static const track = (
    provider: 'local',
    id: 'one',
    kind: MusicKind.song,
    source: MusicSource.library,
    storefront: null,
  );
  final events = StreamController<MusicPlayback>.broadcast(sync: true);
  int scans = 0;
  @override
  String get id => 'local';
  @override
  List<MusicReference> get sessionQueue => const [track];
  @override
  int get sessionIndex => 0;
  @override
  Stream<MusicPlayback> get playback => events.stream;
  @override
  Future<void> initialize() async {}
  @override
  Future<MusicAccess> authorizationStatus() async => MusicAccess.authorized;
  @override
  Future<MusicPage<ProviderAlbum>> libraryAlbums({
    int limit = 25,
    String? cursor,
  }) async {
    scans++;
    return (items: <ProviderAlbum>[], nextCursor: null);
  }

  @override
  Future<void> dispose() => events.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    GoogleFonts.inter(fontWeight: FontWeight.w800);
    await GoogleFonts.pendingFonts();
  });
  testWidgets(
    'same-name Apple Music and Audius plugins coexist with built-ins without a playback transition',
    (tester) async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      final library = ExtensionLibrary(files: _SourceFiles());
      final sources = MusicSourceController(
        extensions: library,
        createAudius: () =>
            throw StateError('Unexpected built-in Audius request'),
      );
      addTearDown(sources.dispose);
      var transitions = 0;
      Widget app(Widget child) => MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: ListView(children: [child])),
      );
      final settings = ExtensionLabSettings(library: library);
      final picker = MusicSourcePicker(
        sources: sources,
        onSourceSelection: (action) async {
          transitions++;
          await action();
        },
      );
      final toggle = find.byKey(const ValueKey('extension-lab-switch'));
      final extension = find.byKey(
        const ValueKey('music-source-extension-audius'),
      );
      final builtIn = find.byKey(const ValueKey('music-source-audius'));
      final demo = find.byKey(const ValueKey('music-source-mock'));
      bool selected(Finder row) => tester.widget<ListTile>(row).selected;
      await tester.pumpWidget(app(settings));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(find.byKey(const ValueKey('extension-lab-import')), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('extension-lab-import')),
        findsOneWidget,
      );
      await library.install('audius.musaic', 'sample');
      await library.install('apple.musaic', 'sample');
      await tester.pump();
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Audius'),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(app(picker));
      await tester.pumpAndSettle();
      final apple = find.byKey(
        const ValueKey('music-source-extension-apple_music'),
      );
      final builtinApple = find.byKey(
        const ValueKey('music-source-apple-music'),
      );
      expect(
        find.descendant(of: extension, matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: apple,
          matching: find.byIcon(PhosphorIcons.puzzlePiece),
        ),
        findsOneWidget,
      );
      expect(find.text('Apple Music'), findsNWidgets(2));
      expect(find.text('Audius'), findsNWidgets(2));
      await tester.ensureVisible(apple);
      await tester.tap(apple);
      await tester.pumpAndSettle();
      expect(selected(apple), isTrue);
      expect(selected(builtinApple), isFalse);
      expect(library.selectedId.peek(), 'apple_music');
      await tester.ensureVisible(demo);
      await tester.tap(demo);
      await tester.pumpAndSettle();
      expect(selected(demo), isTrue);
      expect(selected(extension), isFalse);
      expect(selected(builtIn), isFalse);
      await tester.ensureVisible(extension);
      await tester.tap(extension);
      await tester.pumpAndSettle();
      expect(selected(extension), isTrue);
      expect(selected(demo), isFalse);
      expect(selected(builtIn), isFalse);
      await tester.ensureVisible(demo);
      await tester.tap(demo);
      await tester.pumpAndSettle();
      expect(selected(demo), isTrue);
      expect(selected(extension), isFalse);
      await tester.tap(extension);
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(settings));
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(picker));
      await tester.pumpAndSettle();
      expect(extension, findsNothing);
      expect(selected(demo), isTrue);
      expect(transitions, 0);
      expect(sources.provider, isNull);
      expect(sources.catalog.peek(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'a playing local queue keeps its provider, track and position across extension selection',
    (tester) async {
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      final local = _PlayingSource();
      final library = ExtensionLibrary(files: _SourceFiles());
      final sources = MusicSourceController(
        extensions: library,
        createLocal: () => local,
      );
      addTearDown(sources.dispose);
      await sources.selectLocal();
      final originalCatalog = sources.catalog.peek();
      final playback = AlbumPlayback()..bind(sources.provider, originalCatalog);
      addTearDown(playback.dispose);
      local.events.add((
        status: MusicPlaybackStatus.playing,
        currentItem: _PlayingSource.track,
        position: const Duration(seconds: 23),
        duration: const Duration(minutes: 3),
        isPlaying: true,
        isBuffering: false,
        error: null,
      ));
      final checkpoint = playback.checkpoint;
      expect(checkpoint?.playing, isTrue);
      await library.setEnabled(true);
      await library.install('Audius.musaic', 'sample');
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ListView(
              children: [
                MusicSourcePicker(
                  sources: sources,
                  onSourceSelection: (_) =>
                      fail('Unexpected playback transition'),
                ),
              ],
            ),
          ),
        ),
      );
      final extension = find.byKey(
        const ValueKey('music-source-extension-audius'),
      );
      final builtin = find.byKey(const ValueKey('music-source-local'));
      for (final row in [extension, builtin, extension]) {
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(tester.widget<ListTile>(row).selected, isTrue);
        expect(sources.provider, same(local));
        expect(sources.catalog.peek(), same(originalCatalog));
        expect(playback.checkpoint, checkpoint);
        expect(local.scans, 1);
      }
      await library.setEnabled(false);
      expect(playback.checkpoint, checkpoint);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
