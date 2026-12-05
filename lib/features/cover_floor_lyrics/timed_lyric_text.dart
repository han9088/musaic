import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'ttml_lyrics.dart';

/// The sung ink and both layers of its halo share one frame of glyph geometry.
class TimedLyricText extends StatefulWidget {
  const TimedLyricText({super.key, required this.line, required this.position});
  final LyricLine line;
  final ValueListenable<Duration> position;

  @override
  State<TimedLyricText> createState() => _TimedLyricTextState();
}

class _TimedLyricTextState extends State<TimedLyricText> {
  final _text = TextPainter();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);
    final em = scaler.scale(style.fontSize ?? 24);
    _text
      ..text = TextSpan(
        text: widget.line.text,
        style: style.copyWith(color: Colors.white),
      )
      ..textScaler = scaler
      ..textDirection = Directionality.of(context)
      ..locale = Localizations.maybeLocaleOf(context);
    final ink = CustomPaint(
      painter: _SungInk(_text, widget.line, widget.position, em * .65),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Diffuse the already-revealed strokes so the light can extend past
        // the text box without lighting the rest of the line.
        for (final sigma in [em * .55, em * .17])
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: sigma,
                sigmaY: sigma,
                tileMode: TileMode.decal,
              ),
              child: ink,
            ),
          ),
        Text(
          widget.line.text,
          style: style.copyWith(color: const Color(0x91FFFFFF)),
        ),
        Positioned.fill(child: ink),
      ],
    );
  }
}

class _SungInk extends CustomPainter {
  _SungInk(this.text, this.line, this.position, this.feather)
    : super(repaint: position);
  final TextPainter text;
  final LyricLine line;
  final ValueListenable<Duration> position;
  final double feather;
  final _layer = Paint();
  final _erase = Paint()..blendMode = BlendMode.dstOut;
  Size? _size;
  Duration? _time;
  List<List<TextBox>> _runs = const [];
  Path _sung = Path();
  final _fades = <({Rect rect, ui.Shader shader})>[];

  void _prepare(Size size, Duration time) {
    if (_size == size && _time == time) return;
    if (_size != size) {
      text.layout(maxWidth: size.width);
      _runs = [
        for (final beat in line.beats)
          text.getBoxesForSelection(
            TextSelection(baseOffset: beat.from, extentOffset: beat.to),
          ),
      ];
      _size = size;
    }
    _time = time;
    _sung = Path();
    _fades.clear();
    for (var i = 0; i < _runs.length; i++) {
      final beat = line.beats[i];
      if (time <= beat.begin) continue;
      final boxes = _runs[i];
      if (time >= beat.end) {
        for (final box in boxes) {
          _sung.addRect(box.toRect());
        }
        continue;
      }
      final width = boxes.fold(0.0, (sum, box) => sum + box.right - box.left);
      if (width <= 0) continue;
      final progress =
          (time - beat.begin).inMicroseconds /
          (beat.end - beat.begin).inMicroseconds;
      final softness = math.min(feather, width);
      // The leading edge enters at the onset and the trailing edge exits at
      // the end. A long note therefore fills continuously until its release.
      final front = (width + softness) * progress;
      var walked = 0.0;
      for (final box in boxes) {
        final rect = box.toRect();
        final head = front - walked;
        if (head <= 0) break;
        _sung.addRect(rect);
        if (head - softness < rect.width) {
          double x(double distance) => box.direction == TextDirection.rtl
              ? rect.right - distance
              : rect.left + distance;
          _fades.add((
            rect: rect,
            shader: ui.Gradient.linear(
              Offset(x(head - softness), rect.top),
              Offset(x(head), rect.top),
              const [Colors.transparent, Colors.white],
            ),
          ));
        }
        walked += rect.width;
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    _prepare(size, position.value);
    canvas.save();
    canvas.clipPath(_sung);
    if (_fades.isNotEmpty) canvas.saveLayer(_sung.getBounds(), _layer);
    text.paint(canvas, Offset.zero);
    if (_fades.isNotEmpty) {
      for (final fade in _fades) {
        canvas.drawRect(fade.rect, _erase..shader = fade.shader);
      }
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SungInk oldDelegate) => true;
}
