part of 'ttml_lyrics.dart';

typedef _TextRun = ({String text, Duration? begin, Duration? end});

class _TtmlParser {
  static final _clock = RegExp(r'^(?:(\d+):)?(\d+):([0-5]\d(?:\.\d+)?)$');
  static final _offset = RegExp(r'^(\d+(?:\.\d+)?)(ms|s|m|h)?$');
  static final _space = RegExp(r'[ \t\r\n]+');
  final _lines = <_LineDraft>[];

  static String? _attr(XmlElement element, String name) =>
      element.attributes.where((a) => a.name.local == name).firstOrNull?.value;

  static Duration? _time(String? raw) {
    if (raw == null) return null;
    final value = raw.trim();
    final clock = _clock.firstMatch(value);
    final double seconds;
    if (clock != null) {
      seconds =
          int.parse(clock[1] ?? '0') * 3600 +
          int.parse(clock[2]!) * 60 +
          double.parse(clock[3]!);
    } else {
      final offset = _offset.firstMatch(value);
      if (offset == null) return null;
      seconds =
          double.parse(offset[1]!) *
          switch (offset[2]) {
            'ms' => .001,
            'm' => 60,
            'h' => 3600,
            _ => 1,
          };
    }
    if (!seconds.isFinite) return null;
    return Duration(
      microseconds: (seconds * Duration.microsecondsPerSecond).round(),
    );
  }

  static Duration? _end(XmlElement e, Duration? begin) {
    final duration = _time(e.getAttribute('dur'));
    return _time(e.getAttribute('end')) ??
        (duration != null && begin != null ? begin + duration : null);
  }

  TtmlLyrics parse(String source) {
    final root = XmlDocument.parse(source).rootElement;
    final body = root.childElements
        .where((e) => e.name.local == 'body')
        .firstOrNull;
    if (root.name.local != 'tt' || body == null) {
      throw const FormatException('Missing TTML body');
    }
    final declaredEnd = _end(
      body,
      _time(body.getAttribute('begin')) ?? Duration.zero,
    );
    for (final p in body.descendantElements.where((e) => e.name.local == 'p')) {
      final line = _LineDraft(p, background: _attr(p, 'role') == 'x-bg');
      final backing = <_LineDraft>[];
      final space = p.ancestors
          .whereType<XmlElement>()
          .map((e) => _attr(e, 'space'))
          .nonNulls
          .firstOrNull;
      _read(p, line, backing, preserve: space == 'preserve');
      if (line.text.isNotEmpty) _lines.add(line);
      _lines.addAll(backing.where((b) => b.text.isNotEmpty));
    }

    // Apple sidecars address a line by itunes:key. Inline annotations were
    // collected separately from the sung text and never consume beat offsets.
    final byKey = {
      for (final line in _lines)
        if (line.key != null && !line.background) line.key!: line,
    };
    for (final head in root.childElements.where(
      (e) => e.name.local == 'head',
    )) {
      for (final group in head.descendantElements) {
        final roman = group.name.local == 'transliteration';
        if (!roman && group.name.local != 'translation') continue;
        for (final item in group.childElements.where(
          (e) => e.name.local == 'text',
        )) {
          final line = byKey[_attr(item, 'for')];
          if (line == null) continue;
          (roman
              ? line.romanizations
              : line.translations)[_attr(group, 'lang') ?? ''] = item.innerText
              .trim()
              .replaceAll(_space, ' ');
        }
      }
    }
    final lines = <LyricLine>[];
    Duration? nextBegin;
    var duration = declaredEnd ?? Duration.zero;
    for (final draft in _lines.reversed) {
      final begin = draft.begin;
      final bounds = [
        if (begin != null && nextBegin != null && nextBegin > begin) nextBegin,
        ?draft.sectionEnd,
        ?declaredEnd,
      ];
      final end =
          draft.end ??
          bounds.fold<Duration?>(null, (a, b) => a == null || b < a ? b : a);
      final line = draft.finish(begin, end);
      lines.add(line);
      if (begin != null && !line.background) nextBegin = begin;
      if (begin != null && begin > duration) duration = begin;
      if (line.end case final end? when end > duration) duration = end;
    }
    final ordered = lines.reversed.toList().asMap().entries.toList();
    if (ordered.every((e) => e.value.begin != null)) {
      ordered.sort((a, b) {
        final order = a.value.begin!.compareTo(b.value.begin!);
        return order == 0 ? a.key.compareTo(b.key) : order;
      });
    }
    return TtmlLyrics._(
      List.unmodifiable(ordered.map((e) => e.value)),
      duration,
    );
  }

  void _read(
    XmlElement parent,
    _LineDraft line,
    List<_LineDraft> backing, {
    Duration? begin,
    Duration? end,
    bool preserve = false,
  }) {
    preserve = switch (_attr(parent, 'space')) {
      'preserve' => true,
      'default' => false,
      _ => preserve,
    };
    for (final node in parent.children) {
      if (node is XmlText || node is XmlCDATA) {
        final text = node is XmlText ? node.value : (node as XmlCDATA).value;
        line.add(
          preserve ? text : text.replaceAll(_space, ' '),
          begin,
          end,
          preserve: preserve,
        );
        continue;
      }
      if (node is! XmlElement) continue;
      final role = _attr(node, 'role');
      if (role == 'x-translation' || role == 'x-roman') {
        (role == 'x-roman'
            ? line.romanizations
            : line.translations)[_attr(node, 'lang') ?? ''] = node.innerText
            .trim()
            .replaceAll(_space, ' ');
        continue;
      }
      if (role == 'x-bg') {
        final bg = _LineDraft(node, background: true, parent: line);
        _read(node, bg, backing, preserve: preserve);
        backing.add(bg);
        continue;
      }
      if (const {
        'text',
        'textContainer',
        'delimiter',
      }.contains(_attr(node, 'ruby'))) {
        continue;
      }
      if (node.name.local == 'br') {
        line.add('\n', null, null, preserve: true);
        continue;
      }
      final start = _time(node.getAttribute('begin')) ?? begin;
      _read(
        node,
        line,
        backing,
        begin: start,
        end: _end(node, start) ?? end,
        preserve: preserve,
      );
    }
  }
}

class _LineDraft {
  _LineDraft(this.element, {required this.background, this.parent});
  final XmlElement element;
  final bool background;
  final _LineDraft? parent;
  final _runs = <_TextRun>[];
  bool _preserveTail = false;
  final translations = <String, String>{};
  final romanizations = <String, String>{};
  String? get key => _TtmlParser._attr(element, 'key');
  late final String text = _preserveTail ? _rawText : _rawText.trimRight();
  late final String _rawText = _runs.map((r) => r.text).join();
  Duration? get sectionEnd => element.ancestors
      .whereType<XmlElement>()
      .where((e) => e.name.local == 'div')
      .map(
        (e) => _TtmlParser._end(e, _TtmlParser._time(e.getAttribute('begin'))),
      )
      .nonNulls
      .firstOrNull;

  Duration? get begin =>
      _TtmlParser._time(element.getAttribute('begin')) ??
      _runs.map((r) => r.begin).nonNulls.firstOrNull ??
      parent?.begin;
  Duration? get end =>
      _TtmlParser._end(element, begin) ??
      _runs.where((r) => r.begin != null || r.end != null).lastOrNull?.end ??
      parent?.end;

  void add(
    String text,
    Duration? begin,
    Duration? end, {
    required bool preserve,
  }) {
    if (!preserve &&
        (_runs.isEmpty ||
            _runs.last.text.endsWith(' ') ||
            _runs.last.text.endsWith('\n'))) {
      text = text.trimLeft();
    }
    if (text.isEmpty) return;
    _preserveTail = preserve;
    if (_runs.isNotEmpty &&
        _runs.last.begin == begin &&
        _runs.last.end == end) {
      text = _runs.removeLast().text + text;
    }
    _runs.add((text: text, begin: begin, end: end));
  }

  LyricLine finish(Duration? begin, Duration? end) {
    final content = text;
    var offset = _rawText.length;
    var next = end;
    final beats = <LyricBeat>[];
    // Work backwards so a missing beat end can use the next onset.
    for (var i = _runs.length - 1; i >= 0; i--) {
      final run = _runs[i];
      final from = offset - run.text.length;
      final to = offset.clamp(0, content.length);
      final start = run.begin;
      final stop = run.end ?? next;
      if (start != null && stop != null && stop > start && to > from) {
        beats.add((from: from, to: to, begin: start, end: stop));
      }
      if (start != null) next = start;
      offset = from;
    }
    return LyricLine._(
      text: content,
      begin: begin,
      end: begin != null && end != null && end > begin ? end : null,
      beats: List.unmodifiable(beats.reversed),
      background: background,
      agent:
          _TtmlParser._attr(element, 'agent') ??
          (parent == null ? null : _TtmlParser._attr(parent!.element, 'agent')),
      translations: Map.unmodifiable(translations),
      romanizations: Map.unmodifiable(romanizations),
    );
  }
}
