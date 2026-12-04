export 'package:musaic_extension_api/storage.dart';
export 'package:musaic_extension_api/storage_scope.dart';

export 'music_source_storage_web.dart'
    if (dart.library.io) 'music_source_storage_io.dart'
    show openMusicSourceStorage;
