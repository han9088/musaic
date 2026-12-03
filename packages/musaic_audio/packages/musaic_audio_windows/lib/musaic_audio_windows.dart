import 'package:flutter/services.dart';
import 'package:musaic_audio_platform_interface/desktop_playlist.dart';
import 'package:musaic_audio_platform_interface/method_channel_musaic_audio.dart';
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';

const _channelName = 'com.deskbtm.musaic.audio.methods';

/// The Windows implementation of the Musaic audio platform interface.
final class MusaicAudioWindows extends MethodChannelMusaicAudio {
  static void registerWith() {
    MusaicAudioPlatform.instance = MusaicAudioWindows();
  }

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    await const MethodChannel(_channelName)
        .invokeMethod<void>('init', request.toMap());
    return _WindowsAudioPlayer(request.id);
  }
}

final class _WindowsAudioPlayer extends MethodChannelAudioPlayer
    with DesktopPlaylistPlayer {
  _WindowsAudioPlayer(String id)
      : _channel = MethodChannel('$_channelName.$id'),
        super(id);

  final MethodChannel _channel;
  @override
  Stream<PlayerDataMessage> get playerDataMessageStream => const Stream.empty();

  @override
  Future<LoadResponse> loadPlaylist(
      DesktopPlaylist playlist, LoadRequest request) async {
    final response = await _channel.invokeMapMethod<String, dynamic>('load', {
      ..._encode(playlist),
      'initialIndex': request.initialIndex,
      'initialPosition': request.initialPosition?.inMicroseconds,
    });
    return LoadResponse.fromMap(response!);
  }

  @override
  Future<void> updatePlaylist(DesktopPlaylist playlist) =>
      _channel.invokeMethod<void>('setPlaylist', _encode(playlist));

  Map<String, Object?> _encode(DesktopPlaylist playlist) => {
        'items': playlist.items.map(_encodeTrack).toList(),
        'shuffleOrder': playlist.shuffleOrder,
      };

  Map<String, Object?> _encodeTrack(DesktopTrack track) {
    final source = track.source;
    final clip = source is ClippingAudioSourceMessage ? source : null;
    final uriSource = clip?.child ?? source;
    final uri = uriSource is UriAudioSourceMessage ? uriSource : null;
    final address = uri == null ? null : Uri.tryParse(uri.uri);
    return {
      'id': track.id,
      'uri': uri?.uri,
      if (address?.scheme == 'file')
        'filePath': address!.toFilePath(windows: true),
      'adaptive': uri is HlsAudioSourceMessage || uri is DashAudioSourceMessage,
      'start': clip?.start?.inMicroseconds,
      'end': clip?.end?.inMicroseconds,
      'headers': uri?.headers,
    };
  }
}
