import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:extrt/extrt.dart';

const publicSdk = 'package:extrt_sdk/extrt_sdk.dart';
CompilationUnit parseDart(String text) {
  final parsed = parseString(content: text, throwIfDiagnostics: false);
  if (parsed.errors.isNotEmpty)
    throw FormatException(parsed.errors.first.toString());
  return parsed.unit;
}

ExtensionConfig<C> readExtensionConfig<C extends Enum>(
  String source, {
  required ExtensionFormat<C> format,
  required String sdkImport,
  String? capabilityEnum,
}) {
  final unit = parseDart(source);
  if (unit.directives.length != 1 ||
      unit.directives.single.toSource() != "import '$sdkImport';" &&
          unit.directives.single.toSource() != 'import "$sdkImport";' ||
      unit.declarations.length != 1) {
    throw const FormatException('Expected one SDK import and one constant');
  }
  final declaration = unit.declarations.single;
  if (declaration is! TopLevelVariableDeclaration ||
      !declaration.variables.isConst ||
      declaration.variables.variables.length != 1 ||
      declaration.variables.variables.single.name.lexeme != 'config') {
    throw const FormatException('Expected const config');
  }
  final f = _fields(
    declaration.variables.variables.single.initializer,
    'ExtensionConfig',
    {
      'id',
      'name',
      'version',
      'author',
      'entrypoint',
      'icon',
      'apiVersion',
      'capabilities',
      'permissions',
      'account',
    },
  );
  final version = f['apiVersion'];
  if (version != null && version is! IntegerLiteral)
    throw const FormatException('Expected literal API version');
  final config = ExtensionConfig<C>(
    id: _string(f['id']),
    name: _string(f['name']),
    version: _string(f['version']),
    author: _string(f['author']),
    entrypoint: _string(f['entrypoint']),
    icon: f['icon'] == null ? null : _string(f['icon']),
    apiVersion: (version as IntegerLiteral?)?.value ?? 1,
    account: f['account'] == null ? null : _account(f['account']!),
    capabilities: _list(
      f['capabilities'],
    ).map((n) => _enum(n, capabilityEnum ?? '', format.capabilities)).toList(),
    permissions: _list(f['permissions']).map((node) {
      final p = _fields(node, 'NetworkPermission', {
        'origin',
        'methods',
        'paths',
      });
      return NetworkPermission(
        origin: _string(p['origin']),
        methods: _list(
          p['methods'],
        ).map((n) => _enum(n, 'HttpMethod', HttpMethod.values)).toList(),
        paths: _list(p['paths']).map(_string).toList(),
      );
    }).toList(),
  );
  format.validateConfig(config);
  return config;
}

Map<String, Expression> _fields(
  AstNode? node,
  String type,
  Set<String> allowed,
) {
  final ArgumentList args;
  if (node is InstanceCreationExpression &&
      node.keyword?.lexeme != 'new' &&
      node.constructorName.toSource() == type) {
    args = node.argumentList;
  } else if (node is MethodInvocation &&
      node.target == null &&
      node.methodName.name == type &&
      node.typeArguments == null) {
    args = node.argumentList;
  } else {
    throw FormatException('Expected literal $type');
  }
  final fields = <String, Expression>{};
  for (final arg in args.arguments) {
    if (arg is! NamedArgument ||
        !allowed.contains(arg.name.lexeme) ||
        fields.containsKey(arg.name.lexeme))
      throw FormatException('Invalid field in $type');
    fields[arg.name.lexeme] = arg.argumentExpression;
  }
  return fields;
}

String _string(AstNode? node) {
  if (node is! SimpleStringLiteral)
    throw const FormatException('Expected string literal');
  return node.value;
}

List<AstNode> _list(AstNode? node) {
  if (node == null) return [];
  if (node is! ListLiteral || node.typeArguments != null)
    throw const FormatException('Expected untyped literal list');
  return node.elements;
}

T _enum<T extends Enum>(AstNode node, String name, List<T> values) {
  if (node is! PrefixedIdentifier || node.prefix.name != name)
    throw FormatException('Expected $name literal');
  return values.firstWhere(
    (e) => e.name == node.identifier.name,
    orElse: () => throw FormatException('Unknown $name'),
  );
}

ExtensionAccountConfig _account(Expression node) {
  final type = node is InstanceCreationExpression
      ? node.constructorName.toSource()
      : node is MethodInvocation
      ? node.methodName.name
      : '';
  if (type == 'CookieAccountConfig') {
    final fields = _fields(node, type, {
      'apiOrigin',
      'loginOrigin',
      'loginPath',
      'sessionPath',
      'cookieNames',
    });
    return CookieAccountConfig(
      apiOrigin: _string(fields['apiOrigin']),
      loginOrigin: fields['loginOrigin'] == null
          ? null
          : _string(fields['loginOrigin']),
      loginPath: _string(fields['loginPath']),
      sessionPath: _string(fields['sessionPath']),
      cookieNames: _list(fields['cookieNames']).map(_string).toList(),
    );
  }
  if (type == 'TokenAccountConfig') {
    final fields = _fields(node, type, {'apiOrigin', 'header', 'scheme'});
    return TokenAccountConfig(
      apiOrigin: _string(fields['apiOrigin']),
      header: fields['header'] == null
          ? 'Authorization'
          : _string(fields['header']),
      scheme: fields['scheme'] == null ? 'Bearer' : _string(fields['scheme']),
    );
  }
  final a = _fields(node, 'ExtensionAccountConfig', {
    'apiOrigin',
    'authorizationEndpoint',
    'tokenEndpoint',
    'clientId',
    'scopes',
  });
  return ExtensionAccountConfig(
    apiOrigin: _string(a['apiOrigin']),
    authorizationEndpoint: _string(a['authorizationEndpoint']),
    tokenEndpoint: _string(a['tokenEndpoint']),
    clientId: _string(a['clientId']),
    scopes: _list(a['scopes']).map(_string).toList(),
  );
}
