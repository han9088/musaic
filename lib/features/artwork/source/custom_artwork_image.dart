import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../storage/music/custom_artwork_store.dart';

/// Reuses the same decoded cover across canvas tiles and the Android atlas.
final class CustomArtworkImage extends ImageProvider<CustomArtworkImage> {
  const CustomArtworkImage(this._store, this._id, this._revision);

  final CustomArtworkStore _store;
  final String _id;
  final int _revision;

  @override
  Future<CustomArtworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    CustomArtworkImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: key._decode(decode), scale: 1);

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async {
    final bytes = await _store.read(_id, _revision);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Saved artwork revision is no longer available');
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  bool operator ==(Object other) =>
      other is CustomArtworkImage &&
      identical(other._store, _store) &&
      other._id == _id &&
      other._revision == _revision;

  @override
  int get hashCode => Object.hash(_store, _id, _revision);
}
