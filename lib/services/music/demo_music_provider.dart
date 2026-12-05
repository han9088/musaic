import 'music_provider.dart';
import 'musaic_music_queue.dart';

/// Plays bundled recordings for the demo catalog.
final class DemoMusicProvider implements RestorableMusicQueue {
  DemoMusicProvider(List<Map<String, dynamic>> catalog)
    : albums = [
        for (final item in catalog)
          (
            reference: (
              provider: providerId,
              id: (item['id'] ?? item['asset']) as String,
              kind: MusicKind.album,
              source: MusicSource.catalog,
              storefront: null,
            ),
            title: item['title'] as String,
            artist: item['artist'] as String?,
            artworkUrl: item['asset'] as String,
            trackCount: (item['tracks'] as List<ProviderSong>?)?.length,
            tracks: item['tracks'] as List<ProviderSong>? ?? const [],
          ),
      ];

  static const providerId = 'demo';
  static const lyricsTrack = (
    provider: providerId,
    id: 'su-san-nacta-song-2017',
    kind: MusicKind.song,
    source: MusicSource.catalog,
    storefront: null,
  );
  static const lyricsAlbum = <String, dynamic>{
    'id': 'su-san-qi-jie',
    'title': '苏三起解',
    'artist': '宋若萱',
    'asset': 'assets/lyrics/su_san/cover.png',
    'tracks': <ProviderSong>[
      (
        reference: lyricsTrack,
        title: '苏三离了洪洞县',
        artist: '宋若萱',
        artworkUrl: null,
        duration: Duration(milliseconds: 49537),
        playable: true,
      ),
    ],
  };
  static final _vocal = Uri.parse('asset:///assets/lyrics/su_san/su_san.m4a');
  static final _sample = Uri.parse('asset:///assets/sounds/jrpg_piano.mp3');
  static const _available = (
    supported: true,
    reason: 'available',
    detail: null,
  );

  final List<ProviderAlbum> albums;
  final _queue = MusaicMusicQueue(
    (track) async =>
        (uri: track == lyricsTrack ? _vocal : _sample, close: null),
  );

  @override
  String get id => providerId;

  @override
  Future<void> initialize() async {}

  @override
  Future<MusicAccess> authorizationStatus() async => MusicAccess.authorized;

  @override
  Future<MusicAccess> requestAuthorization() => authorizationStatus();

  @override
  Future<MusicFeatures> capabilities() async => (
    playback: _available,
    library: _available,
    queue: _available,
    seek: _available,
  );

  @override
  Future<List<ProviderAlbum>> searchAlbums(
    String query, {
    int limit = 25,
  }) async {
    final term = query.trim().toLowerCase();
    return albums
        .where(
          (item) =>
              item.title.toLowerCase().contains(term) ||
              (item.artist?.toLowerCase().contains(term) ?? false),
        )
        .take(limit)
        .toList();
  }

  @override
  Future<MusicPage<ProviderAlbum>> libraryAlbums({
    int limit = 25,
    String? cursor,
  }) async {
    final offset = int.tryParse(cursor ?? '') ?? 0;
    final items = albums.skip(offset).take(limit).toList();
    final next = offset + items.length;
    return (items: items, nextCursor: next < albums.length ? '$next' : null);
  }

  @override
  Future<ProviderAlbum> album(MusicReference reference) async =>
      albums.firstWhere((item) => item.reference == reference);

  @override
  Future<List<MusicAnimatedArtwork>> animatedArtwork(
    MusicReference reference,
  ) async => const [];

  @override
  Stream<MusicPlayback> get playback => _queue.playback;

  @override
  List<MusicReference> get sessionQueue => _queue.sessionQueue;

  @override
  int get sessionIndex => _queue.sessionIndex;

  @override
  Future<void> restoreQueue(
    List<MusicReference> songs, {
    required int index,
    required Duration position,
    required bool autoplay,
  }) => _queue.restore(songs, index, position: position, autoplay: autoplay);

  @override
  Future<void> play(List<MusicReference> items, {int startIndex = 0}) async {
    final tracks = <MusicReference>[];
    var start = 0;
    for (final (index, item) in items.indexed) {
      if (index == startIndex) start = tracks.length;
      if (item.kind == MusicKind.album) {
        final detail = await album(item);
        tracks.addAll(detail.tracks!.map((track) => track.reference));
      } else {
        tracks.add(item);
      }
    }
    await _queue.play(tracks, start);
  }

  @override
  Future<void> resume() => _queue.resume();

  @override
  Future<void> pause() => _queue.pause();

  @override
  Future<void> seek(Duration position) => _queue.seek(position);

  @override
  Future<void> next() => _queue.next();

  @override
  Future<void> previous() => _queue.previous();

  @override
  Future<void> dispose() => _queue.dispose();
}
