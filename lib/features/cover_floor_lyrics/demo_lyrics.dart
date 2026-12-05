import 'package:flutter/services.dart';

import '../../services/music/demo_music_provider.dart';
import '../../services/music/music_models.dart';
import 'ttml_lyrics.dart';

bool hasDemoLyrics(MusicReference track) =>
    track == DemoMusicProvider.lyricsTrack;

Future<TtmlLyrics> loadDemoLyrics() => rootBundle.loadStructuredData(
  'assets/lyrics/su_san/su_san.ttml',
  (source) async => TtmlLyrics.parse(source),
);
