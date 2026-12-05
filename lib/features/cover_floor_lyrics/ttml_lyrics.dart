import 'dart:collection';

import 'package:xml/xml.dart';

part 'ttml_parser.dart';

/// Text offsets are UTF-16 offsets, as used by Flutter's TextSelection.
typedef LyricBeat = ({int from, int to, Duration begin, Duration end});
typedef LyricCue = ({int index, Set<int> active});

class LyricLine {
  LyricLine._({
    required this.text,
    required this.begin,
    required this.end,
    required this.beats,
    required this.background,
    required this.agent,
    required this.translations,
    required this.romanizations,
  });

  final String text;
  final Duration? begin;
  final Duration? end;
  final List<LyricBeat> beats;
  final bool background;
  final String? agent;
  final Map<String, String> translations;
  final Map<String, String> romanizations;

  String? translationFor(String language) {
    if (translations[language] case final exact?) return exact;
    final base = language.split('-').first;
    for (final entry in translations.entries) {
      if (entry.key.split('-').first == base) return entry.value;
    }
    return translations[''];
  }
}

/// One song. Timing is optional and multiple vocals may be active together.
class TtmlLyrics {
  TtmlLyrics._(this.lines, this.duration) {
    final changes = SplayTreeMap<Duration, List<({int index, bool start})>>();
    for (final (index, line) in lines.indexed) {
      final begin = line.begin;
      if (begin == null) continue;
      (changes[begin] ??= []).add((index: index, start: true));
      if (line.end case final end?) {
        (changes[end] ??= []).add((index: index, start: false));
      }
    }
    var focus = 0;
    final active = <int>{};
    for (final event in changes.entries) {
      for (final change in event.value) {
        if (change.start) {
          active.add(change.index);
        } else {
          active.remove(change.index);
        }
      }
      if (active.isNotEmpty) {
        // Keep the lead in view when a backing vocal enters over it.
        focus = active.lastWhere(
          (i) => !lines[i].background,
          orElse: () => active.last,
        );
      }
      _timeline.add((
        at: event.key,
        cue: (index: focus, active: Set.unmodifiable(active)),
      ));
    }
  }

  factory TtmlLyrics.parse(String xml) => _TtmlParser().parse(xml);
  final List<LyricLine> lines;
  final Duration duration;
  final _timeline = <({Duration at, LyricCue cue})>[];
  bool get isSynced => _timeline.isNotEmpty;

  LyricCue at(Duration position) {
    var low = 0;
    var high = _timeline.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_timeline[mid].at <= position) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low == 0
        ? (index: 0, active: const <int>{})
        : _timeline[low - 1].cue;
  }
}
