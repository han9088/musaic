enum MusicResourceKind { track, album, artist, playlist, artwork }

class ResourceId {
  const ResourceId(this.sourceId, this.kind, this.id);
  final MusicResourceKind kind;
  final String sourceId, id;
  factory ResourceId.fromWire(
    String sourceId,
    MusicResourceKind kind,
    Object? data,
  ) {
    if (data is! Map ||
        data['sourceId'] != sourceId ||
        data['kind'] != kind.name ||
        data['id'] is! String ||
        (data['id'] as String).trim().isEmpty) {
      throw const FormatException('Invalid or foreign resource reference');
    }
    return ResourceId(sourceId, kind, data['id'] as String);
  }
  Map<String, Object?> toWire() => {
    'sourceId': sourceId,
    'kind': kind.name,
    'id': id,
  };
}

abstract interface class CatalogItem {
  ResourceId get ref;
  Map<String, Object?> toWire();
}

abstract class MusicEntity implements CatalogItem {
  const MusicEntity(this.ref, this.title, {this.extra = const {}});
  final ResourceId ref;
  final String title;
  final Map<String, Object?> extra;
  Map<String, Object?> toWire() => {
    ...ref.toWire(),
    'title': title,
    'extra': extra,
  };
}

class ArtworkReference implements CatalogItem {
  const ArtworkReference(this.ref, this.url);
  final ResourceId ref;
  final String url;
  Map<String, Object?> toWire() => {...ref.toWire(), 'url': url};
}

class Track extends MusicEntity {
  const Track(super.ref, super.title, {this.album, super.extra});
  final ResourceId? album;
  @override
  Map<String, Object?> toWire() => {
    ...super.toWire(),
    'album': album?.toWire(),
  };
}

class Album extends MusicEntity {
  const Album(super.ref, super.title, {super.extra});
}

class Artist extends MusicEntity {
  const Artist(super.ref, super.title, {super.extra});
}

class Playlist extends MusicEntity {
  const Playlist(super.ref, super.title, {super.extra});
}

class PlayableResource {
  const PlayableResource(this.ref, this.url, {this.expiresAt});
  final ResourceId ref;
  final String url;
  final DateTime? expiresAt;
  Map<String, Object?> toWire() => {
    'version': 1,
    'ref': ref.toWire(),
    'url': url,
    'expiresAt': expiresAt?.toUtc().toIso8601String(),
  };
  factory PlayableResource.fromWire(ResourceId expected, Object? data) {
    if (data is! Map || data['version'] != 1 || data['url'] is! String)
      throw const FormatException('Invalid playable resource');
    final actual = ResourceId.fromWire(
      expected.sourceId,
      MusicResourceKind.track,
      data['ref'],
    );
    final url = data['url'] as String;
    final uri = Uri.tryParse(url);
    if (expected.kind != actual.kind ||
        actual.id != expected.id ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      throw const FormatException('Invalid playback target');
    }
    final expires = data['expiresAt'];
    if (expires != null && expires is! String)
      throw const FormatException('Invalid resource expiry');
    return PlayableResource(
      actual,
      url,
      expiresAt: expires == null ? null : DateTime.parse(expires as String),
    );
  }
}

class Page<T> {
  const Page(this.items, {this.nextCursor});
  final List<T> items;
  final String? nextCursor;
}

class SearchResult {
  const SearchResult(this.tracks);

  factory SearchResult.fromWire(String sourceId, Object? value) {
    if (value is! Map || value['version'] != 1 || value['tracks'] is! List) {
      throw const FormatException('Unsupported search response');
    }
    final tracks = <Track>[];
    for (final row in value['tracks'] as List) {
      final id = ResourceId.fromWire(sourceId, MusicResourceKind.track, row);
      final map = row as Map;
      if (map['title'] is! String ||
          map['extra'] != null && map['extra'] is! Map) {
        throw const FormatException('Invalid track data');
      }
      tracks.add(
        Track(
          id,
          map['title'] as String,
          album: map['album'] == null
              ? null
              : ResourceId.fromWire(
                  sourceId,
                  MusicResourceKind.album,
                  map['album'],
                ),
          extra: Map<String, Object?>.unmodifiable(map['extra'] as Map? ?? {}),
        ),
      );
    }
    if (value['nextCursor'] != null && value['nextCursor'] is! String)
      throw const FormatException('Invalid search cursor');
    return SearchResult(
      Page<Track>(
        List.unmodifiable(tracks),
        nextCursor: value['nextCursor'] as String?,
      ),
    );
  }
  final Page<Track> tracks;
  Map<String, Object?> toWire() => {
    'version': 1,
    'tracks': tracks.items.map((t) => t.toWire()).toList(),
    'nextCursor': tracks.nextCursor,
  };
}

abstract interface class SearchCapability {
  Future<SearchResult> search(String query);
}

abstract interface class PlaybackCapability {
  Future<PlayableResource> resolve(ResourceId id);
}

class SearchPageRequest {
  SearchPageRequest(this.query, {this.limit = 20, this.cursor}) {
    if (query.length > 256 ||
        limit < 1 ||
        limit > 50 ||
        cursor != null && (cursor!.isEmpty || cursor!.length > 2048)) {
      throw const FormatException('Invalid search page');
    }
  }
  final String query;
  final int limit;
  final String? cursor;
  Map<String, Object?> toWire() => {
    'query': query,
    'limit': limit,
    'cursor': cursor,
  };
  factory SearchPageRequest.fromWire(Object? value) {
    if (value is! Map ||
        value['query'] is! String ||
        value['limit'] is! int ||
        value['cursor'] != null && value['cursor'] is! String)
      throw const FormatException('Invalid search page');
    return SearchPageRequest(
      value['query'] as String,
      limit: value['limit'] as int,
      cursor: value['cursor'] as String?,
    );
  }
}

abstract interface class PagedSearchCapability implements SearchCapability {
  Future<SearchResult> searchPage(SearchPageRequest request);
}
