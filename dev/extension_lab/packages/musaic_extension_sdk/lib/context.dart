import 'dart:convert';
import 'package:musaic_extension_api/playlist.dart';
import 'package:musaic_extension_api/music.dart';
import 'src/bridge.dart' as bridge;
import 'package:musaic_extension_api/storage.dart';

abstract interface class MusicSourceExtension {
  Future<void> initialize(ExtensionContext context);
  Future<void> dispose();
}

class NetworkResponse {
  const NetworkResponse(this.status, this.body);
  final int status;
  final String body;
}

class ExtensionContext {
  const ExtensionContext();
  MusicSourcePlaylist get playlist => const _Playlist();

  @Deprecated('Use playlist instead.')
  MusicSourcePlaylist get canvas => playlist;
  MusicSourceStorage get storage => const _LocalStorage(false);
  MusicSourceStorage get accountStorage => const _LocalStorage(true);
  Future<String> getPlatformInfo() => bridge.hostCall('platform', '');
  Future<void> log(String message) async {
    await bridge.hostCall('log', message);
  }

  Future<bool> isSignedIn() async =>
      (await bridge.hostCall('accountStatus', '')) == 'true';

  Future<NetworkResponse> requestAuthenticated(String method, String url) =>
      _request('accountRequest', method, url);
  Future<NetworkResponse> request(String method, String url) =>
      _request('network', method, url);
  Future<NetworkResponse> _request(
    String operation,
    String method,
    String url,
  ) async {
    final data = jsonDecode(
      await bridge.hostCall(operation, jsonEncode([method, url])),
    );
    return NetworkResponse(data['status'] as int, data['body'] as String);
  }
}

class _LocalStorage implements MusicSourceStorage {
  const _LocalStorage(this.account);
  final bool account;
  @override
  Future<Object?> read(String key) async => jsonDecode(
    await bridge.hostCall('storageRead', jsonEncode([account, key])),
  );
  @override
  Future<void> write(String key, Object? value) async {
    await bridge.hostCall('storageWrite', jsonEncode([account, key, value]));
  }

  @override
  Future<void> remove(String key) async {
    await bridge.hostCall('storageRemove', jsonEncode([account, key]));
  }

  @override
  Future<List<String>> keys() async => List<String>.from(
    jsonDecode(await bridge.hostCall('storageKeys', jsonEncode([account])))
        as List,
  );
}

// Keep the original wire operations compatible with existing hosts and packages.
class _Playlist implements MusicSourcePlaylist {
  const _Playlist();
  @override
  Future<void> publish(
    PlaylistItem item, {
    String? artworkUrl,
    String? artworkBase64,
  }) async {
    await bridge.hostCall(
      'canvasPublish',
      jsonEncode({
        ...item.toWire(),
        'artworkUrl': artworkUrl,
        'artworkBase64': artworkBase64,
      }),
    );
  }

  @override
  Future<void> remove(ResourceId ref) async {
    await bridge.hostCall('canvasRemove', jsonEncode(ref.toWire()));
  }
}
