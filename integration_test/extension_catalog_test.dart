import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/extensions/extension_details_io.dart';
import 'package:musaic/features/extensions/extension_lab_settings.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/services/extensions/extension_library.dart';
import 'package:musaic/services/extensions/extension_session.dart';
import 'package:musaic/services/extensions/extension_cookie_login.dart';
import 'package:musaic/storage/extensions/extension_files_io.dart';
import 'package:musaic/storage/extensions/extension_session_store.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic/storage/music/music_source_storage.dart';
import 'package:musaic/storage/music/music_source_canvas.dart';
import 'package:musaic/features/artwork/source/artwork_resolver.dart';
import 'package:musaic_extension_api/music.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Uses the device keychain under a unique namespace, preserving personal sessions.
class _TestKeychain implements ExtensionSessionStore {
  final prefix = 'test.${DateTime.now().microsecondsSinceEpoch}.';
  final storage = const SecureExtensionSessions();
  final keys = <String>{};
  @override
  Future<String?> read(String key) => storage.read('$prefix$key');
  @override
  Future<void> write(String key, String? value) {
    keys.add(key);
    return storage.write('$prefix$key', value);
  }

  Future<void> clear() async {
    for (final key in keys) {
      await storage.write('$prefix$key', null);
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Laboratory imports and browses an authenticated third-party catalog',
    (tester) async {
      final fixtureName = 'shelf-${DateTime.now().microsecondsSinceEpoch}.json';
      final settingsFile = File.fromUri(
        Directory.systemTemp.uri.resolve(fixtureName),
      );
      debugPrint('Record Shelf fixture: $fixtureName');
      final deadline = DateTime.now().add(const Duration(seconds: 40));
      while (!await settingsFile.exists() &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!await settingsFile.exists()) {
        throw StateError(
          'Start this test with dev/extension_lab/tool/test_catalog_simulator.py',
        );
      }
      final settings = jsonDecode(await settingsFile.readAsString()) as Map;
      await settingsFile.delete();
      final cookieMode = settings['cookie'] as bool;
      final systemBrowser = settings['browser'] as bool;
      final port = settings['port'] as int;
      final password = settings['password'] as String;
      final fixture = settings['package'] as String;
      final previous = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
      final dir = await Directory.systemTemp.createTemp('musaic-shelf-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File.fromUri(dir.uri.resolve('source.musaic'));
      await file.writeAsBytes(gzip.decode(base64Decode(fixture)));
      final library = ExtensionLibrary(
        files: ExtensionFiles(supportDirectory: () async => dir),
      );
      final keychain = _TestKeychain();
      addTearDown(keychain.clear);
      final proxyPort = settings['proxy'] as int;
      final client = cookieMode
          ? (HttpClient(
              context: SecurityContext()
                ..setTrustedCertificatesBytes(
                  utf8.encode(settings['ca'] as String),
                ),
            )..findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort')
          : HttpClient();
      addTearDown(() => client.close(force: true));
      Uri local(Uri uri) => Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: port,
        path: uri.path,
        query: uri.hasQuery ? uri.query : null,
      );
      var privateRequests = 0;
      final capturedCounts = <int>[];
      var capturedLoginOnly = false;
      Future<NetworkReply> exchange(
        String method,
        Uri uri,
        Map<String, String> headers,
        String? body,
        void Function() recheck,
      ) async {
        if (uri.origin !=
            (cookieMode
                ? 'https://api.records.example.org'
                : 'https://records.example.org')) {
          throw StateError('Unexpected Record Shelf origin');
        }
        if (cookieMode) privateRequests++;
        final req = await client.openUrl(method, cookieMode ? uri : local(uri));
        req.followRedirects = false;
        headers.forEach((key, value) => req.headers.set(key, value));
        if (body != null) {
          final data = utf8.encode(body);
          req.contentLength = data.length;
          req.add(data);
        }
        recheck();
        final res = await req.close();
        debugPrint(
          'Record Shelf test: $method ${uri.path} -> ${res.statusCode}',
        );
        return NetworkReply(
          res.statusCode,
          await utf8.decoder.bind(res).join(),
          location: res.headers.value('location'),
          setCookies: res.headers[HttpHeaders.setCookieHeader] ?? const [],
        );
      }

      Future<Uri> authorize(Uri uri, Uri redirect) async {
        if (systemBrowser) {
          return Uri.parse(
            await FlutterWebAuth2.authenticate(
              url: local(uri).toString(),
              callbackUrlScheme: redirect.scheme,
            ),
          );
        }
        final login = await exchange('GET', uri, {}, null, () {});
        final form = RegExp('name="form" value="([^"]+)"')
            .firstMatch(login.body)!
            .group(1);
        final res = await exchange(
          'POST',
          uri.resolve('/authorize'),
          {},
          Uri(queryParameters: {'form': form, 'password': password}).query,
          () {},
        );
        if (res.status != 302) {
          throw StateError('Reference server denied sign-in');
        }
        return Uri.parse(res.location!);
      }

      Future<void> waitFor(Finder finder) async {
        final time = Stopwatch()..start();
        while (finder.evaluate().isEmpty &&
            time.elapsed <
                Duration(seconds: (cookieMode || systemBrowser) ? 240 : 30)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsWidgets);
      }

      Future<void> tap(Finder finder) async {
        await waitFor(finder);
        await tester.ensureVisible(finder.first);
        await waitFor(finder.first.hitTestable());
        await tester.tap(finder.first);
        await tester.pump(const Duration(milliseconds: 300));
      }

      late ExtensionSession session;
      final lab = ExtensionLabSettings(
        library: library,
        openDetails: (ctx, lib, entry) => openExtensionDetails(
          ctx,
          lib,
          entry,
          openSession: (lib, id) async => session = await ExtensionSession.open(
            lib,
            id,
            store: keychain,
            accountTransport: exchange,
            openBrowser: authorize,
            cookieLogin: (id, config) async {
              debugPrint('Record Shelf test: opening isolated WebView');
              try {
                final cookies = await openExtensionCookieLogin(
                  id,
                  config,
                  fixtureProxyPort: proxyPort,
                );
                debugPrint(
                  'Record Shelf test: API matched ${cookies?.length ?? 0} named cookies',
                );
                capturedCounts.add(cookies?.length ?? 0);
                capturedLoginOnly |=
                    cookies?.any(
                      (line) => line.startsWith('shelf_session=login-only;'),
                    ) ??
                    false;
                return cookies;
              } on PlatformException catch (error) {
                debugPrint('Record Shelf WebView: ${error.code}');
                rethrow;
              }
            },
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ListView(children: [lab])),
        ),
      );
      await tap(
        find.byWidgetPredicate(
          (w) =>
              w is SwitchListTile &&
              w.key == const ValueKey('extension-lab-switch') &&
              w.onChanged != null,
        ),
      );
      await waitFor(find.byKey(const ValueKey('extension-lab-import')));
      await library.install('source.musaic', file.path);
      await tester.pump();
      await tap(find.text(cookieMode ? 'Record Shelf Web' : 'Record Shelf'));
      await waitFor(find.byKey(const ValueKey('extension-network-rule-0')));
      await tap(find.byKey(const ValueKey('extension-network-rule-0')));
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('extension-network-rule-0')),
            )
            .value,
        isTrue,
      );
      await tap(find.text('Sign in'));
      await waitFor(find.text('Shelf Listener'));
      final source = MusicSourceStorageScope.extension(
        session.instance.config.id,
      );
      final userStore = openMusicSourceStorage(
        source.account(
          session.account!.userId,
          configuration: session.account!.storageKey,
        ),
      );
      final builtIn = openMusicSourceStorage(
        MusicSourceStorageScope.builtIn(session.instance.config.id),
      );
      final record = {
        'name': 'playlist',
        'tracks': ['intro', 'loose'],
      };
      final dataKey = fixtureName;
      Future<Object?> read(bool personal) async => jsonDecode(
        await session.host.call('storageRead', jsonEncode([personal, dataKey])),
      );
      addTearDown(() async {
        await userStore.remove(dataKey);
        await openMusicSourceStorage(source).remove(dataKey);
      });
      await session.host.call(
        'storageWrite',
        jsonEncode([true, dataKey, record]),
      );
      await session.host.call(
        'storageWrite',
        jsonEncode([
          false,
          dataKey,
          {'sort': 'recent'},
        ]),
      );
      expect(await builtIn.read(dataKey), isNull);
      final ref = ResourceId(
        source.sourceId,
        MusicResourceKind.playlist,
        dataKey,
      );
      final canvas = library.canvases.forSource(source);
      addTearDown(() => canvas.remove(ref));
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGM4qCIFRAwQCgAejgP9o2lYiAAAAABJRU5ErkJggg==',
      );
      await session.host.call(
        'canvasPublish',
        jsonEncode({
          ...ref.toWire(),
          'title': 'Published playlist',
          'artworkBase64': base64Encode(png),
        }),
      );
      final reopened = MusicSourceCanvases().forSource(source);
      await reopened.load();
      final cover = reopened.items.peek()!.singleWhere(
        (row) => row.item.ref.id == dataKey,
      );
      expect(cover.item.title, 'Published playlist');
      final artwork = await const ArtworkResolver().resolve(
        cover.asset,
        directories: null,
      );
      final restoredBytes = (artwork!.image as MemoryImage).bytes;
      expect(restoredBytes, png);
      final codec = await ui.instantiateImageCodec(restoredBytes);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 2);
      expect(frame.image.height, 2);
      frame.image.dispose();
      codec.dispose();
      await session.host.call('canvasRemove', jsonEncode(ref.toWire()));
      expect(
        canvas.items.peek()!.any((row) => row.item.ref.id == dataKey),
        isFalse,
      );
      expect(await read(true), record);
      if (cookieMode) {
        await tap(find.byTooltip('Browse'));
        await waitFor(find.text('My evening shelf'));
        final installed = await library.files.readInstalled(
          'record_shelf_cookie',
        );
        final other = await ExtensionAccount.open(
          'another_shelf',
          installed.config.account!,
          keychain,
          authorize,
        );
        try {
          expect(other.signedIn, isFalse);
        } finally {
          other.close();
        }
      } else {
        await tap(find.byTooltip('Browse'));
        await waitFor(find.text('Dawn Sessions'));
        await tap(find.text('Playlists'));
        await tap(find.byTooltip('Browse'));
        await tap(find.text('My evening shelf'));
        await waitFor(find.text('Home Recording'));
      }
      await tap(find.byTooltip('Back'));
      await tap(find.text(cookieMode ? 'Record Shelf Web' : 'Record Shelf'));
      await waitFor(find.text('Signed in · View profile'));
      expect(await read(true), record);
      expect(await read(false), {'sort': 'recent'});
      if (cookieMode) {
        await tap(find.byKey(const ValueKey('extension-network-rule-0')));
        await tap(find.text('Signed in · View profile'));
        await waitFor(find.text('Shelf Listener'));
        await tap(find.byTooltip('Browse'));
        await waitFor(find.text('My evening shelf'));
      }
      await tap(find.text('Sign out'));
      await waitFor(find.text('Sign in'));
      expect(await read(true), isNull);
      expect(await read(false), {'sort': 'recent'});
      expect(await userStore.read(dataKey), record);
      if (cookieMode) {
        expect(capturedCounts, [1]);
        expect(capturedLoginOnly, isFalse);
      }
      if (settings['matrix'] == true) {
        final before = privateRequests;
        await tap(find.text('Sign in'));
        // Wait until the native form returns and the rejected attempt settles.
        await waitFor(
          find.byWidgetPredicate(
            (widget) =>
                widget is ListTile &&
                widget.title is Text &&
                (widget.title as Text).data == 'Sign in' &&
                widget.onTap != null,
          ),
        );
        expect(capturedCounts, [1, 0]);
        expect(privateRequests, before);
        expect(find.text('Sign out'), findsNothing);
        await tap(find.text('Sign in'));
        await waitFor(find.text('Shelf Listener'));
        await tap(find.byTooltip('Browse'));
        await waitFor(find.text('My evening shelf'));
        expect(capturedCounts, [1, 0, 1]);
        expect(capturedLoginOnly, isFalse);
        await tap(find.text('Sign out'));
        await waitFor(find.text('Sign in'));
      }
      expect(library.selectedId.peek(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
