import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class ExtensionSourceIcon extends StatelessWidget {
  const ExtensionSourceIcon(this.bytes, {super.key, this.size});

  final Uint8List? bytes;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final icon = bytes;
    final fallback = Icon(PhosphorIcons.puzzlePiece, size: size);
    if (icon == null) return fallback;
    final extent = size ?? IconTheme.of(context).size ?? 24;
    return Image.memory(
      icon,
      width: extent,
      height: extent,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
