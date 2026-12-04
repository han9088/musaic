import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:musaic_extension_api/configuration.dart';
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart'
    show maxSourceIconBytes, validateSourceIcon;
import 'config_reader.dart';
export 'config_reader.dart' show readConfig;

class ExtensionSources {
  ExtensionSources(this.config, this.packages, {this.iconBytes});
  final Uint8List? iconBytes;
  final ExtensionConfig config;
  final Map<String, Map<String, String>> packages;
}

Future<ExtensionSources> analyzeExtension(
  Directory dir, {
  String? libraryImport,
  Future<Map<String, Map<String, String>>> Function()? loadLibraries,
}) async {
  final config = readConfig(
    await File.fromUri(dir.uri.resolve('config.dart')).readAsString(),
  );
  final iconBytes = config.icon == null
      ? null
      : await _readIcon(dir, config.icon!);
  final code = await File.fromUri(
    dir.uri.resolve('extension.dart'),
  ).readAsString();
  final unit = parseDart(code);
  var needsLibraries = false;
  for (final directive in unit.directives) {
    if (directive is! ImportDirective ||
        directive.configurations.isNotEmpty ||
        !{
          publicSdk,
          'dart:convert',
          'dart:math',
          if (libraryImport != null && loadLibraries != null) libraryImport,
        }.contains(directive.uri.stringValue)) {
      throw const FormatException('Unsupported extension import');
    }
    if (directive.uri.stringValue == libraryImport) needsLibraries = true;
  }
  unit.accept(_GuestSyntax());
  final classes = unit.declarations.whereType<ClassDeclaration>().where(
    (c) => c.namePart.toSource() == config.entrypoint,
  );
  if (classes.length != 1)
    throw const FormatException('Expected declared extension entry class');
  final entry = classes.single;
  final methods = (entry.body as BlockClassBody).members
      .whereType<MethodDeclaration>();
  final calls = <String>[];
  final implementations = <MusicCapability>{};
  const capabilityMethods = {
    'search': MusicCapability.search,
    'searchPage': MusicCapability.pagedSearch,
    'resolve': MusicCapability.playback,
    'queryAlbums': MusicCapability.albums,
    'queryArtists': MusicCapability.artists,
    'queryPlaylists': MusicCapability.playlists,
    'queryArtwork': MusicCapability.artwork,
    'queryTracks': MusicCapability.tracks,
    'currentUser': MusicCapability.authentication,
  };
  for (final m in methods) {
    final name = m.name.lexeme;
    if (name.startsWith('_') ||
        m.isStatic ||
        m.isGetter ||
        m.isSetter ||
        {'initialize', 'dispose'}.contains(name))
      continue;
    final capability = capabilityMethods[name];
    if (capability != null) {
      implementations.add(capability);
      continue;
    }
    final params = m.parameters?.parameters;
    if (params == null ||
        params.length > 1 ||
        params.any(
          (p) => p.isNamed || p.isOptional || p.type?.toSource() != 'String',
        )) {
      throw FormatException('Unsupported exported method signature: $name');
    }
    calls.add(
      "case '$name': return await instance.$name(${params.isEmpty ? '' : 'value as String'});",
    );
  }
  final declared = config.capabilities.toSet();
  if (!declared.containsAll(implementations) ||
      !implementations.containsAll(declared) ||
      declared.contains(MusicCapability.pagedSearch) &&
          !declared.contains(MusicCapability.search)) {
    throw const FormatException(
      'Capability declaration does not match exported methods',
    );
  }
  if (declared.contains(MusicCapability.search))
    calls.add(
      "case 'search': return (await (instance as SearchCapability).search(value as String)).toWire();",
    );
  if (declared.contains(MusicCapability.pagedSearch))
    calls.add(
      "case 'searchPage': return (await (instance as PagedSearchCapability).searchPage(SearchPageRequest.fromWire(value))).toWire();",
    );
  if (declared.contains(MusicCapability.playback))
    calls.add(
      "case 'resolve': return (await (instance as PlaybackCapability).resolve(ResourceId.fromWire('${config.id}',MusicResourceKind.track,value))).toWire();",
    );
  for (final (capability, type, kind) in [
    (MusicCapability.albums, 'Albums', 'album'),
    (MusicCapability.artists, 'Artists', 'artist'),
    (MusicCapability.playlists, 'Playlists', 'playlist'),
    (MusicCapability.artwork, 'Artwork', 'artwork'),
    (MusicCapability.tracks, 'Tracks', 'track'),
  ]) {
    if (declared.contains(capability)) {
      calls.add(
        "case 'query$type': return catalogPageToWire(await (instance as ${type}Capability).query$type(CatalogQuery.fromWire('${config.id}',MusicResourceKind.$kind,value)));",
      );
    }
  }
  if (declared.contains(MusicCapability.authentication)) {
    calls.add(
      "case 'currentUser': return (await (instance as AccountCapability).currentUser()).toWire();",
    );
  }
  final packages = <String, Map<String, String>>{};
  for (final uri in [
    publicSdk,
    'package:musaic_extension_sdk/context.dart',
    'package:musaic_extension_api/musaic_extension_api.dart',
    'package:musaic_extension_api/music.dart',
    'package:musaic_extension_api/storage.dart',
    'package:musaic_extension_api/playlist.dart',
    'package:musaic_extension_api/canvas.dart',
    'package:musaic_extension_api/catalog.dart',
    'package:musaic_extension_api/configuration.dart',
  ]) {
    final name = Uri.parse(uri);
    final resolved = await Isolate.resolvePackageUri(name);
    if (resolved == null) throw StateError('Missing SDK $uri');
    (packages[name.pathSegments.first] ??= {})[name.pathSegments
        .skip(1)
        .join('/')] = await File.fromUri(
      resolved,
    ).readAsString();
  }
  if (needsLibraries) packages.addAll(await loadLibraries!());
  packages['guest'] = {
    'extension.dart': code,
    'main.dart':
        """
import 'dart:convert';
import '$publicSdk';
import 'extension.dart' as guest;
final instance = guest.${config.entrypoint}();
Future<void> start() async { MusicSourceExtension extension = instance; await extension.initialize(const ExtensionContext()); }
Future<void> stop() async { await instance.dispose(); }
Future<String> invoke(String method, String payload) async => jsonEncode(await dispatch(method,jsonDecode(payload)));
Future<Object?> dispatch(String method, Object? value) async {
  switch(method){${calls.join('\n')} default: throw UnsupportedError(method);}
}
""",
  };
  return ExtensionSources(config, packages, iconBytes: iconBytes);
}

Future<Uint8List> _readIcon(Directory dir, String name) async {
  final file = File.fromUri(dir.uri.resolve(name));
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw FormatException('Expected a local PNG icon file: $name');
  }
  final handle = await file.open();
  try {
    final bytes = await handle.read(maxSourceIconBytes + 1);
    validateSourceIcon(bytes);
    return bytes;
  } finally {
    await handle.close();
  }
}

class _GuestSyntax extends RecursiveAstVisitor<void> {
  @override
  void visitAnnotation(Annotation node) {
    if (node.toSource() != '@override')
      throw const FormatException('Unsupported annotation');
  }

  @override
  void visitCompilationUnit(CompilationUnit node) {
    for (var token = node.beginToken; !token.isEof; token = token.next!) {
      if (token.lexeme == 'external' || token.lexeme == 'native')
        throw const FormatException('External declaration forbidden');
    }
    super.visitCompilationUnit(node);
  }
}
