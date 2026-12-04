import 'package:musaic_extension_api/storage.dart';
import 'package:musaic_extension_api/storage_scope.dart';
import 'package:musaic_extension_runtime/file_music_source_storage.dart';
import 'package:path_provider/path_provider.dart';

MusicSourceStorage openMusicSourceStorage(MusicSourceStorageScope scope) =>
    FileMusicSourceStorage(getApplicationSupportDirectory, scope);
