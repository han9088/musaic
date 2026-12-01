import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../services/music/music_models.dart';

final class AudiusCanvasFavoritesStore {
  static const _key = 'audius.canvas_favorites.v1';
  late final _preferences = SharedPreferencesAsync();

  Future<List<ProviderAlbum>> read() async {
    final value = await _preferences.getString(_key);
    if (value == null) return const [];
    final items = jsonDecode(value);
    if (items is! List) return const [];
    return List.unmodifiable(items.map(_entry).nonNulls);
  }

  Future<void> write(List<ProviderAlbum> entries) => _preferences.setString(
    _key,
    jsonEncode([
      for (final entry in entries)
        {
          'id': entry.reference.id,
          'kind': entry.reference.kind.name,
          'title': entry.title,
          'artist': entry.artist,
          'artwork': entry.artworkUrl,
          'count': entry.trackCount,
          if (entry.tracks?.firstOrNull case final song?
              when entry.reference.kind == MusicKind.song)
            'song': {
              'playable': song.playable,
              'duration': song.duration?.inMilliseconds,
            },
        },
    ]),
  );

  ProviderAlbum? _entry(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    if (value case {
      'id': final String id,
      'kind': final String name,
      'title': final String title,
    }) {
      final kind = switch (name) {
        'album' => MusicKind.album,
        'song' => MusicKind.song,
        'artist' => MusicKind.artist,
        _ => null,
      };
      if (kind == null || id.isEmpty) return null;
      final MusicReference reference = (
        provider: 'audius',
        id: id,
        kind: kind,
        source: MusicSource.catalog,
        storefront: null,
      );
      final artist = value['artist'] is String
          ? value['artist'] as String
          : null;
      final artwork = value['artwork'] is String
          ? value['artwork'] as String
          : null;
      final song = value['song'];
      final duration = song is Map ? song['duration'] : null;
      return (
        reference: reference,
        title: title,
        artist: artist,
        artworkUrl: artwork,
        trackCount: value['count'] is int ? value['count'] as int : null,
        tracks: kind == MusicKind.song
            ? [
                (
                  reference: reference,
                  title: title,
                  artist: artist,
                  artworkUrl: artwork,
                  duration: duration is int
                      ? Duration(milliseconds: duration)
                      : null,
                  playable: song is Map && song['playable'] == true,
                ),
              ]
            : null,
      );
    }
    return null;
  }
}
