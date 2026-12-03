import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/cover_floor_lyrics/cover_floor_lyrics_view.dart';
import 'package:musaic/features/canvas/curved_wall/curved_wall_controller.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/services/music/music_provider.dart';

void main() {
  testWidgets('lyrics follow playback only in the open, visible floor', (
    tester,
  ) async {
    const size = Size(390, 844);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final transform = TransformationController();
    final wall = CurvedWallController(transform)
      ..configure(size, null)
      ..setAvailability(available: true, visible: true);
    final provider = _Player();
    final playback = AlbumPlayback()..bind(provider, []);
    addTearDown(transform.dispose);
    addTearDown(wall.dispose);
    addTearDown(provider.events.close);
    addTearDown(playback.dispose);
    void at(
      int milliseconds, {
      MusicPlaybackStatus status = MusicPlaybackStatus.playing,
      String id = '1',
    }) {
      provider.events.add((
        status: status,
        currentItem: (
          provider: 'demo',
          id: id,
          kind: MusicKind.song,
          source: MusicSource.library,
          storefront: null,
        ),
        position: Duration(milliseconds: milliseconds),
        duration: const Duration(minutes: 3),
        isPlaying: status == MusicPlaybackStatus.playing,
        isBuffering: false,
        error: null,
      ));
    }

    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
            ),
            CoverFloorLyricsView(wall: wall, playback: playback),
          ],
        ),
      ),
    );
    final first = find.text('末班车开过河岸');
    final second = find.text('你的倒影坐在对面');
    at(0);
    await tester.pump();
    expect(first, findsNothing);
    wall.beginPull();
    wall.updatePull(size.height * .25);
    await tester.pump();
    expect(first, findsNothing);
    wall.updatePull(size.height * .5);
    wall.endPull(0);
    await tester.pumpAndSettle();
    expect(first, findsOneWidget);
    expect(tester.getRect(first).bottom, lessThan(size.height / 2));
    await tester.tapAt(tester.getCenter(first));
    expect(taps, 1);
    at(4500);
    await tester.pump(const Duration(milliseconds: 200));
    expect(second, findsOneWidget);
    at(500, status: MusicPlaybackStatus.paused);
    await tester.pump(const Duration(seconds: 10));
    expect(first, findsOneWidget);
    at(9000);
    await tester.pump();
    expect(second, findsNothing);
    expect(find.byType(Text), findsNothing);
    at(44500);
    await tester.pump(const Duration(milliseconds: 200));
    expect(second, findsOneWidget);
    wall.setAvailability(available: true, visible: false);
    await tester.pump();
    expect(second, findsNothing);
    at(0, id: '2');
    wall.setAvailability(available: true, visible: true);
    await tester.pumpAndSettle();
    expect(first, findsOneWidget);
    at(40000, status: MusicPlaybackStatus.completed);
    await tester.pump();
    expect(first, findsNothing);
    at(0);
    wall.returnToFlat();
    await tester.pump();
    expect(first, findsNothing);
  });
}

class _Player extends Fake implements MusicProvider {
  final events = StreamController<MusicPlayback>.broadcast(sync: true);
  @override
  Stream<MusicPlayback> get playback => events.stream;
}
