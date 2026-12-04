import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic_audio_linux/musaic_audio_linux.dart';
import 'package:musaic_audio_linux/src/audio_player_messages.g.dart';
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';

class _Host extends PlayerHost {
  final opened = <String>[];
  int generation = 0;

  @override
  Future<void> create(String id) async {}
  @override
  Future<void> open(
      String id,
      int generation,
      String uri,
      Map<String, String> headers,
      int startUs,
      int? endUs,
      int positionUs) async {
    this.generation = generation;
    opened.add(uri);
  }

  @override
  Future<void> setPlaying(String id, bool playing) async {}
  @override
  Future<void> dispose(String id) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Host host;
  late MusaicAudioLinux plugin;
  late AudioPlayerPlatform player;
  late List<PlaybackEventMessage> events;

  final a = ProgressiveAudioSourceMessage(id: 'a', uri: 'file:///a.mp3');
  final b = ProgressiveAudioSourceMessage(id: 'b', uri: 'file:///b.mp3');
  final queue = ConcatenatingAudioSourceMessage(
    id: 'list',
    children: [a, b],
    useLazyPreparation: true,
    shuffleOrder: [1, 0],
  );

  void update(TrackState state, {int position = 0}) =>
      plugin.update('test', host.generation, state, position, 1000, 1000, null);

  setUp(() async {
    events = [];
    host = _Host();
    plugin = MusaicAudioLinux(host: host);
    player = await plugin.init(InitRequest(id: 'test'));
    player.playbackEventMessageStream.listen(events.add);
  });

  test('replacing and disposing a pending load ignores late native events',
      () async {
    final first = player.load(LoadRequest(audioSourceMessage: a));
    final firstGeneration = host.generation;
    final interrupted = expectLater(first, throwsA(isA<PlatformException>()));
    final second = player.load(LoadRequest(audioSourceMessage: b));
    await interrupted;
    plugin.update(
        'test', firstGeneration, TrackState.failed, 0, 0, null, 'old error');
    update(TrackState.ready);
    expect((await second).duration, const Duration(microseconds: 1000));
    final third = player.load(LoadRequest(audioSourceMessage: a));
    final disposed = expectLater(third, throwsA(isA<PlatformException>()));
    await plugin.disposePlayer(DisposePlayerRequest(id: 'test'));
    update(TrackState.ready);
    await disposed;
    expect(events.where((event) => event.errorCode != null), isEmpty);
  });

  test('shuffle advances at EOS and play completes only after the last item',
      () async {
    await player.setShuffleMode(
        SetShuffleModeRequest(shuffleMode: ShuffleModeMessage.all));
    final load =
        player.load(LoadRequest(audioSourceMessage: queue, initialIndex: 1));
    update(TrackState.ready);
    await load;
    var finished = false;
    final play = player.play(PlayRequest()).then((_) => finished = true);
    update(TrackState.ended);
    expect(host.opened, [b.uri, a.uri]);
    update(TrackState.ready);
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    update(TrackState.ended);
    await play;
    expect(events.last.processingState, ProcessingStateMessage.completed);
  });

  test('moving the playing item keeps its stream and position timestamp',
      () async {
    final load = player.load(LoadRequest(audioSourceMessage: queue));
    final ready = player.playbackEventMessageStream.firstWhere(
      (event) => event.processingState == ProcessingStateMessage.ready,
    );
    update(TrackState.ready, position: 135);
    await load;
    final before = await ready;
    await player.concatenatingMove(ConcatenatingMoveRequest(
      id: 'list',
      currentIndex: 0,
      newIndex: 1,
      shuffleOrder: [0, 1],
    ));
    expect(host.opened, [a.uri]);
    expect(events.last.currentIndex, 1);
    expect(events.last.updatePosition, before.updatePosition);
    expect(events.last.updateTime, before.updateTime);
  });
}
