import 'music.dart';

/// Items a music source publishes for the canvas and Cover Flow.
abstract interface class MusicSourcePlaylist {
  Future<void> publish(
    PlaylistItem item, {
    String? artworkUrl,
    String? artworkBase64,
  });
  Future<void> remove(ResourceId ref);
}

class PlaylistItem {
  static const maxArtworkBytes = 2 * 1024 * 1024;
  const PlaylistItem(this.ref, this.title, {this.artist});
  final ResourceId ref;
  final String title;
  final String? artist;

  Map<String, Object?> toWire() => {
    ...ref.toWire(),
    'title': title,
    if (artist != null) 'artist': artist,
  };

  static ResourceId readRef(String sourceId, Object? value) {
    if (value is! Map)
      throw const FormatException('Invalid playlist item reference');
    final kind = switch (value['kind']) {
      'track' => MusicResourceKind.track,
      'album' => MusicResourceKind.album,
      'playlist' => MusicResourceKind.playlist,
      _ => throw const FormatException('Unsupported playlist item kind'),
    };
    return ResourceId.fromWire(sourceId, kind, value);
  }

  factory PlaylistItem.fromWire(String sourceId, Object? value) {
    final ref = readRef(sourceId, value);
    final map = value as Map;
    final title = map['title'];
    final artist = map['artist'];
    if (title is! String ||
        title.trim().isEmpty ||
        (artist != null && artist is! String)) {
      throw const FormatException('Invalid playlist item metadata');
    }
    return PlaylistItem(ref, title, artist: artist as String?);
  }
}
