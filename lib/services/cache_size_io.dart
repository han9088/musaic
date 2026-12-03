import 'dart:io';

import 'package:audioplayers/audioplayers.dart' show AudioCache;
import 'package:path_provider/path_provider.dart';

Future<({int music, int artwork})?> readCacheSizes() async {
  final temporary = await getTemporaryDirectory();
  final cache = await getApplicationCacheDirectory();
  final musicDirectories = {
    for (final name in [
      'musaic_audius_audio_v1',
      'musaic_audio_cache',
      'musaic_audio_streams',
      ?AudioCache.instance.cacheId,
    ])
      '${temporary.path}/$name',
    '${cache.path}/musaic_audio_streams',
  };
  final artworkDirectories = {
    '${temporary.path}/musaicPlaybackCanvas',
    '${temporary.path}/musaic_original_artwork_v2',
    '${temporary.path}/musaic_xerox_rasters_v2',
    '${temporary.path}/musaic_xerox_rasters_v3',
    '${temporary.path}/musaic_query_artwork',
    '${cache.path}/musaic_query_artwork',
    '${cache.path}/musaic_query_desktop',
  };
  return (
    music: await _directorySize(musicDirectories),
    artwork: await _directorySize(artworkDirectories),
  );
}

Future<int> _directorySize(Set<String> directories) async {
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
