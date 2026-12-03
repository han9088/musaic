import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'contracts.dart';

extension CatalogCalls on ExtensionInstance {
  Future<Page<Album>> queryAlbums(CatalogQuery query) => _page(
    query,
    MusicCapability.albums,
    MusicResourceKind.album,
    'queryAlbums',
    (ref, row) => Album(ref, _title(row), extra: _extra(row)),
  );
  Future<Page<Artist>> queryArtists(CatalogQuery query) => _page(
    query,
    MusicCapability.artists,
    MusicResourceKind.artist,
    'queryArtists',
    (ref, row) => Artist(ref, _title(row), extra: _extra(row)),
  );
  Future<Page<Playlist>> queryPlaylists(CatalogQuery query) => _page(
    query,
    MusicCapability.playlists,
    MusicResourceKind.playlist,
    'queryPlaylists',
    (ref, row) => Playlist(ref, _title(row), extra: _extra(row)),
  );
  Future<Page<Track>> queryTracks(CatalogQuery query) => _page(
    query,
    MusicCapability.tracks,
    MusicResourceKind.track,
    'queryTracks',
    (ref, row) => Track(
      ref,
      _title(row),
      extra: _extra(row),
      album: row['album'] == null
          ? null
          : ResourceId.fromWire(
              config.id,
              MusicResourceKind.album,
              row['album'],
            ),
    ),
  );
  Future<Page<ArtworkReference>> queryArtwork(CatalogQuery query) => _page(
    query,
    MusicCapability.artwork,
    MusicResourceKind.artwork,
    'queryArtwork',
    (ref, row) => ArtworkReference(ref, _https(row['url'])),
  );

  Future<Page<T>> _page<T>(
    CatalogQuery query,
    MusicCapability cap,
    MusicResourceKind kind,
    String method,
    T Function(ResourceId, Map) decode,
  ) async {
    if (!config.capabilities.contains(cap))
      throw UnsupportedError('Unavailable: ${cap.name}');
    final payload = query.toWire();
    CatalogQuery.fromWire(config.id, kind, payload);
    final data = await invoke(method, payload);
    if (data is! Map || data['version'] != 1 || data['items'] is! List)
      throw const FormatException('Invalid catalog page');
    final rows = data['items'] as List;
    final cursor = data['nextCursor'];
    if (rows.length > query.limit ||
        cursor != null &&
            (cursor is! String || cursor.isEmpty || cursor.length > 2048) ||
        query.item != null && (rows.length > 1 || cursor != null))
      throw const FormatException('Invalid catalog pagination');
    final items = <T>[];
    for (final row in rows) {
      final ref = ResourceId.fromWire(config.id, kind, row);
      if (query.item != null && ref.id != query.item!.id)
        throw const FormatException('Unexpected catalog item');
      items.add(decode(ref, row as Map));
    }
    return Page(List.unmodifiable(items), nextCursor: cursor as String?);
  }

  Future<ExtensionUser> currentUser() async {
    if (config.account == null) throw UnsupportedError('Account unavailable');
    final data = await invoke('currentUser');
    if (data is! Map ||
        data['version'] != 1 ||
        data['id'] is! String ||
        (data['id'] as String).isEmpty ||
        data['name'] is! String)
      throw const FormatException('Invalid account profile');
    return ExtensionUser(
      data['id'] as String,
      data['name'] as String,
      avatarUrl: data['avatarUrl'] == null ? null : _https(data['avatarUrl']),
    );
  }
}

String _title(Map row) {
  final title = row['title'];
  if (title is! String) throw const FormatException('Missing catalog title');
  return title;
}

Map<String, Object?> _extra(Map row) =>
    Map<String, Object?>.unmodifiable(row['extra'] as Map? ?? const {});

String _https(Object? value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    throw const FormatException('Invalid artwork URL');
  }
  return value as String;
}
