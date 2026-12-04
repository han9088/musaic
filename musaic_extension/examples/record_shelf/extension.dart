import 'dart:convert';
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

class RecordShelf
    implements
        MusicSourceExtension,
        AlbumsCapability,
        ArtistsCapability,
        PlaylistsCapability,
        TracksCapability,
        ArtworkCapability,
        AccountCapability {
  late ExtensionContext _context;
  @override
  Future<void> initialize(ExtensionContext context) async {
    _context = context;
  }

  @override
  Future<void> dispose() async {}
  ResourceId _id(MusicResourceKind kind, String value) =>
      ResourceId('record_shelf', kind, value);

  Future<Map> _get(String path) async {
    final reply = await _context.requestAuthenticated(
      'GET',
      'https://records.example.org/v1/$path',
    );
    if (reply.status != 200) throw StateError('Record Shelf request failed');
    return jsonDecode(reply.body) as Map;
  }

  Future<Map> _list(String type, CatalogQuery query) async {
    var queryString =
        'limit=${query.limit}&q=${Uri.encodeQueryComponent(query.text)}';
    final item = query.item;
    if (item != null) queryString += '&id=${Uri.encodeQueryComponent(item.id)}';
    final parent = query.parent;
    if (parent != null)
      queryString +=
          '&parent_type=${parent.kind.name}&parent_id=${Uri.encodeQueryComponent(parent.id)}';
    final cursor = query.cursor;
    if (cursor != null)
      queryString += '&cursor=${Uri.encodeQueryComponent(cursor)}';
    return _get('$type?$queryString');
  }

  @override
  Future<ExtensionUser> currentUser() async {
    final data = await _get('me');
    return ExtensionUser(data['uid'] as String, data['display_name'] as String);
  }

  @override
  Future<Page<Album>> queryAlbums(CatalogQuery query) async {
    final data = await _list('albums', query);
    final items = <Album>[];
    for (final row in data['results'] as List) {
      items.add(
        Album(
          _id(MusicResourceKind.album, row['key'] as String),
          row['label'] as String,
        ),
      );
    }
    return Page<Album>(items, nextCursor: data['next'] as String?);
  }

  @override
  Future<Page<Artist>> queryArtists(CatalogQuery query) async {
    final data = await _list('artists', query);
    final items = <Artist>[];
    for (final row in data['results'] as List) {
      items.add(
        Artist(
          _id(MusicResourceKind.artist, row['key'] as String),
          row['label'] as String,
        ),
      );
    }
    return Page<Artist>(items, nextCursor: data['next'] as String?);
  }

  @override
  Future<Page<Playlist>> queryPlaylists(CatalogQuery query) async {
    final data = await _list('playlists', query);
    final items = <Playlist>[];
    for (final row in data['results'] as List) {
      items.add(
        Playlist(
          _id(MusicResourceKind.playlist, row['key'] as String),
          row['label'] as String,
        ),
      );
    }
    return Page<Playlist>(items, nextCursor: data['next'] as String?);
  }

  @override
  Future<Page<Track>> queryTracks(CatalogQuery query) async {
    final data = await _list('tracks', query);
    final items = <Track>[];
    for (final row in data['results'] as List) {
      items.add(
        Track(
          _id(MusicResourceKind.track, row['key'] as String),
          row['label'] as String,
          album: row['album_id'] == null
              ? null
              : _id(MusicResourceKind.album, row['album_id'] as String),
        ),
      );
    }
    return Page<Track>(items, nextCursor: data['next'] as String?);
  }

  @override
  Future<Page<ArtworkReference>> queryArtwork(CatalogQuery query) async {
    final data = await _list('artwork', query);
    final items = <ArtworkReference>[];
    for (final row in data['results'] as List) {
      items.add(
        ArtworkReference(
          _id(MusicResourceKind.artwork, row['key'] as String),
          row['image_url'] as String,
        ),
      );
    }
    return Page<ArtworkReference>(items, nextCursor: data['next'] as String?);
  }
}
