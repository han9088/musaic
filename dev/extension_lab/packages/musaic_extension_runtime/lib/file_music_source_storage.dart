import 'dart:io';
import 'package:extrt/file_storage.dart';
import 'package:musaic_extension_api/storage_scope.dart';

final class FileMusicSourceStorage extends FileExtensionStorage {
  FileMusicSourceStorage(
    Future<Directory> Function() root,
    MusicSourceStorageScope scope,
  ) : super(root, scope, directoryName: 'music_source_data');
}
