import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:extrt/extrt.dart';
import 'config_reader.dart';
export 'config_reader.dart' show readExtensionConfig;

class ExtensionSources<C extends Enum> {
  ExtensionSources(this.config, this.packages, {this.iconBytes});
  final Uint8List? iconBytes;
  final ExtensionConfig<C> config;
  final Map<String, Map<String, String>> packages;
}

Future<ExtensionSources<Never>> analyzeExtension(Directory directory) =>
    analyzeSources(directory, format: defaultExtensionFormat);

Future<ExtensionSources<C>> analyzeSources<C extends Enum>(
  Directory dir, {
  required ExtensionFormat<C> format,
  String sdkImport = publicSdk,
  String? capabilityEnum,
  String lifecycleInterface = 'Extension',
  Map<String, C> capabilityMethods = const {},
  List<String> Function(ExtensionConfig<C>, Set<C>)? generateDispatch,
  List<String> sdkLibraries = const [],
  String? bridgeImport,
  String? libraryImport,
  Future<Map<String, Map<String, String>>> Function()? loadLibraries,
}) async {
  final config = readExtensionConfig(
    await File.fromUri(dir.uri.resolve('config.dart')).readAsString(),
    format: format,
    sdkImport: sdkImport,
    capabilityEnum: capabilityEnum,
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
          sdkImport,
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
  final implementations = <C>{};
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
  if (generateDispatch != null) {
    calls.addAll(generateDispatch(config, implementations));
  } else if (config.capabilities.isNotEmpty || implementations.isNotEmpty) {
    throw const FormatException(
      'Typed capabilities require a dispatch implementation',
    );
  }
  final packages = <String, Map<String, String>>{};
  for (final uri in [
    publicSdk,
    'package:extrt_sdk/configuration.dart',
    'package:extrt_sdk/context.dart',
    'package:extrt_sdk/storage.dart',
    ...sdkLibraries,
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
  if (bridgeImport != null) {
    // A branded SDK can retain its original native bridge URI in compiled packages.
    packages['extrt_sdk']!['src/bridge.dart'] =
        "import '$bridgeImport' as native;\nFuture<String> hostCall(String operation, String payload) => native.hostCall(operation, payload);";
  }
  if (needsLibraries) packages.addAll(await loadLibraries!());
  packages['guest'] = {
    'extension.dart': code,
    'main.dart':
        """
import 'dart:convert';
import '$sdkImport';
import 'extension.dart' as guest;
final instance = guest.${config.entrypoint}();
Future<void> start() async { $lifecycleInterface extension = instance; await extension.initialize(const ExtensionContext()); }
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
