import 'dart:ui' as ui;

import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
import 'package:musaic_extension_runtime_flutter_eval/musaic_extension_runtime_flutter_eval.dart';

import '../../storage/extensions/extension_session_store.dart';
import '../../storage/music/music_source_storage.dart';
import 'extension_library.dart';
import 'extension_cookie_login.dart';

class ExtensionSession {
  ExtensionSession._(this.runtime, this.host, this.instance);
  final ExtensionRuntime runtime;
  final ExtensionHost host;
  final ExtensionInstance instance;
  ExtensionAccount? get account => host.account;
  late final List<MusicCapability> collections = List.unmodifiable(
    instance.config.capabilities.where(_catalog.contains),
  );
  static const _catalog = {
    MusicCapability.albums,
    MusicCapability.artists,
    MusicCapability.playlists,
    MusicCapability.tracks,
    MusicCapability.artwork,
  };
  static Future<ExtensionSession> open(
    ExtensionLibrary library,
    String id, {
    OpenAuthorization? openBrowser,
    CookieLogin cookieLogin = openExtensionCookieLogin,
    ExtensionSessionStore store = const SecureExtensionSessions(),
    AccountTransport? accountTransport,
  }) async {
    final revision = library.revisionOf(id);
    bool available() =>
        library.enabled.peek() &&
        revision == library.revisionOf(id) &&
        library.installed.peek().any((e) => e.id == id);
    if (!available()) throw StateError('Source unavailable');
    final artifact = await library.files.readInstalled(id);
    if (!available()) throw StateError('Source changed');
    final config = artifact.config.account;
    final account = config == null
        ? null
        : await ExtensionAccount.open(
            id,
            config,
            store,
            openBrowser ??
                (auth, callback) async => Uri.parse(
                  await FlutterWebAuth2.authenticate(
                    url: auth.toString(),
                    callbackUrlScheme: callback.scheme,
                  ),
                ),
            transport: accountTransport,
            cookieLogin: cookieLogin,
          );
    final runtime = FlutterEvalRuntime(timeout: const Duration(seconds: 30));
    final canvas = library.canvases.forSource(
      MusicSourceStorageScope.extension(id),
    );
    late final ExtensionHost host;
    void checkSession() {
      if (host.isClosed || !available()) throw StateError('Source changed');
    }

    host = ExtensionHost(
      artifact,
      logger: (_, _) {},
      openStorage: openMusicSourceStorage,
      publishCanvas: (item, image) async {
        if (image != null) {
          final buffer = await ui.ImmutableBuffer.fromUint8List(image);
          try {
            final descriptor = await ui.ImageDescriptor.encoded(buffer);
            descriptor.dispose();
          } finally {
            buffer.dispose();
          }
        }
        await canvas.publishWithArtwork(
          item,
          image,
          checkSession: checkSession,
        );
      },
      removeCanvas: (ref) => canvas.remove(ref, checkSession: checkSession),
      account: account,
      accountTransport: accountTransport,
    );
    try {
      if (!available()) throw StateError('Source changed');
      await runtime.initialize();
      final instance = await runtime.load(artifact, host);
      if (!available()) throw StateError('Source changed');
      return ExtensionSession._(runtime, host, instance);
    } catch (_) {
      host.close();
      await runtime.dispose();
      rethrow;
    }
  }

  Future<ExtensionUser> currentUser() async {
    final login = account!;
    final revision = login.revision;
    final user = await instance.currentUser();
    if (login.revision != revision || !login.signedIn) {
      throw StateError('Account changed');
    }
    if (login.userId != user.id) await login.bindUser(user.id, revision);
    return user;
  }

  Future<Page<CatalogItem>> query(MusicCapability cap, CatalogQuery query) =>
      switch (cap) {
        MusicCapability.albums => instance.queryAlbums(query),
        MusicCapability.artists => instance.queryArtists(query),
        MusicCapability.playlists => instance.queryPlaylists(query),
        MusicCapability.tracks => instance.queryTracks(query),
        MusicCapability.artwork => instance.queryArtwork(query),
        _ => throw UnsupportedError('Unsupported catalog'),
      };

  Future<void> close() {
    host.close();
    return runtime.dispose();
  }
}
