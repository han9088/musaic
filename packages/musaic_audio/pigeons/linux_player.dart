import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'musaic_audio_linux',
    dartOut: '../packages/musaic_audio_linux/lib/src/player.g.dart',
    gobjectHeaderOut: '../packages/musaic_audio_linux/linux/player.g.h',
    gobjectSourceOut: '../packages/musaic_audio_linux/linux/player.g.cc',
    gobjectOptions: GObjectOptions(
      module: 'Msa',
      headerIncludePath: 'player.g.h',
    ),
  ),
)
enum TrackState { ready, buffering, ended, failed }

@HostApi()
abstract class PlayerHost {
  void create(String id);
  void dispose(String id);
  void disposeAll();
  void open(
    String id,
    int generation,
    String uri,
    Map<String, String> headers,
    int startUs,
    int? endUs,
    int positionUs,
  );
  void clear(String id);
  void setPlaying(String id, bool playing);
  void setVolume(String id, double volume);
  void setSpeed(String id, double speed);
  void seek(String id, int positionUs);
}

@FlutterApi()
abstract class PlayerEvents {
  void update(
    String id,
    int generation,
    TrackState state,
    int positionUs,
    int bufferedUs,
    int? durationUs,
    String? error,
  );
}
