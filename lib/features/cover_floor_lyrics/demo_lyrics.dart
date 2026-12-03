import 'ttml_lyrics.dart';

final _lyrics = TtmlLyrics.parse(_source);

/// Repeat the bundled verse for tracks longer than the mock recording.
String? demoLyricAt(Duration position) {
  if (position.isNegative) return null;
  final offset = position.inMicroseconds % _lyrics.duration.inMicroseconds;
  return _lyrics.lineAt(Duration(microseconds: offset));
}

const _source = '''<?xml version="1.0" encoding="UTF-8"?>
<tt xmlns="http://www.w3.org/ns/ttml"
    xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
    xmlns:itunes="http://itunes.apple.com/lyric-ttml-extensions"
    xml:lang="zh-Hans">
  <head>
    <metadata>
      <ttm:title>末班车的窗</ttm:title>
      <ttm:agent type="person" xml:id="v1"/>
    </metadata>
  </head>
  <body dur="00:40.000">
    <div begin="00:00.000" end="00:20.000" itunes:song-part="Verse">
      <p begin="00:00.000" end="00:04.500" ttm:agent="v1">末班车开过河岸</p>
      <p begin="00:04.500" end="00:09.000" ttm:agent="v1">你的倒影坐在对面</p>
      <p begin="00:10.000" end="00:14.500" ttm:agent="v1">我在起雾的车窗</p>
      <p begin="00:14.500" end="00:20.000" ttm:agent="v1">画了半个圆</p>
    </div>
    <div begin="00:20.000" end="00:40.000" itunes:song-part="Chorus">
      <p begin="00:20.000" end="00:24.500" ttm:agent="v1">再坐一站吧</p>
      <p begin="00:24.500" end="00:29.000" ttm:agent="v1">让桥上的灯慢慢走远</p>
      <p begin="00:30.000" end="00:34.500" ttm:agent="v1">等天亮以后</p>
      <p begin="00:34.500" end="00:40.000" ttm:agent="v1">把另一半画完</p>
    </div>
  </body>
</tt>
''';
