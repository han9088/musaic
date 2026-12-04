import 'dart:convert';
import 'package:audius_extension_support/audius_extension_support.dart';
import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

class AudiusExtension
    implements MusicSourceExtension, PagedSearchCapability, PlaybackCapability {
  late AudiusTracksApi _tracks;
  @override
  Future<void> initialize(ExtensionContext context) async {
    _tracks = tracksFor(context);
  }

  @override
  Future<void> dispose() async {}
  bool _playable(AudiusTrack track) {
    final access = track.raw['access'];
    return track.isStreamable == true &&
        track.isStreamGated != true &&
        track.raw['is_available'] != false &&
        (access is! Map || access['stream'] != false);
  }

  @override
  Future<SearchResult> search(String query) =>
      searchPage(SearchPageRequest(query));
  @override
  Future<SearchResult> searchPage(SearchPageRequest request) async {
    final query = request.query.trim();
    var offset = 0;
    final cursor = request.cursor;
    if (cursor != null) {
      final decoded = jsonDecode(cursor);
      if (decoded is! List ||
          decoded.length != 2 ||
          decoded[0] != query ||
          decoded[1] is! int ||
          (decoded[1] as int) <= 0) {
        throw const FormatException('Invalid Audius cursor');
      }
      offset = decoded[1] as int;
    }
    final response = query.isEmpty
        ? await _tracks.getTrendingTracks(
            time: 'week',
            offset: offset,
            limit: request.limit,
          )
        : await _tracks.searchTracks(
            query: query,
            offset: offset,
            limit: request.limit,
          );
    final rows = response.data;
    final tracks = <Track>[];
    for (final row in rows) {
      if (row.id.isEmpty || row.title.isEmpty) continue;
      tracks.add(
        Track(
          ResourceId('audius', MusicResourceKind.track, row.id),
          row.title,
          extra: {
            'artist': row.user?.name,
            'durationSeconds': row.duration?.toInt(),
            'playable': _playable(row),
          },
        ),
      );
    }
    return SearchResult(
      Page(
        tracks,
        nextCursor: rows.length == request.limit
            ? jsonEncode([query, offset + rows.length])
            : null,
      ),
    );
  }

  @override
  Future<PlayableResource> resolve(ResourceId track) async {
    if (track.sourceId != 'audius' ||
        track.kind != MusicResourceKind.track ||
        !RegExp(r'^[A-Za-z0-9]+$').hasMatch(track.id)) {
      throw const FormatException('Invalid Audius track');
    }
    final info = (await _tracks.getTrack(trackId: track.id)).data;
    if (info.id != track.id || !_playable(info))
      throw StateError('Track unavailable');
    final uri = await _tracks.resolveTrackStream(
      _tracks.getTrackStream(trackId: track.id),
    );
    return PlayableResource(track, uri.toString());
  }
}
