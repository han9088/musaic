import 'dart:convert';
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

class DeezerCatalog
    implements
        MusicSourceExtension,
        AlbumsCapability,
        ArtistsCapability,
        PlaylistsCapability,
        TracksCapability,
        ArtworkCapability {
  late ExtensionContext _context;
  @override
  Future<void> initialize(ExtensionContext context) async {
    _context = context;
  }

  @override
  Future<void> dispose() async {}

  ResourceId _ref(MusicResourceKind kind, Object? id) =>
      ResourceId('deezer_catalog', kind, '$id');
  String _numeric(String id) {
    if (!RegExp(r'^[0-9]{1,20}$').hasMatch(id))
      throw FormatException('Expected a Deezer ID');
    return id;
  }

  Future<Map> _read(String path) async {
    final reply = await _context.request('GET', 'https://api.deezer.com/$path');
    if (reply.status != 200) throw StateError('Deezer unavailable');
    final data = jsonDecode(reply.body) as Map;
    final error = data['error'];
    if (error is Map &&
        error['type'] == 'DataException' &&
        error['code'] == 800) {
      return {};
    }
    if (error != null) throw StateError('Deezer rejected the request');
    return data;
  }

  Future<Map> _rows(String kind, String plural, CatalogQuery query) async {
    final item = query.item, owner = query.parent;
    if (item != null) {
      final result = await _read('$kind/${_numeric(item.id)}');
      return {
        'data': result.isEmpty ? [] : [result],
      };
    }
    final String path;
    if (owner != null) {
      if ((owner.kind == MusicResourceKind.artist && kind == 'album') ||
          ((owner.kind == MusicResourceKind.album ||
                  owner.kind == MusicResourceKind.playlist) &&
              kind == 'track')) {
        path = '${owner.kind.name}/${_numeric(owner.id)}/$plural';
      } else {
        return {'data': []};
      }
    } else if (query.text.isEmpty) {
      path = 'chart/0/$plural';
    } else {
      path = 'search/$kind';
    }
    final key = jsonEncode([path, query.text]);
    var offset = 0;
    if (query.cursor != null) {
      final state = jsonDecode(query.cursor!) as List;
      if (state.length != 2 || state[0] != key || state[1] is! int)
        throw FormatException('Invalid Deezer cursor');
      offset = state[1] as int;
      if (offset < 0) throw FormatException('Invalid offset');
    }
    final data = await _read(
      '$path?limit=${query.limit}&index=$offset&q=${Uri.encodeQueryComponent(query.text)}',
    );
    final rows = data['data'] as List? ?? [];
    final needle = query.text.trim().toLowerCase();
    final matches = <Object?>[];
    for (final row in rows) {
      if (owner == null ||
          needle.isEmpty ||
          (row['title'] as String).toLowerCase().contains(needle)) {
        matches.add(row);
      }
    }
    return {
      'data': matches,
      'cursor': data['next'] == null || rows.isEmpty
          ? null
          : jsonEncode([key, offset + rows.length]),
    };
  }

  @override
  Future<Page<Album>> queryAlbums(CatalogQuery q) async {
    final data = await _rows('album', 'albums', q), items = <Album>[];
    for (final row in data['data'] as List) {
      items.add(
        Album(
          _ref(MusicResourceKind.album, row['id']),
          row['title'] as String,
          extra: {'releaseDate': row['release_date']},
        ),
      );
    }
    return Page<Album>(items, nextCursor: data['cursor'] as String?);
  }

  @override
  Future<Page<Artist>> queryArtists(CatalogQuery q) async {
    final data = await _rows('artist', 'artists', q), items = <Artist>[];
    for (final row in data['data'] as List) {
      items.add(
        Artist(
          _ref(MusicResourceKind.artist, row['id']),
          row['name'] as String,
        ),
      );
    }
    return Page<Artist>(items, nextCursor: data['cursor'] as String?);
  }

  @override
  Future<Page<Playlist>> queryPlaylists(CatalogQuery q) async {
    final data = await _rows('playlist', 'playlists', q), items = <Playlist>[];
    for (final row in data['data'] as List) {
      items.add(
        Playlist(
          _ref(MusicResourceKind.playlist, row['id']),
          row['title'] as String,
        ),
      );
    }
    return Page<Playlist>(items, nextCursor: data['cursor'] as String?);
  }

  @override
  Future<Page<Track>> queryTracks(CatalogQuery q) async {
    final data = await _rows('track', 'tracks', q), items = <Track>[];
    for (final row in data['data'] as List) {
      final album = row['album'];
      items.add(
        Track(
          _ref(MusicResourceKind.track, row['id']),
          row['title'] as String,
          album: album is Map
              ? _ref(MusicResourceKind.album, album['id'])
              : q.parent?.kind == MusicResourceKind.album
              ? q.parent
              : null,
        ),
      );
    }
    return Page<Track>(items, nextCursor: data['cursor'] as String?);
  }

  @override
  Future<Page<ArtworkReference>> queryArtwork(CatalogQuery q) async {
    var owner = q.parent;
    if (q.item != null) {
      final parts = q.item!.id.split(':');
      if (parts.length != 2)
        throw FormatException('Expected type:id for artwork');
      owner = _ref(MusicResourceKind.values.byName(parts.first), parts.last);
    }
    final kind = owner?.kind.name ?? 'album';
    if (kind != 'album' &&
        kind != 'artist' &&
        kind != 'playlist' &&
        kind != 'track')
      return Page<ArtworkReference>([]);
    final data = await _rows(
      kind,
      '${kind}s',
      CatalogQuery(item: owner, text: q.text, cursor: q.cursor, limit: q.limit),
    );
    final items = <ArtworkReference>[];
    for (final row in data['data'] as List) {
      final album = row['album'];
      final url = kind == 'track'
          ? (album is Map ? album['cover_medium'] : null)
          : (kind == 'album' ? row['cover_medium'] : row['picture_medium']);
      if (url is String && url.startsWith('https://')) {
        items.add(
          ArtworkReference(
            _ref(MusicResourceKind.artwork, '$kind:${row['id']}'),
            url,
          ),
        );
      }
    }
    return Page<ArtworkReference>(items, nextCursor: data['cursor'] as String?);
  }
}
