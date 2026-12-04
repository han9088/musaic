import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic_audio_windows/musaic_audio_windows.dart';
import 'package:musaic_audio_windows/src/audio_player_messages.g.dart' as native;
import 'package:musaic_audio_platform_interface/musaic_audio_platform_interface.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const prefix = 'dev.flutter.pigeon.musaic_audio_windows';
  const codec = native.PlayerHost.pigeonChannelCodec;
  late AudioPlayerPlatform player;
  late List<native.Playlist> playlists;
  late List<Object?> loadArguments;

  void mock(String method, Future<Object?> Function(Object?) handler) {
    messenger.setMockMessageHandler('$prefix.$method', (bytes) async {
      final reply = await handler(codec.decodeMessage(bytes));
      return codec.encodeMessage(reply);
    });
  }

  final a = ProgressiveAudioSourceMessage(
    id: 'a',
    uri: 'file:///C:/musaic%20%C3%A1udio/track%20%231%2520.wav',
  );
  final clip = ClippingAudioSourceMessage(
    id: 'clip',
    child: ProgressiveAudioSourceMessage(id: 'b', uri: 'file:///C:/b.wav'),
    start: const Duration(minutes: 42),
    end: const Duration(minutes: 43),
  );
  ConcatenatingAudioSourceMessage nested(List<int> order) =>
      ConcatenatingAudioSourceMessage(
        id: 'nested',
        children: [clip, a],
        useLazyPreparation: true,
        shuffleOrder: order,
      );
  ConcatenatingAudioSourceMessage root(
    List<int> order,
    List<int> nestedOrder,
  ) =>
      ConcatenatingAudioSourceMessage(
        id: '',
        children: [
          a,
          LoopingAudioSourceMessage(
            id: 'loop',
            child: nested(nestedOrder),
            count: 2,
          ),
        ],
        useLazyPreparation: true,
        shuffleOrder: order,
      );

  List<int> itemIds(int call) =>
      playlists[call].items.map((track) => track.id).toList();

  setUp(() async {
    playlists = [];
    mock('PlayersHost.create', (args) async => [null]);
    mock('PlayersHost.dispose', (args) async => [null]);
    mock('PlayersHost.disposeAll', (args) async => [null]);
    mock('PlayerHost.load.test', (args) async {
      loadArguments = args! as List<Object?>;
      playlists.add(loadArguments.first! as native.Playlist);
      return [60000000];
    });
    mock('PlayerHost.setPlaylist.test', (args) async {
      playlists.add((args! as List<Object?>).single! as native.Playlist);
      return [null];
    });
    MusaicAudioWindows.registerWith();
    player = await MusaicAudioPlatform.instance.init(InitRequest(id: 'test'));
  });

  tearDown(() async {
    await MusaicAudioPlatform.instance
        .disposeAllPlayers(DisposeAllPlayersRequest());
  });

  test('flattens nested shuffle and preserves repeated item identities',
      () async {
    final response = await player.load(
      LoadRequest(
        audioSourceMessage: root([1, 0], [1, 0]),
        initialIndex: 3,
        initialPosition: const Duration(seconds: 2),
      ),
    );

    expect(response.duration, const Duration(minutes: 1));
    expect(loadArguments[1], 3);
    expect(loadArguments[2], 2000000);
    expect(playlists[0].shuffleOrder, [2, 1, 4, 3, 0]);
    final items = playlists[0].items;
    final local = items[0];
    expect(local.filePath, r'C:\musaic áudio\track #1%20.wav');
    final clipped = items[1];
    expect(clipped.startUs, 2520000000);
    expect(clipped.endUs, 2580000000);
    expect(itemIds(0).toSet(), hasLength(5));

    await player.setShuffleOrder(
      SetShuffleOrderRequest(audioSourceMessage: root([0, 1], [0, 1])),
    );
    expect(playlists[1].shuffleOrder, [0, 1, 2, 3, 4]);
    expect(itemIds(1), itemIds(0));

    await player.concatenatingMove(
      ConcatenatingMoveRequest(
        id: 'nested',
        currentIndex: 0,
        newIndex: 1,
        shuffleOrder: [0, 1],
      ),
    );
    expect(itemIds(2), [0, 2, 1, 4, 3]);

    await player.concatenatingRemoveRange(
      ConcatenatingRemoveRangeRequest(
        id: 'nested',
        startIndex: 1,
        endIndex: 2,
        shuffleOrder: [0],
      ),
    );
    expect(itemIds(3), [0, 2, 4]);
    expect(playlists[3].shuffleOrder, [0, 1, 2]);
  });

  test('serializes overlapping edits to different nested playlists', () async {
    await player.load(LoadRequest(audioSourceMessage: root([0, 1], [0, 1])));
    await Future.wait([
      player.concatenatingInsertAll(
        ConcatenatingInsertAllRequest(
          id: '',
          index: 0,
          children: [a],
          shuffleOrder: [1, 0, 2],
        ),
      ),
      player.concatenatingRemoveRange(
        ConcatenatingRemoveRangeRequest(
          id: 'nested',
          startIndex: 0,
          endIndex: 1,
          shuffleOrder: [0],
        ),
      ),
    ]);
    expect(itemIds(2), [5, 0, 2, 4]);
    expect(playlists[2].shuffleOrder, [1, 0, 2, 3]);
  });

  test('keeps adaptive transport and headers through source clipping',
      () async {
    const headers = {'Authorization': 'Bearer sample'};
    final hls = HlsAudioSourceMessage(
      id: 'hls',
      uri: 'https://example.com/stream',
      headers: headers,
    );
    final dash = DashAudioSourceMessage(
      id: 'dash',
      uri: 'https://example.com/manifest',
      headers: headers,
    );
    await player.load(LoadRequest(
      audioSourceMessage: ConcatenatingAudioSourceMessage(
        id: '',
        children: [
          ClippingAudioSourceMessage(id: 'clipped', child: hls),
          dash,
          a
        ],
        useLazyPreparation: true,
        shuffleOrder: [0, 1, 2],
      ),
    ));
    final items = playlists[0].items;
    expect(items.map((item) => item.adaptive), [true, true, false]);
    expect(items[0].headers, headers);
    expect(items[1].headers, headers);
  });

  test('routes typed events to their player and releases handlers on disposal',
      () async {
    final platform = MusaicAudioPlatform.instance;
    final second = await platform.init(InitRequest(id: 'second'));
    final listening = <String>[];
    for (final id in ['test', 'second']) {
      mock('PlayerHost.setListening.$id', (args) async {
        listening.add('$id:${(args! as List<Object?>).single}');
        return [null];
      });
    }
    final firstEvents = <PlaybackEventMessage>[];
    final subscription =
        player.playbackEventMessageStream.listen(firstEvents.add);
    final secondEvents = second.playbackEventMessageStream.toList();
    Future<ByteData?> send(String id) => messenger.handlePlatformMessage(
          '$prefix.PlayerEvents.playbackChanged.$id',
          codec.encodeMessage([
            native.PlaybackEvent(
              state: native.PlaybackState.idle,
              updateTimeMs: 123,
              positionUs: 456,
              bufferedUs: 789,
              currentIndex: 3,
              errorCode: 4,
              errorMessage: 'Decode failed',
            )
          ]),
          null,
        );
    await send('second');
    await platform.disposePlayer(DisposePlayerRequest(id: 'second'));
    final event = (await secondEvents).single;
    expect(event.processingState, ProcessingStateMessage.idle);
    expect(event.updateTime.millisecondsSinceEpoch, 123);
    expect(event.updatePosition, const Duration(microseconds: 456));
    expect(event.bufferedPosition, const Duration(microseconds: 789));
    expect(event.duration, isNull);
    expect(event.currentIndex, 3);
    expect(event.errorCode, 4);
    expect(event.errorMessage, 'Decode failed');
    expect(await send('second'), isNull);
    expect(firstEvents, isEmpty);
    await subscription.cancel();
    expect(listening, ['test:true', 'second:true', 'test:false']);
  });

  test('waits for disposal before registering a replacement with the same ID',
      () async {
    final platform = MusaicAudioPlatform.instance;
    final disposalStarted = Completer<void>();
    final disposalReply = Completer<Object?>();
    mock('PlayersHost.disposeAll', (_) {
      disposalStarted.complete();
      return disposalReply.future;
    });
    final created = <Object?>[];
    mock('PlayersHost.create', (args) async {
      created.add((args! as List<Object?>).first);
      return [null];
    });
    final disposing = platform.disposeAllPlayers(DisposeAllPlayersRequest());
    final replacement = platform.init(InitRequest(id: 'test'));
    await disposalStarted.future;
    expect(created, isEmpty);
    disposalReply.complete([null]);
    await disposing;
    expect((await replacement).id, 'test');
    expect(created, ['test']);
    mock('PlayersHost.disposeAll', (_) async => [null]);
  });

  test('preserves deferred play replies, nullable seeks and indexed errors',
      () async {
    final playReply = Completer<Object?>();
    mock('PlayerHost.play.test', (_) => playReply.future);
    mock('PlayerHost.pause.test', (_) async {
      playReply.complete([null]);
      return [null];
    });
    var finished = false;
    final playing = player.play(PlayRequest()).then((_) => finished = true);
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    await player.pause(PauseRequest());
    expect(await playing, isTrue);

    mock('PlayerHost.seek.test', (args) async {
      final target = (args! as List<Object?>).single! as native.SeekTarget;
      expect(target.index, 3);
      expect(target.positionUs, isNull);
      return [
        '4',
        'Invalid index',
        {'index': 3}
      ];
    });
    await expectLater(
        player.seek(SeekRequest(index: 3)),
        throwsA(isA<PlatformException>()
            .having((e) => e.code, 'code', '4')
            .having((e) => e.details, 'details', {'index': 3})));
  });
}
