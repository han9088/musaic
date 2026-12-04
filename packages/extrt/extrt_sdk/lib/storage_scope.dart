import 'dart:convert';

/// Constructed by the host. Guest code never supplies any of these identifiers.
final class ExtensionStorageScope {
  const ExtensionStorageScope.builtIn(this.sourceId)
    : _origin = 'builtin',
      _accountConfig = null,
      _userId = null;
  const ExtensionStorageScope.extension(this.sourceId)
    : _origin = 'extension',
      _accountConfig = null,
      _userId = null;
  const ExtensionStorageScope._(
    this._origin,
    this.sourceId,
    this._accountConfig,
    this._userId,
  );

  final String _origin, sourceId;
  final String? _accountConfig, _userId;

  ExtensionStorageScope account(String? userId, {String configuration = ''}) =>
      ExtensionStorageScope._(_origin, sourceId, configuration, userId);

  ExtensionStorageScope hostNamespace(String name) =>
      ExtensionStorageScope._('$name:$_origin', sourceId, null, null);

  bool get isExtension => _origin == 'extension';

  String get identifier =>
      jsonEncode([_origin, sourceId, _accountConfig, _userId]);
}
