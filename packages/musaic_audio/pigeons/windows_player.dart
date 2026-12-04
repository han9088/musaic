import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'musaic_audio_windows',
    dartOut: '../packages/musaic_audio_windows/lib/src/audio_player_messages.g.dart',
    cppHeaderOut: '../packages/musaic_audio_windows/windows/audio_player_messages.g.h',
    cppSourceOut: '../packages/musaic_audio_windows/windows/audio_player_messages.g.cpp',
    cppOptions: CppOptions(namespace: 'musaic_audio_windows'),
  ),
)
enum PlaybackState { idle, loading, buffering, ready, completed }

enum RepeatMode { off, one, all }

class Track {
  Track(
    this.id,
    this.uri,
    this.filePath,
    this.adaptive,
    this.startUs,
    this.endUs,
    this.headers,
  );
  int id;
  String? uri;
  String? filePath;
  bool adaptive;
  int? startUs;
  int? endUs;
  Map<String, String>? headers;
}

class Playlist {
  Playlist(this.items, this.shuffleOrder);
  List<Track> items;
  Int64List shuffleOrder;
}

class SeekTarget {
  SeekTarget(this.index, this.positionUs);
  int? index;
  int? positionUs;
}

class PlaybackEvent {
  PlaybackEvent(
    this.state,
    this.updateTimeMs,
    this.positionUs,
    this.bufferedUs,
    this.durationUs,
    this.currentIndex,
    this.errorCode,
    this.errorMessage,
  );
  PlaybackState state;
  int updateTimeMs;
  int positionUs;
  int bufferedUs;
  int? durationUs;
  int? currentIndex;
  int? errorCode;
  String? errorMessage;
}

@HostApi()
abstract class PlayersHost {
  void create(String id, double? preferredPeakBitRate);
  void dispose(String id);
  void disposeAll();
}

// Each player owns its command and event channels, suffixed with its ID.
@HostApi()
abstract class PlayerHost {
  @async
  int? load(Playlist playlist, int initialIndex, int initialPositionUs);
  @async
  void setPlaylist(Playlist playlist);
  @async
  void play();
  void pause();
  @async
  void seek(SeekTarget target);
  void setVolume(double volume);
  void setSpeed(double speed);
  void setRepeat(RepeatMode mode);
  void setShuffle(bool enabled);
  void setPreferredPeakBitRate(double bitRate);
  void setListening(bool enabled);
}

@FlutterApi()
abstract class PlayerEvents {
  void playbackChanged(PlaybackEvent event);
}
