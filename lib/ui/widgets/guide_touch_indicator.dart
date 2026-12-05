import 'package:flutter/widgets.dart';

class GuideTouchIndicator extends StatelessWidget {
  const GuideTouchIndicator({super.key, this.overArtwork = false});

  static const diameter = 24.0;
  final bool overArtwork;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: diameter,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: overArtwork ? const Color(0xE6FFFFFF) : const Color(0x4DFFFFFF),
        shape: BoxShape.circle,
        boxShadow: overArtwork
            ? const [BoxShadow(color: Color(0x66000000), blurRadius: 4)]
            : null,
      ),
    ),
  );
}
