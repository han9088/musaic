import 'package:extrt_sdk/storage_scope.dart';

typedef MusicSourceStorageScope = ExtensionStorageScope;

extension MusicSourceCanvasScope on ExtensionStorageScope {
  ExtensionStorageScope get canvas => hostNamespace('canvas');
}
