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
