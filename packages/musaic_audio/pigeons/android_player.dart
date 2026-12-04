import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'musaic_audio_android',
    dartOut:
        '../packages/musaic_audio_android/lib/src/audio_player_messages.g.dart',
    javaOut:
        '../packages/musaic_audio_android/android/src/main/java/com/deskbtm/musaic/audio/android/AudioPlayerMessages.java',
    javaOptions: JavaOptions(package: 'com.deskbtm.musaic.audio.android'),
  ),
)
enum SourceKind {
  progressive,
  dash,
  hls,
  silence,
  concatenating,
  clipping,
  looping,
}

class BufferOptions {
  BufferOptions({
    required this.minBufferMs,
    required this.maxBufferMs,
    required this.playbackMs,
    required this.rebufferMs,
    required this.backBufferMs,
    required this.prioritizeTime,
    this.targetBytes,
  });
  int minBufferMs;
  int maxBufferMs;
  int playbackMs;
  int rebufferMs;
  int backBufferMs;
  bool prioritizeTime;
  int? targetBytes;
}

class LiveOptions {
  LiveOptions({
    required this.minSpeed,
    required this.maxSpeed,
    required this.updateMs,
    required this.factor,
    required this.maxErrorMs,
    required this.rebufferMs,
    required this.smoothing,
  });
  double minSpeed;
  double maxSpeed;
  int updateMs;
  double factor;
  int maxErrorMs;
  int rebufferMs;
  double smoothing;
}

class OffloadOptions {
  OffloadOptions({
    required this.mode,
    required this.requireGapless,
    required this.requireSpeed,
  });
  int mode;
  bool requireGapless;
  bool requireSpeed;
}

class EffectOptions {
  EffectOptions({required this.type, required this.enabled, this.targetGain});
  String type;
  bool enabled;
  double? targetGain;
}

class PlayerOptions {
  PlayerOptions({
    required this.lazy,
    this.preloadUs,
    this.buffer,
    this.live,
    required this.offload,
    required this.effects,
  });
  bool lazy;
  int? preloadUs;
  BufferOptions? buffer;
  LiveOptions? live;
  OffloadOptions offload;
  List<EffectOptions> effects;
}

class ExtractorOptions {
  ExtractorOptions({
    required this.constantBitrate,
    required this.alwaysConstantBitrate,
    required this.mp3Flags,
  });
  bool constantBitrate;
  bool alwaysConstantBitrate;
  int mp3Flags;
}

class Source {
  Source({
    required this.id,
    required this.kind,
    this.uri,
    this.headers,
    this.cacheKey,
    this.extractor,
    this.durationUs,
    this.startUs,
    this.endUs,
    this.count,
    this.lazy,
    this.children,
    this.order,
  });
  String id;
  SourceKind kind;
  String? uri;
  Map<String, String>? headers;
  String? cacheKey;
  ExtractorOptions? extractor;
  int? durationUs;
  int? startUs;
  int? endUs;
  int? count;
  bool? lazy;
  List<Source>? children;
  List<int>? order;
}

class IceInfo {
  IceInfo({this.title, this.url});
  String? title;
  String? url;
}

class IceHeaders {
  IceHeaders({
    required this.bitrate,
    this.genre,
    this.name,
    required this.interval,
    this.url,
    required this.isPublic,
  });
  int bitrate;
  String? genre;
  String? name;
  int interval;
  String? url;
  bool isPublic;
}

class PlaybackEvent {
  PlaybackEvent({
    required this.state,
    required this.timeMs,
    required this.positionUs,
    required this.bufferedUs,
    this.durationUs,
    this.index,
    this.sessionId,
    this.info,
    this.headers,
    this.errorCode,
    this.errorMessage,
  });
  int state;
  int timeMs;
  int positionUs;
  int bufferedUs;
  int? durationUs;
  int? index;
  int? sessionId;
  IceInfo? info;
  IceHeaders? headers;
  int? errorCode;
  String? errorMessage;
}

class EqualizerBand {
  EqualizerBand({
    required this.index,
    required this.lowerFrequency,
    required this.upperFrequency,
    required this.centerFrequency,
    required this.gain,
  });
  int index;
  double lowerFrequency;
  double upperFrequency;
  double centerFrequency;
  double gain;
}

class EqualizerParameters {
  EqualizerParameters({
    required this.minDecibels,
    required this.maxDecibels,
    required this.bands,
  });
  double minDecibels;
  double maxDecibels;
  List<EqualizerBand> bands;
}

@HostApi()
abstract class PlayersHost {
  void create(String id, PlayerOptions options);
  void dispose(String id);
  void disposeAll();
  @async
  void clearStreamCache();
}

@HostApi()
abstract class PlayerHost {
  @async
  int? load(Source source, int? positionUs, int? index);
  @async
  void play();
  void pause();
  @async
  void seek(int? positionUs, int? index);
  void setVolume(double volume);
  void setSpeed(double speed);
  void setPitch(double pitch);
  void setSkipSilence(bool enabled);
  void setRepeat(int mode);
  void setShuffle(bool enabled);
  void setShuffleOrder(Source source);
  @async
  void insert(String id, int index, List<Source> children, List<int> order);
  @async
  void remove(String id, int start, int end, List<int> order);
  @async
  void move(String id, int from, int to, List<int> order);
  void setAudioAttributes(int contentType, int flags, int usage);
  void setEffectEnabled(String type, bool enabled);
  void setLoudness(double targetGain);
  EqualizerParameters equalizerParameters();
  void setBandGain(int index, double gain);
}

@FlutterApi()
abstract class PlayerEvents {
  void playbackChanged(PlaybackEvent event);
  void playbackError(int code, String? message, int? index);
  void playingChanged(bool playing);
}
