import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:musaic_audio/musaic_audio.dart';

/// Drives native queue events while exercising the provider's real queue.
final class FakeMusaicPlayer extends Fake implements AudioPlayer {
  final _events = StreamController<PlayerEvent>.broadcast();
  final _positions = StreamController<Duration>.broadcast();
  final errors = StreamController<PlayerException>.broadcast();
  final urls = <String>[];
  final loads = <String>[];
  final actions = <String>[];
  final playlist = <AudioSource>[];
  final firstLoad = Completer<void>();
  Completer<void>? prepareGate;
  bool disposed = false;

  @override
  bool playing = false;
  @override
  ProcessingState processingState = ProcessingState.idle;
  @override
  int currentIndex = 0;
  @override
  Duration position = Duration.zero;
  @override
  Duration? duration;
  @override
  Stream<PlayerEvent> get playerEventStream => _events.stream;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<PlayerException> get errorStream => errors.stream;

  void notify() => _events.add(PlayerEvent(playing: playing));
  void moveTo(Duration next) => _positions.add(position = next);

  void completeTrack() {
    if (currentIndex + 1 < playlist.length) {
      currentIndex++;
      position = Duration.zero;
    } else {
      processingState = ProcessingState.completed;
    }
    notify();
  }

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    currentIndex = initialIndex ?? 0;
    position = initialPosition ?? Duration.zero;
    playlist
      ..clear()
      ..addAll(audioSources);
    final uris = audioSources.cast<UriAudioSource>().map(
      (s) => s.uri.toString(),
    );
    urls.addAll(uris);
    loads.add(uris.first);
    if (!firstLoad.isCompleted) firstLoad.complete();
    final gate = prepareGate;
    prepareGate = null;
    if (gate != null) await gate.future;
    processingState = ProcessingState.ready;
    return duration;
  }

  @override
  Future<void> addAudioSource(AudioSource audioSource) async {
    playlist.add(audioSource);
    urls.add((audioSource as UriAudioSource).uri.toString());
  }

  @override
  Future<void> play() async {
    actions.add('play');
    playing = true;
  }

  @override
  Future<void> pause() async {
    actions.add('pause');
    playing = false;
  }

  @override
  Future<void> stop() async {
    actions.add('stop');
    playing = false;
    processingState = ProcessingState.idle;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    currentIndex = index ?? currentIndex;
    this.position = position ?? Duration.zero;
    actions.add('seek:${this.position.inMilliseconds}');
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await Future.wait([_events.close(), _positions.close(), errors.close()]);
  }
}
