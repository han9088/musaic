import 'dart:io';

import 'package:audioplayers/audioplayers.dart' show AudioCache;
import 'package:path_provider/path_provider.dart';

Future<int?> readCacheSize() async {
  final temporary = await getTemporaryDirectory();
  final cache = await getApplicationCacheDirectory();
  final directories = {
    for (final name in [
      'musaic_original_artwork_v2',
      'musaic_xerox_rasters_v2',
      'musaic_audius_audio_v1',
      'musaic_audio_cache',
      'musaic_audio_streams',
      'musaic_query_artwork',
      if (AudioCache.instance.cacheId case final id?) id,
    ])
      '${temporary.path}/$name',
    '${cache.path}/musaic_query_artwork',
    '${cache.path}/musaic_query_desktop',
  };

  var bytes = 0;
  for (final path in directories) {
    final directory = Directory(path);
    if (!await directory.exists()) continue;
    try {
      await for (final entry in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entry is! File) continue;
        final stat = await entry.stat();
        if (stat.type == FileSystemEntityType.file) bytes += stat.size;
      }
    } on FileSystemException {
      // A cache can be removed while its directory is being counted.
      if (await directory.exists()) rethrow;
    }
  }
  return bytes;
}
