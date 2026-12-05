import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show RenderParagraph, RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/cover_floor_lyrics/demo_lyrics.dart';
import 'package:musaic/features/cover_floor_lyrics/timed_lyric_text.dart';
import 'package:musaic/features/cover_floor_lyrics/ttml_lyrics.dart';
import 'package:musaic/services/music/demo_music_provider.dart';
import 'package:musaic/services/music/music_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only the matching demo recording uses these lyrics', () {
    expect(hasDemoLyrics(DemoMusicProvider.lyricsTrack), isTrue);
    MusicReference apple(String id, MusicSource source) => (
      provider: 'apple_music',
      id: id,
      kind: MusicKind.song,
      source: source,
      storefront: 'us',
    );
    expect(hasDemoLyrics(apple('1553485031', MusicSource.catalog)), isFalse);
    expect(hasDemoLyrics(apple('1553485032', MusicSource.catalog)), isFalse);
    expect(hasDemoLyrics(apple('1553485031', MusicSource.library)), isFalse);
  });
  test(
    'the bundled recording has distinct vocal entrances and a finite outro',
    () async {
      final song = await loadDemoLyrics();
      expect(song.duration, const Duration(milliseconds: 49537));
      expect(song.lines, hasLength(8));
      expect(song.lines.expand((line) => line.beats), hasLength(62));
      expect(song.at(const Duration(seconds: 7)).active, isEmpty);
      final first = song.lines.first;
      expect(song.at(first.begin!).active, {0});
      expect(first.beats.first.end, const Duration(milliseconds: 8130));
      expect(first.beats.last.end, const Duration(milliseconds: 12234));
      expect(song.at(song.lines.last.end!).active, isEmpty);
      expect(song.at(song.duration).index, 7);
      expect(first.beats.first.begin, const Duration(milliseconds: 7410));
      expect(song.lines[2].text, '未曾开言我心内惨，');
      expect(song.lines[2].beats[4].begin, const Duration(milliseconds: 19109));
      expect(
        song.lines.last.beats.last.begin,
        const Duration(milliseconds: 40375),
      );
    },
  );

  test(
    'keeps line-only and static lyrics at their supplied timing precision',
    () {
      final staticSong = TtmlLyrics.parse(
        '<tt><body><div><p>甲</p><p>乙</p></div></body></tt>',
      );
      expect(staticSong.isSynced, isFalse);
      expect(staticSong.lines.map((l) => l.text), ['甲', '乙']);
      final song = TtmlLyrics.parse('''
      <tt><body><div end="8s">
        <p begin="00:00:01.200">long first line</p>
        <p begin="00:05.100">second</p>
      </div></body></tt>''');
      expect(song.lines.first.beats, isEmpty);
      expect(song.lines.first.end, const Duration(milliseconds: 5100));
      expect(song.at(const Duration(seconds: 7)).active, {1});
      expect(song.at(const Duration(seconds: 8)).active, isEmpty);
    },
  );

  test('separates overlapping voices, annotations, ruby and UTF-16 ranges', () {
    final song = TtmlLyrics.parse('''
      <t:tt xmlns:t="http://www.w3.org/ns/ttml" xmlns:m="urn:metadata" xmlns:i="urn:itunes" xmlns:s="urn:styling">
        <t:head><t:metadata><i:translation xml:lang="en"><i:text for="L1">translation</i:text></i:translation></t:metadata></t:head>
        <t:body><t:div>
          <t:p begin="500ms" dur="6s" i:key="L1" m:agent="a"><t:span begin="0.5" end="0.7">🎵</t:span> <t:span begin="2s" end="5s"><t:span s:ruby="base">唱</t:span><t:span s:ruby="text">chàng</t:span></t:span>!<t:span m:role="x-roman">chàng</t:span><t:span m:role="x-bg"><t:span begin="1" end="3">和</t:span></t:span></t:p>
          <t:p begin="2.5" end="4" m:agent="b">other lead</t:p>
        </t:div></t:body>
      </t:tt>''');
    final lead = song.lines.first;
    expect(lead.text, '🎵 唱!');
    expect(lead.beats.map((b) => (b.from, b.to)), [(0, 2), (3, 4)]);
    expect(lead.translationFor('en-US'), 'translation');
    expect(lead.romanizations.values.single, 'chàng');
    expect(song.lines[1].background, isTrue);
    expect(song.lines[1].agent, 'a');
    expect(song.at(const Duration(seconds: 2)).active, {0, 1});
    expect(song.at(const Duration(seconds: 2)).index, 0);
    expect(song.at(const Duration(milliseconds: 2600)).index, 2);
    expect(song.at(const Duration(seconds: 4)).index, 0);
  });

  testWidgets(
    'the rendered white sweep has intermediate brightness and keeps sung letters lit',
    (tester) async {
      final song = TtmlLyrics.parse(
        '<tt><body><p begin="0" end="4"><span begin="0" end="0.2">A</span>'
        '<span begin="1" end="3">B</span><br/><span begin="3.5" end="4">C</span></p></body></tt>',
      );
      final position = ValueNotifier(Duration.zero);
      addTearDown(position.dispose);
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: DefaultTextStyle(
              style: const TextStyle(
                fontFamily: 'Ahem',
                fontSize: 40,
                height: 1,
              ),
              child: RepaintBoundary(
                key: key,
                child: ColoredBox(
                  color: Colors.black,
                  child: TimedLyricText(
                    line: song.lines.single,
                    position: position,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(TimedLyricText),
          matching: find.byType(RichText),
        ),
      );
      Offset center(int offset) => paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: offset, extentOffset: offset + 1),
          )
          .single
          .toRect()
          .center;
      final points = [center(0), center(1), center(3)];
      expect(points.last.dy, greaterThan(points.first.dy));
      Future<List<int>> brightness(int millis) async {
        position.value = Duration(milliseconds: millis);
        await tester.pump();
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final rgba = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            return [
              for (final p in points)
                rgba.getUint8(4 * (p.dy.floor() * image.width + p.dx.floor())),
            ];
          } finally {
            image.dispose();
          }
        }))!;
      }

      final unlit = await brightness(0);
      final gap = await brightness(800);
      expect(gap.first, greaterThan(245));
      expect(gap[1], lessThan(180));
      final ramp = <int>[];
      for (var millis = 1700; millis <= 2300; millis += 100) {
        final rgb = await brightness(millis);
        expect(rgb.first, greaterThan(245));
        expect(rgb.last, lessThan(180));
        ramp.add(rgb[1]);
      }
      for (var i = 1; i < ramp.length; i++) {
        expect(
          ramp[i],
          greaterThan(ramp[i - 1]),
          reason: 'brightness over the held note: $ramp',
        );
      }
      final held = await brightness(3100);
      expect(held[1], greaterThan(245));
      expect(held[2], lessThan(180));
      expect((await brightness(3990)).last, greaterThan(245));
      expect(await brightness(0), unlit);
    },
  );
}
