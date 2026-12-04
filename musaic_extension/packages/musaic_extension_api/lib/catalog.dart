import 'music.dart';

/// An exact item, the children of a parent, or a text search in one source.
class CatalogQuery {
  const CatalogQuery({
    this.item,
    this.parent,
    this.text = '',
    this.limit = 20,
    this.cursor,
  });
  final ResourceId? item, parent;
  final String text;
  final int limit;
  final String? cursor;
  Map<String, Object?> toWire() => {
    'item': item?.toWire(),
    'parent': parent?.toWire(),
    'text': text,
    'limit': limit,
    'cursor': cursor,
  };

  factory CatalogQuery.fromWire(
    String source,
    MusicResourceKind kind,
    Object? data,
  ) {
    if (data is! Map || data['text'] is! String || data['limit'] is! int) {
      throw const FormatException('Invalid catalog query');
    }
    final page = SearchPageRequest.fromWire({
      'query': data['text'],
      'limit': data['limit'],
      'cursor': data['cursor'],
    });
    final item = data['item'];
    final parent = data['parent'];
    if (item != null &&
        (parent != null || page.query.isNotEmpty || page.cursor != null)) {
      throw const FormatException(
        'Exact item cannot be combined with another filter',
      );
    }
    ResourceId? owner;
    if (parent != null) {
      if (parent is! Map) throw const FormatException('Invalid catalog parent');
      final parentKind = MusicResourceKind.values.byName(
        parent['kind'] as String,
      );
      owner = ResourceId.fromWire(source, parentKind, parent);
    }
    return CatalogQuery(
      item: item == null ? null : ResourceId.fromWire(source, kind, item),
      parent: owner,
      text: page.query,
      limit: page.limit,
      cursor: page.cursor,
    );
  }
}

Map<String, Object?> catalogPageToWire(Page<CatalogItem> page) => {
  'version': 1,
  'items': page.items.map((item) => item.toWire()).toList(),
  'nextCursor': page.nextCursor,
};

class ExtensionUser {
  const ExtensionUser(this.id, this.name, {this.avatarUrl});
  final String id, name;
  final String? avatarUrl;
  Map<String, Object?> toWire() => {
    'version': 1,
    'id': id,
    'name': name,
    'avatarUrl': avatarUrl,
  };
}

abstract interface class AlbumsCapability {
  Future<Page<Album>> queryAlbums(CatalogQuery query);
}

abstract interface class ArtistsCapability {
  Future<Page<Artist>> queryArtists(CatalogQuery query);
}

abstract interface class PlaylistsCapability {
  Future<Page<Playlist>> queryPlaylists(CatalogQuery query);
}

abstract interface class ArtworkCapability {
  Future<Page<ArtworkReference>> queryArtwork(CatalogQuery query);
}

abstract interface class TracksCapability {
  Future<Page<Track>> queryTracks(CatalogQuery query);
}

abstract interface class AccountCapability {
  Future<ExtensionUser> currentUser();
}
