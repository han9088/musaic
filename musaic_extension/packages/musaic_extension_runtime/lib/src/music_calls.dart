import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'contracts.dart';

extension MusicSourceCalls on ExtensionInstance {
  Future<SearchResult> searchMusicPage(SearchPageRequest request) async {
    if (!config.capabilities.contains(MusicCapability.search)) {
      throw UnsupportedError('Search unavailable');
    }
    if (config.capabilities.contains(MusicCapability.pagedSearch)) {
      return SearchResult.fromWire(
        config.id,
        await invoke('searchPage', request.toWire()),
      );
    }
    if (request.cursor != null)
      throw UnsupportedError('Pagination unavailable');
    final result = SearchResult.fromWire(
      config.id,
      await invoke('search', request.query),
    );
    return SearchResult(
      Page(result.tracks.items.take(request.limit).toList(growable: false)),
    );
  }

  Future<PlayableResource> resolveTrack(ResourceId track) async {
    if (!config.capabilities.contains(MusicCapability.playback))
      throw UnsupportedError('Playback unavailable');
    if (track.sourceId != config.id || track.kind != MusicResourceKind.track)
      throw const FormatException('Invalid playback reference');
    return PlayableResource.fromWire(
      track,
      await invoke('resolve', track.toWire()),
    );
  }
}
