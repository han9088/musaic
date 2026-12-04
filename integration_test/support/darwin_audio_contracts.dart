import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:musaic_audio/musaic_audio.dart' as audio;
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'nested clips keep their identity during queue edits and repeat',
    (tester) async {
      await tester.runAsync(() async {
        final folder = await Directory.systemTemp.createTemp(
          'musaic-darwin-clip',
        );
        addTearDown(() => folder.delete(recursive: true));
        final data = await rootBundle.load('assets/sounds/jrpg_piano.mp3');
        final file = await File('${folder.path}/song #1.mp3').writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        final track = ProgressiveAudioSourceMessage(
          id: 'song',
          uri: file.uri.toString(),
        );
        final clip = ClippingAudioSourceMessage(
          id: 'clip',
          child: track,
          start: const Duration(milliseconds: 250),
          end: const Duration(milliseconds: 1250),
        );
        final group = ConcatenatingAudioSourceMessage(
          id: 'queue',
          useLazyPreparation: true,
          children: [
            LoopingAudioSourceMessage(id: 'loop', child: clip, count: 2),
            track,
          ],
          shuffleOrder: [1, 0],
        );
        final platform = MusaicAudioPlatform.instance;
        final player = await platform.init(InitRequest(id: 'clip-test'));
        addTearDown(
          () => platform.disposePlayer(DisposePlayerRequest(id: player.id)),
        );
        final events = <PlaybackEventMessage>[];
        final sub = player.playbackEventMessageStream.listen(events.add);
        addTearDown(sub.cancel);
        final loaded = await player.load(
          LoadRequest(
            audioSourceMessage: group,
            initialIndex: 1,
            initialPosition: const Duration(milliseconds: 400),
          ),
        );
        expect(loaded.duration, const Duration(seconds: 1));
        await player.setShuffleMode(
          SetShuffleModeRequest(shuffleMode: ShuffleModeMessage.all),
        );
        await player.setShuffleOrder(
          SetShuffleOrderRequest(audioSourceMessage: group),
        );
        await player.concatenatingMove(
          ConcatenatingMoveRequest(
            id: 'queue',
            currentIndex: 0,
            newIndex: 1,
            shuffleOrder: [0, 1],
          ),
        );
        await player.concatenatingInsertAll(
          ConcatenatingInsertAllRequest(
            id: 'queue',
            index: 0,
            children: [track],
            shuffleOrder: [0, 1, 2],
          ),
        );
        await player.concatenatingRemoveRange(
          ConcatenatingRemoveRangeRequest(
            id: 'queue',
            startIndex: 0,
            endIndex: 1,
            shuffleOrder: [0, 1],
          ),
        );
        await player.setLoopMode(
          SetLoopModeRequest(loopMode: LoopModeMessage.one),
        );
        await player.seek(
          SeekRequest(position: const Duration(milliseconds: 850)),
        );
        var finished = false;
        final play = player.play(PlayRequest()).then((_) => finished = true);
        await Future<void>.delayed(const Duration(milliseconds: 550));
        expect(finished, isFalse);
        expect(events.last.currentIndex, 2);
        expect(events.last.duration, const Duration(seconds: 1));
        expect(
          events.last.processingState,
          isNot(ProcessingStateMessage.completed),
        );
        await player.pause(PauseRequest());
        await play.timeout(const Duration(seconds: 3));
        await player.setLoopMode(
          SetLoopModeRequest(loopMode: LoopModeMessage.off),
        );
        final completed = player.playbackEventMessageStream.firstWhere(
          (event) => event.processingState == ProcessingStateMessage.completed,
        );
        await player.seek(
          SeekRequest(position: const Duration(milliseconds: 850)),
        );
        await player.play(PlayRequest()).timeout(const Duration(seconds: 4));
        expect((await completed).currentIndex, 2);
      });
    },
    skip: !Platform.isIOS && !Platform.isMacOS,
  );

  testWidgets('AVFoundation loads a redirected URI with custom headers', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final data = await rootBundle.load('assets/sounds/jrpg_piano.mp3');
      final bytes = Uint8List.sublistView(data);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var authorized = false;
      server.listen((request) async {
        final response = request.response;
        if (request.uri.path == '/stream') {
          await response.redirect(Uri.parse('/tone.mp3'));
          return;
        }
        authorized = request.headers.value('x-musaic-test') == 'audio';
        if (!authorized) {
          response.statusCode = HttpStatus.forbidden;
        } else {
          _serveMp3(request, bytes);
        }
        await response.close();
      });
      final platform = MusaicAudioPlatform.instance;
      final player = await platform.init(InitRequest(id: 'http-test'));
      addTearDown(
        () => platform.disposePlayer(DisposePlayerRequest(id: player.id)),
      );
      await player
          .load(
            LoadRequest(
              audioSourceMessage: ProgressiveAudioSourceMessage(
                id: 'remote',
                uri: 'http://127.0.0.1:${server.port}/stream',
                headers: {'x-musaic-test': 'audio'},
              ),
            ),
          )
          .timeout(const Duration(seconds: 12));
      expect(authorized, isTrue);
      final progressed = player.playbackEventMessageStream.firstWhere(
        (event) => event.updatePosition > const Duration(milliseconds: 300),
      );
      await player.seek(
        SeekRequest(position: const Duration(milliseconds: 300)),
      );
      final playback = player.play(PlayRequest());
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await player.pause(PauseRequest());
      await playback;
      await progressed.timeout(const Duration(seconds: 4));
    });
  }, skip: !Platform.isIOS && !Platform.isMacOS);

  testWidgets('setClip reuses buffered audio across edits and clearing', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final bytes = Uint8List.sublistView(
        await rootBundle.load('assets/sounds/jrpg_piano.mp3'),
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var buffered = false;
      var unexpectedRequests = 0;
      var renewedRequests = 0;
      server.listen((request) async {
        final token = request.headers.value('x-test-token');
        if (token != 'renewed' && (token != 'first' || buffered)) {
          unexpectedRequests++;
          request.response.statusCode = HttpStatus.forbidden;
        } else {
          if (token == 'renewed') renewedRequests++;
          request.response.headers.set(
            HttpHeaders.cacheControlHeader,
            'no-store',
          );
          _serveMp3(request, bytes);
        }
        await request.response.close();
      });

      final player = audio.AudioPlayer(useProxyForRequestHeaders: false);
      addTearDown(player.dispose);
      final url = 'http://127.0.0.1:${server.port}/tone.mp3';
      final duration = await player.setUrl(
        url,
        headers: {'x-test-token': 'first'},
      );
      expect(duration, greaterThan(const Duration(seconds: 6)));
      await player.bufferedPositionStream
          .firstWhere((position) => position >= const Duration(seconds: 6))
          .timeout(const Duration(seconds: 8));
      buffered = true;

      expect(
        await player.setClip(
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 3),
        ),
        const Duration(seconds: 2),
      );
      await player.seek(const Duration(milliseconds: 350));
      final playback = player.play();
      await player.positionStream
          .firstWhere(
            (position) => position >= const Duration(milliseconds: 500),
          )
          .timeout(const Duration(seconds: 4));
      expect(
        await player.setClip(
          start: const Duration(seconds: 4),
          end: const Duration(seconds: 6),
        ),
        const Duration(seconds: 2),
      );
      await player.positionStream
          .firstWhere((p) => p >= const Duration(milliseconds: 200))
          .timeout(const Duration(seconds: 3));
      final lastClip = Stopwatch()..start();
      expect(
        await player.setClip(
          start: const Duration(milliseconds: 200),
          end: const Duration(milliseconds: 800),
        ),
        const Duration(milliseconds: 600),
      );
      await playback.timeout(const Duration(seconds: 4));
      expect(lastClip.elapsed, greaterThan(const Duration(milliseconds: 300)));
      expect(player.processingState, audio.ProcessingState.completed);
      expect(player.position.inMilliseconds, closeTo(600, 100));

      await player.pause();
      expect(await player.setClip(), duration);
      expect(player.position.inMilliseconds, closeTo(0, 50));
      await player.setClip(start: const Duration(seconds: 1));
      expect(unexpectedRequests, 0);
      await player.setUrl(url, headers: {'x-test-token': 'renewed'});
      expect(renewedRequests, greaterThan(0));
    });
  }, skip: !Platform.isIOS && !Platform.isMacOS);

  testWidgets('disposing a player settles an in-flight network load', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requested = Completer<void>();
      server.listen((request) {
        if (!requested.isCompleted) requested.complete();
      });
      final platform = MusaicAudioPlatform.instance;
      const id = 'cancel-load';
      final player = await platform.init(InitRequest(id: id));
      addTearDown(() => platform.disposePlayer(DisposePlayerRequest(id: id)));
      final outcome = expectLater(
        player.load(
          LoadRequest(
            audioSourceMessage: ProgressiveAudioSourceMessage(
              id: 'slow',
              uri: 'http://127.0.0.1:${server.port}/tone.mp3',
            ),
          ),
        ),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'abort'),
        ),
      );
      await requested.future.timeout(const Duration(seconds: 10));
      await platform.disposePlayer(DisposePlayerRequest(id: id));
      await outcome.timeout(const Duration(seconds: 3));
      await platform.init(InitRequest(id: id));
    });
  }, skip: !Platform.isIOS && !Platform.isMacOS);

  for (final (name, headers) in [
    ('a mixed-case User-Agent', {'uSeR-aGeNt': 'MusaicTest/1.0'}),
    (
      'User-Agent with another header',
      {'User-Agent': 'MusaicTest/1.0', 'X-Musaic-Test': 'required'},
    ),
  ]) {
    _darwinTest('AVFoundation sends $name to the origin', () async {
      final bytes = Uint8List.sublistView(
        await rootBundle.load('assets/sounds/jrpg_piano.mp3'),
      );
      final received = <bool>[];
      final song = await _httpSong((request) {
        final matches = headers.entries.every(
          (header) => request.headers.value(header.key) == header.value,
        );
        received.add(matches);
        if (matches) {
          _serveMp3(request, bytes);
        } else {
          request.response.statusCode = HttpStatus.forbidden;
        }
      }, headers: headers);
      final player = await _testPlayer('headers');
      final result = await player
          .load(LoadRequest(audioSourceMessage: song))
          .timeout(const Duration(seconds: 10));
      expect(result.duration, greaterThan(Duration.zero));
      expect(received, isNotEmpty);
      expect(received, everyElement(isTrue));
    });
  }

  _darwinTest(
    'a late HTTP failure cannot interrupt a replacement clip',
    () async {
      final song = await _localSong();
      final requested = Completer<void>();
      final release = Completer<void>();
      final slow = await _httpSong((request) async {
        if (!requested.isCompleted) requested.complete();
        await release.future;
        request.response.statusCode = HttpStatus.serviceUnavailable;
      });
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final player = await _testPlayer('replace-pending');
      final errors = <Object>[];
      final sub = player.playbackEventMessageStream.listen(
        (_) {},
        onError: errors.add,
      );
      addTearDown(sub.cancel);
      final cancelled = expectLater(
        player.load(LoadRequest(audioSourceMessage: slow)),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'abort'),
        ),
      );
      await requested.future.timeout(const Duration(seconds: 10));
      const length = Duration(milliseconds: 600);
      final replacement = await player
          .load(
            LoadRequest(
              audioSourceMessage: ClippingAudioSourceMessage(
                id: 'replacement',
                child: song,
                end: length,
              ),
            ),
          )
          .timeout(const Duration(seconds: 5));
      await cancelled.timeout(const Duration(seconds: 3));
      expect(replacement.duration, length);
      release.complete();
      final ended = player.playbackEventMessageStream.firstWhere(
        (event) => event.processingState == ProcessingStateMessage.completed,
      );
      await player.play(PlayRequest()).timeout(const Duration(seconds: 5));
      expect(
        (await ended.timeout(const Duration(seconds: 3))).duration,
        length,
      );
      expect(errors, isEmpty);
    },
  );

  _darwinTest(
    'seeks during a stalled load settle at the last requested position',
    () async {
      final bytes = Uint8List.sublistView(
        await rootBundle.load('assets/sounds/jrpg_piano.mp3'),
      );
      final release = Completer<void>();
      final slow = await _httpSong((request) async {
        await release.future;
        _serveMp3(request, bytes);
      });
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final player = await _testPlayer('pending-seeks');
      final events = player.playbackEventMessageStream;
      final loading = events.firstWhere(
        (e) => e.processingState == ProcessingStateMessage.loading,
      );
      final loaded = player.load(LoadRequest(audioSourceMessage: slow));
      await loading.timeout(const Duration(seconds: 5));
      const first = Duration(seconds: 3);
      const last = Duration(milliseconds: 750);
      final seenFirst = events.firstWhere((e) => e.updatePosition == first);
      final oldSeek = player.seek(SeekRequest(position: first));
      await seenFirst.timeout(const Duration(seconds: 3));
      final ready = events.firstWhere(
        (e) => e.processingState == ProcessingStateMessage.ready,
      );
      final newSeek = player.seek(SeekRequest(position: last));
      await oldSeek.timeout(const Duration(seconds: 3));
      release.complete();
      await Future.wait<Object>([loaded, newSeek])
          .timeout(const Duration(seconds: 10));
      final position = (await ready.timeout(const Duration(seconds: 5)))
          .updatePosition;
      expect(position.inMilliseconds, closeTo(last.inMilliseconds, 50));
    },
  );

  _darwinTest(
    'invalid queue changes leave both original tracks seekable',
    () async {
      final song = await _localSong();
      final clips = [
        for (final seconds in [1, 2])
          ClippingAudioSourceMessage(
            id: 'clip-$seconds',
            child: song,
            end: Duration(seconds: seconds),
          ),
      ];
      final queue = ConcatenatingAudioSourceMessage(
        id: 'queue',
        useLazyPreparation: true,
        children: clips,
        shuffleOrder: [0, 1],
      );
      final player = await _testPlayer('rejected-edits');
      await player.load(LoadRequest(audioSourceMessage: queue));
      final rejected = throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'source'),
      );
      await expectLater(
        player.concatenatingInsertAll(
          ConcatenatingInsertAllRequest(
            id: 'queue',
            index: 0,
            children: [song],
            shuffleOrder: [0, 1, 1],
          ),
        ),
        rejected,
      );
      await expectLater(
        player.concatenatingRemoveRange(
          ConcatenatingRemoveRangeRequest(
            id: 'queue',
            startIndex: 0,
            endIndex: 3,
            shuffleOrder: [],
          ),
        ),
        rejected,
      );
      await expectLater(
        player.load(LoadRequest(audioSourceMessage: queue, initialIndex: 2)),
        rejected,
      );
      await expectLater(
        player.seek(SeekRequest(index: 2, position: Duration.zero)),
        rejected,
      );
      for (final index in [1, 0]) {
        final ready = player.playbackEventMessageStream.firstWhere(
          (e) =>
              e.currentIndex == index &&
              e.processingState == ProcessingStateMessage.ready,
        );
        await player
            .seek(
              SeekRequest(
                index: index,
                position: const Duration(milliseconds: 200),
              ),
            )
            .timeout(const Duration(seconds: 5));
        expect(
          (await ready.timeout(const Duration(seconds: 3))).duration,
          clips[index].end,
        );
      }
    },
  );

  _darwinTest('repeat-all wraps in shuffle order without completing', () async {
    final song = await _localSong();
    final player = await _testPlayer('shuffle-repeat');
    final queue = ConcatenatingAudioSourceMessage(
      id: 'queue',
      useLazyPreparation: true,
      children: [
        for (var i = 0; i < 3; i++)
          ClippingAudioSourceMessage(
            id: 'clip-$i',
            child: song,
            start: Duration(seconds: i),
            end: Duration(seconds: i, milliseconds: 600),
          ),
      ],
      shuffleOrder: [2, 1, 0],
    );
    final events = <PlaybackEventMessage>[];
    final sub = player.playbackEventMessageStream.listen(events.add);
    addTearDown(sub.cancel);
    final indices = player.playbackEventMessageStream
        .where((event) => event.processingState == ProcessingStateMessage.ready)
        .map((event) => event.currentIndex)
        .distinct()
        .take(4)
        .toList();
    await player.load(LoadRequest(audioSourceMessage: queue, initialIndex: 0));
    await player.setShuffleMode(
      SetShuffleModeRequest(shuffleMode: ShuffleModeMessage.all),
    );
    await player.setLoopMode(SetLoopModeRequest(loopMode: LoopModeMessage.all));
    final playback = player.play(PlayRequest());
    expect(await indices.timeout(const Duration(seconds: 6)), [0, 2, 1, 0]);
    await player.pause(PauseRequest());
    await playback.timeout(const Duration(seconds: 3));
    expect(
      events.any((e) => e.processingState == ProcessingStateMessage.completed),
      isFalse,
    );
  });

  _darwinTest('a player recovers after loading a corrupt local file', () async {
    final song = await _localSong();
    final broken = File.fromUri(Uri.parse(song.uri).resolve('corrupt.mp3'));
    await broken.writeAsString('invalid mp3');
    final player = await _testPlayer('recover-load');
    final errors = <Object>[];
    final events = player.playbackEventMessageStream.handleError(errors.add);
    final failed = events.firstWhere(
      (e) =>
          e.processingState == ProcessingStateMessage.idle &&
          e.errorCode != null,
    );
    await expectLater(
      player.load(
        LoadRequest(
          audioSourceMessage: ProgressiveAudioSourceMessage(
            id: 'corrupt',
            uri: broken.uri.toString(),
          ),
        ),
      ),
      throwsA(isA<PlatformException>()),
    );
    final failure = await failed.timeout(const Duration(seconds: 5));
    expect(
      errors.single,
      isA<PlatformException>().having(
        (e) => e.code,
        'code',
        failure.errorCode.toString(),
      ),
    );
    expect(failure.currentIndex, 0);

    const length = Duration(milliseconds: 600);
    final loaded = await player.load(
      LoadRequest(
        audioSourceMessage: ClippingAudioSourceMessage(
          id: 'recovery',
          child: song,
          end: length,
        ),
      ),
    );
    expect(loaded.duration, length);
    final completed = player.playbackEventMessageStream.firstWhere(
      (e) => e.processingState == ProcessingStateMessage.completed,
    );
    await player.play(PlayRequest()).timeout(const Duration(seconds: 5));
    final finalEvent = await completed.timeout(const Duration(seconds: 3));
    expect(finalEvent.errorCode, isNull);
    expect(finalEvent.duration, length);
  });

  _darwinTest('seeking back after completion replays the same clip', () async {
    final player = audio.AudioPlayer();
    addTearDown(player.dispose);
    await player.setAsset('assets/sounds/jrpg_piano.mp3');
    const length = Duration(milliseconds: 800);
    await player.setClip(
      start: const Duration(seconds: 1),
      end: const Duration(seconds: 1) + length,
    );
    await player.play().timeout(const Duration(seconds: 5));
    expect(player.processingState, audio.ProcessingState.completed);
    // Musaic keeps playing intent at the end. A seek should resume this clip.
    final replay = player.processingStateStream
        .skipWhile((state) => state != audio.ProcessingState.ready)
        .firstWhere((state) => state == audio.ProcessingState.completed);
    final elapsed = Stopwatch()..start();
    await player.seek(Duration.zero);
    await replay.timeout(const Duration(seconds: 4));
    expect(elapsed.elapsed, greaterThanOrEqualTo(length ~/ 2));
    expect(player.currentIndex, 0);
    expect(player.position.inMilliseconds, closeTo(length.inMilliseconds, 75));
  });
}

void _darwinTest(String name, Future<void> Function() body) {
  testWidgets(
    name,
    (tester) async {
      await tester.runAsync(body);
    },
    skip: !Platform.isIOS && !Platform.isMacOS,
    timeout: const Timeout(Duration(seconds: 30)),
  );
}

Future<ProgressiveAudioSourceMessage> _httpSong(
  FutureOr<void> Function(HttpRequest) respond, {
  Map<String, String>? headers,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    await respond(request);
    await request.response.close();
  });
  return ProgressiveAudioSourceMessage(
    id: 'remote',
    uri: 'http://127.0.0.1:${server.port}/tone.mp3',
    headers: headers,
  );
}

Future<AudioPlayerPlatform> _testPlayer(String id) async {
  final platform = MusaicAudioPlatform.instance;
  final player = await platform.init(InitRequest(id: id));
  addTearDown(() => platform.disposePlayer(DisposePlayerRequest(id: id)));
  return player;
}

Future<ProgressiveAudioSourceMessage> _localSong() async {
  final folder = await Directory.systemTemp.createTemp('musaic-darwin-audio');
  addTearDown(() => folder.delete(recursive: true));
  final data = await rootBundle.load('assets/sounds/jrpg_piano.mp3');
  final file = await File('${folder.path}/song.mp3')
      .writeAsBytes(Uint8List.sublistView(data));
  return ProgressiveAudioSourceMessage(id: 'song', uri: file.uri.toString());
}

void _serveMp3(HttpRequest request, Uint8List bytes) {
  final response = request.response;
  response.headers.contentType = ContentType('audio', 'mpeg');
  response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
  final range = RegExp(r'^bytes=(\d+)-(\d*)$')
      .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
  final start = int.parse(range?.group(1) ?? '0');
  final end = (int.tryParse(range?.group(2) ?? '') ?? bytes.length - 1).clamp(
    0,
    bytes.length - 1,
  );
  if (start > end) {
    response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
  } else {
    if (range != null) {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${bytes.length}',
      );
    }
    response.contentLength = end - start + 1;
    if (request.method != 'HEAD') {
      response.add(Uint8List.sublistView(bytes, start, end + 1));
    }
  }
}
