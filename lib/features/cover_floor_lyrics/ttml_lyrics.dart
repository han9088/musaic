import 'package:xml/xml.dart';

/// A single vocal part with line timing from an Apple Music TTML document.
class TtmlLyrics {
  TtmlLyrics._(this.duration, this._lines);

  static const _namespace = 'http://www.w3.org/ns/ttml';
  static final _clock = RegExp(
    r'^(?:(\d{2,}):)?([0-5]\d):([0-5]\d)(?:\.(\d{1,3}))?$',
  );

  final Duration duration;
  final List<({Duration begin, Duration end, String text})> _lines;

  factory TtmlLyrics.parse(String source) {
    final body = XmlDocument.parse(source).rootElement
        .getElement('body', namespaceUri: _namespace);
    if (body == null) throw const FormatException('Missing TTML body');
    final duration = _time(body.getAttribute('dur'));
    if (duration == Duration.zero) {
      throw const FormatException('Empty TTML duration');
    }
    final lines = [
      for (final p in body.findAllElements('p', namespaceUri: _namespace))
        (
          begin: _time(p.getAttribute('begin')),
          end: _time(p.getAttribute('end')),
          text: p.innerText.trim().replaceAll(RegExp(r'\s+'), ' '),
        ),
    ]..sort((a, b) => a.begin.compareTo(b.begin));
    for (final line in lines) {
      if (line.end <= line.begin || line.end > duration) {
        throw const FormatException('Invalid TTML line interval');
      }
    }
    return TtmlLyrics._(duration, lines);
  }

  static Duration _time(String? value) {
    final match = _clock.firstMatch(value ?? '');
    if (match == null) throw FormatException('Invalid TTML time', value);
    return Duration(
      hours: int.parse(match[1] ?? '0'),
      minutes: int.parse(match[2]!),
      seconds: int.parse(match[3]!),
      milliseconds: int.parse((match[4] ?? '').padRight(3, '0')),
    );
  }

  String? lineAt(Duration position) {
    for (final line in _lines) {
      if (position < line.begin) break;
      if (position < line.end) return line.text;
    }
    return null;
  }
}
