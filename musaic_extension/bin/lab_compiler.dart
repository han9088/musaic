import 'dart:io';
import 'dart:isolate';
import 'package:musaic_extension_compiler/musaic_extension_compiler.dart';

/// 只向扩展编译器提供审阅过的纯 Dart 文件；实际 SDK 文件直接来自仓库的 path 依赖。
Future<ExtensionSources> labSources(Directory directory) async {
  const support = 'audius_extension_support';
  const sourceFiles = [
    'src/apis/tracks_api.dart',
    'src/audius_stream.dart',
    'src/json_utils.dart',
    'src/models.dart',
    'src/audius_response.dart',
    'src/api_utils.dart',
  ];
  Future<String> readPackage(String name, String path) async {
    final uri = await Isolate.resolvePackageUri(
      Uri.parse('package:$name/$path'),
    );
    if (uri == null) throw StateError('Missing package $name');
    return File.fromUri(uri).readAsString();
  }

  return analyzeExtension(
    directory,
    libraryImport: 'package:$support/$support.dart',
    loadLibraries: () async => {
      support: {'$support.dart': await readPackage(support, '$support.dart')},
      'audius_sdk': {
        for (final path in sourceFiles)
          path: await readPackage('audius_sdk', path),
        'src/audius_transport.dart': """
import 'audius_stream.dart';
abstract interface class AudiusTransport {
  Map<String,String> get headers;
  Map<String,String> get streamHeaders;
  Uri buildUri(String path,{Map<String,Object?> query=const {}});
  Future<Map<String,Object?>> getJson(String path,{Map<String,Object?> query=const {}});
  Future<Uri> resolveStream(AudiusStream stream);
  void close();
}
""",
      },
    },
  );
}
