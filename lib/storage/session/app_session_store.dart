import 'dart:convert';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/music/music_models.dart';

typedef CanvasCheckpoint = ({
  double scale,
  double x,
  double y,
  Offset perspective,
  bool? coverFlow,
  String? focusedAlbum,
});

typedef AppSession = ({
  CanvasCheckpoint? canvas,
  PlaybackCheckpoint? playback,
  String? source,
});

abstract interface class AppSessionStore {
  Future<AppSession?> read();
  Future<void> write(AppSession session);
}

/// The device-local adapter. A future sync adapter must remap or omit local
/// library references, which can contain device-specific file identifiers.
final class LocalAppSessionStore implements AppSessionStore {
  static const _key = 'session.snapshot';
  late final _preferences = SharedPreferencesAsync();

  @override
  Future<AppSession?> read() async {
    try {
      final value = await _preferences.getString(_key);
      return value == null ? null : AppSessionCodec.decode(value);
    } on MissingPluginException {
      return null;
    } catch (error) {
      debugPrint('Could not read app session: ${error.runtimeType}');
      return null;
    }
  }

  @override
  Future<void> write(AppSession session) =>
      _preferences.setString(_key, AppSessionCodec.encode(session));
}

/// The payload contract, independent of the adapter that stores it.
abstract final class AppSessionCodec {
  static const _version = 1;

  static AppSession? decode(String value) {
    final data = jsonDecode(value);
    if (data is! Map<String, dynamic> || data['version'] != _version) {
      return null;
    }
    return (
      canvas: _readCanvas(data['canvas']),
      playback: _readPlayback(data['playback']),
      source: data['source'] is String ? data['source'] as String : null,
    );
  }

  static String encode(AppSession session) => jsonEncode({
    'version': _version,
    'source': ?session.source,
    if (session.canvas case final canvas?)
      'canvas': {
        'scale': canvas.scale,
        'x': canvas.x,
        'y': canvas.y,
        if (canvas.perspective != Offset.zero)
          'perspective': {
            'pitch': canvas.perspective.dx,
            'yaw': canvas.perspective.dy,
          },
        'coverFlow': canvas.coverFlow,
        'focusedAlbum': canvas.focusedAlbum,
      },
    if (session.playback case final playback?)
      'playback': {
        'provider': playback.provider,
        'queue': playback.queue.map(_writeReference).toList(),
        'index': playback.index,
        'track': _writeReference(playback.track),
        'positionMs': playback.position.inMilliseconds,
        'playing': playback.playing,
        if (playback.collection case final collection?)
          'collection': {
            'reference': _writeReference(collection.reference),
            'title': collection.title,
            'artist': collection.artist,
            'tracks': [
              for (final song in collection.tracks ?? const <ProviderSong>[])
                if (song.playable)
                  {
                    'reference': _writeReference(song.reference),
                    'title': song.title,
                    'artist': song.artist,
                    'durationMs': song.duration?.inMilliseconds,
                  },
            ],
          },
      },
  });

  static CanvasCheckpoint? _readCanvas(Object? value) {
    if (value
        case final Map<String, dynamic> data &&
            {'scale': final num scale, 'x': final num x, 'y': final num y}
        when scale.isFinite && x.isFinite && y.isFinite && scale > 0) {
      return (
        scale: scale.toDouble(),
        x: x.toDouble(),
        y: y.toDouble(),
        perspective: switch (data['perspective']) {
          {'pitch': final num pitch, 'yaw': final num yaw}
              when pitch.isFinite && yaw.isFinite =>
            Offset(pitch.toDouble(), yaw.toDouble()),
          _ => Offset.zero,
        },
        coverFlow: data['coverFlow'] is bool ? data['coverFlow'] as bool : null,
        focusedAlbum: data['focusedAlbum'] is String
            ? data['focusedAlbum'] as String
            : null,
      );
    }
    return null;
  }

  static PlaybackCheckpoint? _readPlayback(Object? value) {
    if (value
        case {
          'provider': final String provider,
          'queue': final List<dynamic> songs,
          'index': final int index,
          'track': final Map<String, dynamic> current,
          'positionMs': final int position,
          'playing': final bool playing,
        }
        when position >= 0) {
      final track = _readReference(current);
      final queue = songs.map(_readReference).nonNulls.toList();
      if (track == null ||
          queue.length != songs.length ||
          index < 0 ||
          index >= queue.length ||
          queue[index] != track) {
        return null;
      }
      return (
        provider: provider,
        queue: List.unmodifiable(queue),
        index: index,
        track: track,
        position: Duration(milliseconds: position),
        playing: playing,
        collection: value is Map<String, dynamic>
            ? _readCollection(value['collection'])
            : null,
      );
    }
    return null;
  }

  static ProviderAlbum? _readCollection(Object? value) {
    if (value case {
      'reference': final Map<String, dynamic> reference,
      'title': final String title,
      'tracks': final List<dynamic> tracks,
    }) {
      final album = _readReference(reference);
      if (album == null) return null;
      final songs = tracks.map(_readSong).nonNulls.toList();
      return (
        reference: album,
        title: title,
        artist: value is Map<String, dynamic> && value['artist'] is String
            ? value['artist'] as String
            : null,
        artworkUrl: null,
        trackCount: songs.length,
        tracks: List.unmodifiable(songs),
      );
    }
    return null;
  }

  static ProviderSong? _readSong(Object? value) {
    if (value case {
      'reference': final Map<String, dynamic> reference,
      'title': final String title,
    }) {
      final track = _readReference(reference);
      if (track == null) return null;
      final data = value as Map<String, dynamic>;
      final duration = data['durationMs'];
      return (
        reference: track,
        title: title,
        artist: data['artist'] is String ? data['artist'] as String : null,
        artworkUrl: null,
        duration: duration is int && duration >= 0
            ? Duration(milliseconds: duration)
            : null,
        playable: true,
      );
    }
    return null;
  }

  static Map<String, String> _writeReference(MusicReference reference) => {
    'provider': reference.provider,
    'id': reference.id,
    'kind': reference.kind.name,
    'source': reference.source.name,
    'storefront': ?reference.storefront,
  };

  static MusicReference? _readReference(Object? value) {
    if (value
        case {
          'provider': final String provider,
          'id': final String id,
          'kind': final String kind,
          'source': final String source,
        }
        when provider.isNotEmpty && id.isNotEmpty) {
      final type = MusicKind.values
          .where((item) => item.name == kind)
          .firstOrNull;
      final origin = MusicSource.values
          .where((item) => item.name == source)
          .firstOrNull;
      if (type == null || origin == null) return null;
      final storefront = (value as Map<String, dynamic>)['storefront'];
      return (
        provider: provider,
        id: id,
        kind: type,
        source: origin,
        storefront: storefront is String ? storefront : null,
      );
    }
    return null;
  }
}
