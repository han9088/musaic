import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/cover_floor_lyrics/cover_floor_lyrics_view.dart';
import 'package:musaic/features/cover_floor_lyrics/ttml_lyrics.dart';
import 'package:musaic/features/cover_floor_lyrics/lyrics_viewport.dart';
import 'package:musaic/features/canvas/curved_wall/curved_wall_controller.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/services/music/music_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TtmlLyrics demoLyrics;
  late TtmlLyrics scrollLyrics;
  setUpAll(() async {
    scrollLyrics = TtmlLyrics.parse(
      '<tt><body><div>'
      '${List.generate(32, (i) => '<p begin="${i}s" dur="1s">第 $i 行歌词</p>').join()}'
      '</div></body></tt>',
    );
    demoLyrics = TtmlLyrics.parse(
      await File(
        'test/features/cover_floor_lyrics/fixtures/character_timing.ttml',
      ).readAsString(),
    );
  });
  testWidgets(
    'a playing transport keeps moving across sparse and jittery position reports',
    (tester) async {
      const size = Size(390, 844);
      final transform = TransformationController();
      final wall = CurvedWallController(transform)
        ..configure(size, null)
        ..setAvailability(available: true, visible: true)
        ..beginPull()
        ..updatePull(size.height)
        ..endPull(0);
      final provider = _Player();
      final playback = AlbumPlayback()..bind(provider, []);
      addTearDown(transform.dispose);
      addTearDown(wall.dispose);
      addTearDown(provider.events.close);
      addTearDown(playback.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: CoverFloorLyricsView(
            wall: wall,
            playback: playback,
            lyrics: demoLyrics,
          ),
        ),
      );
      void report(int millis) => provider.events.add((
        status: MusicPlaybackStatus.playing,
        currentItem: (
          provider: 'demo',
          id: '1',
          kind: MusicKind.song,
          source: MusicSource.library,
          storefront: null,
        ),
        position: Duration(milliseconds: millis),
        duration: const Duration(minutes: 3),
        isPlaying: true,
        isBuffering: false,
        error: null,
      ));
      report(3000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1900));
      await tester.pump();
      final viewport = tester.widget<LyricsViewport>(
        find.byType(LyricsViewport),
      );
      expect(viewport.position.value.inMilliseconds, closeTo(4900, 17));
      expect(viewport.index, 1);

      report(4960);
      expect(viewport.position.value.inMilliseconds, closeTo(4900, 17));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(
        viewport.position.value.inMilliseconds,
        inInclusiveRange(4959, 4985),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(viewport.position.value.inMilliseconds, closeTo(5320, 17));

      report(1300);
      expect(viewport.position.value.inMilliseconds, closeTo(1300, 5));
    },
  );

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
      MusicPlaybackStatus status = MusicPlaybackStatus.paused,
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
            CoverFloorLyricsView(
              wall: wall,
              playback: playback,
              lyrics: demoLyrics,
            ),
          ],
        ),
      ),
    );
    final selected = find.byWidgetPredicate(
      (widget) => widget is Semantics && widget.properties.selected == true,
    );
    Finder singing(String line) =>
        find.descendant(of: selected, matching: find.text(line));
    final first = _line(0);
    final second = _line(1);
    final third = _line(2);
    final fourth = _line(3);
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
    expect(singing('末班车开过河岸'), findsOneWidget);
    final firstRect = tester.getRect(first);
    final fourthRect = tester.getRect(fourth);
    expect(firstRect.left, closeTo(fourthRect.left, 1));
    expect(tester.getRect(second).top, greaterThan(firstRect.bottom));
    expect(
      tester.getRect(third).top,
      greaterThan(tester.getRect(second).bottom),
    );
    expect(fourthRect.top, greaterThan(tester.getRect(third).bottom));
    expect(fourthRect.bottom, lessThan(size.height / 2));
    expect(
      tester.getRect(_line(6)).bottom,
      inExclusiveRange(size.height * .4, size.height * .5),
    );
    await tester.tapAt(tester.getCenter(first));
    expect(taps, 1);
    at(4500);
    await tester.pump(const Duration(milliseconds: 200));
    expect(singing('你的倒影坐在对面'), findsOneWidget);
    at(500, status: MusicPlaybackStatus.paused);
    await tester.pump(const Duration(seconds: 10));
    expect(singing('末班车开过河岸'), findsOneWidget);
    at(9000);
    await tester.pump();
    expect(selected, findsNothing);
    expect(second, findsOneWidget);
    expect(third, findsOneWidget);
    at(10000);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(singing('我在起雾的车窗'), findsOneWidget);
    final before = tester.getTopLeft(fourth).dy;
    at(14500);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    final during = tester.getTopLeft(fourth).dy;
    await tester.pumpAndSettle();
    final after = tester.getTopLeft(fourth).dy;
    expect(during, lessThan(before));
    expect(after, lessThan(during));
    expect(singing('画了半个圆'), findsOneWidget);
    at(39000, status: MusicPlaybackStatus.paused);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    at(40000);
    await tester.pumpAndSettle();
    expect(selected, findsNothing);
    expect(_line(8), findsNothing);
    at(4500);
    await tester.pumpAndSettle();
    expect(singing('你的倒影坐在对面'), findsOneWidget);
    wall.setAvailability(available: true, visible: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final opacity = find.ancestor(
      of: find.byType(LyricsViewport),
      matching: find.byType(Opacity),
    );
    expect(
      tester.widget<Opacity>(opacity.first).opacity,
      inExclusiveRange(0, 1),
    );
    expect(
      singing('你的倒影坐在对面'),
      findsOneWidget,
      reason: 'The album opens over lyrics that are still fading out.',
    );
    await tester.pumpAndSettle();
    expect(second, findsNothing);
    at(0, id: '2');
    wall.setAvailability(available: true, visible: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(
      tester.widget<Opacity>(opacity.first).opacity,
      inExclusiveRange(0, 1),
    );
    await tester.pumpAndSettle();
    expect(singing('末班车开过河岸'), findsOneWidget);
    at(40000, status: MusicPlaybackStatus.completed);
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    at(0);
    wall.returnToFlat();
    await tester.pump();
    expect(first, findsNothing);
  });

  testWidgets(
    'the reader follows a finger and keeps its place while the song advances',
    (tester) async {
      final position = ValueNotifier(const Duration(milliseconds: 500));
      addTearDown(position.dispose);
      Widget view(int index) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: 345,
            height: 355,
            child: LyricsViewport(
              lyrics: scrollLyrics,
              index: index,
              activeLines: {index},
              position: position,
            ),
          ),
        ),
      );
      await tester.pumpWidget(view(5));
      await tester.pumpAndSettle();
      final before = tester.getCenter(_line(5));
      final finger = await tester.startGesture(before);
      await finger.moveBy(const Offset(0, -30));
      await tester.pump();
      await finger.moveBy(const Offset(0, -55));
      await tester.pump();
      final dragged = tester.getCenter(_line(5)).dy;
      expect(dragged, lessThan(before.dy - 45));
      await tester.pumpWidget(view(6));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getCenter(_line(5)).dy, closeTo(dragged, 1));
      await finger.up();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(tester.getCenter(_line(6)).dy, closeTo(before.dy, 2));
    },
  );

  testWidgets(
    'automatic following travels through intermediate positions after skipped cues',
    (tester) async {
      final position = ValueNotifier(const Duration(milliseconds: 500));
      addTearDown(position.dispose);
      Widget view(int index) => MaterialApp(
        home: Center(
          child: SizedBox(
            width: 345,
            height: 355,
            child: LyricsViewport(
              lyrics: scrollLyrics,
              index: index,
              activeLines: {index},
              position: position,
            ),
          ),
        ),
      );
      await tester.pumpWidget(view(4));
      await tester.pumpAndSettle();
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      final from = scroll.pixels;
      await tester.pumpWidget(view(8));
      await tester.pump();
      expect(scroll.pixels, closeTo(from, .1));
      await tester.pump(const Duration(milliseconds: 160));
      final first = scroll.pixels;
      await tester.pump(const Duration(milliseconds: 160));
      final second = scroll.pixels;
      await tester.pumpAndSettle();
      expect(first, greaterThan(from));
      expect(second, greaterThan(first));
      expect(scroll.pixels, greaterThan(second));
    },
  );

  testWidgets(
    'large lyrics wrap and reduced motion follows a seek immediately',
    (tester) async {
      final position = ValueNotifier(const Duration(milliseconds: 500));
      addTearDown(position.dispose);
      Widget view(int index) => MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            textScaler: TextScaler.linear(1.8),
          ),
          child: Center(
            child: SizedBox(
              width: 245,
              height: 310,
              child: LyricsViewport(
                lyrics: demoLyrics,
                index: index,
                activeLines: {index % demoLyrics.lines.length},
                position: position,
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(view(4));
      final longLine = _line(5);
      await tester.pumpWidget(view(5));
      await tester.pump();
      final focused = tester.getRect(longLine);
      expect(focused.height, greaterThan(tester.getRect(_line(4)).height));
      expect(
        tester.getRect(find.byType(LyricsViewport)).contains(focused.center),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(longLine), focused);
      expect(tester.takeException(), isNull);
    },
  );
}

Finder _line(int index) => find.descendant(
  of: find.byKey(ValueKey(index)),
  matching: find.byType(Text),
);

class _Player extends Fake implements MusicProvider {
  final events = StreamController<MusicPlayback>.broadcast(sync: true);
  @override
  Stream<MusicPlayback> get playback => events.stream;
}
