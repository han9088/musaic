import 'dart:convert';
import 'package:musaic_extension_api/playlist.dart';
import 'package:musaic_extension_api/music.dart';
import 'src/bridge.dart' as bridge;
import 'package:extrt_sdk/context.dart' as core;
export 'package:extrt_sdk/context.dart' show NetworkResponse;

abstract interface class MusicSourceExtension {
  Future<void> initialize(ExtensionContext context);
  Future<void> dispose();
}

class ExtensionContext extends core.ExtensionContext {
  const ExtensionContext();
  MusicSourcePlaylist get playlist => const _Playlist();

  @Deprecated('Use playlist instead.')
  MusicSourcePlaylist get canvas => playlist;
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
