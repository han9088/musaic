import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'musaic_audio_darwin',
    dartOut:
        '../packages/musaic_audio_darwin/lib/src/audio_player_messages.g.dart',
    swiftOut:
        '../packages/musaic_audio_darwin/darwin/musaic_audio_darwin/Sources/musaic_audio_darwin/AudioPlayerMessages.g.swift',
  ),
)
enum SourceKind { uri, clipping, concatenating, looping }

class SourceMessage {
  late String id;
  late SourceKind kind;
  String? uri;
  Map<String, String>? headers;
  bool? preciseTiming;
  int? startUs;
  int? endUs;
  int? repeats;
  bool? lazy;
  List<int>? order;
  List<SourceMessage>? children;
}

class LoadControl {
  late bool waits;
  int? forwardBufferUs;
  late bool networkWhilePaused;
  double? peakBitRate;
}

enum PlaybackState { idle, loading, buffering, ready, completed }

enum RepeatMode { off, one, all }

class PlaybackEvent {
  late PlaybackState state;
  late int timeMs;
  late int positionUs;
  late int bufferedUs;
  int? durationUs;
  late int index;
  String? icyTitle;
  String? icyUrl;
  int? errorCode;
  String? errorMessage;
}

@HostApi()
abstract class PlayersHost {
  void create(String id, LoadControl control);
  void dispose(String id);
  void disposeAll();
}

@HostApi()
abstract class PlayerHost {
  @async
  int? load(SourceMessage source, int index, int positionUs);
  @async
  void play();
  void pause();
  @async
  void seek(int? index, int? positionUs);
  void setVolume(double volume);
  void setSpeed(double speed);
  void setRepeat(RepeatMode mode);
  void setShuffle(bool enabled);
  void setShuffleOrder(SourceMessage source);
  void insert(
    String id,
    int index,
    List<SourceMessage> children,
    List<int> order,
  );
  void remove(String id, int start, int end, List<int> order);
  void move(String id, int from, int to, List<int> order);
  void setWaits(bool enabled);
  void setNetworkWhilePaused(bool enabled);
  void setPeakBitRate(double bitRate);
  void setExternalPlayback(bool enabled);
}

@FlutterApi()
abstract class PlayerEvents {
  void playbackChanged(PlaybackEvent event);
}
