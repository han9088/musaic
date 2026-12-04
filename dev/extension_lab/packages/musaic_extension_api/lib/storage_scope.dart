import 'dart:convert';

/// Constructed by the host. Guest code never supplies any of these identifiers.
final class MusicSourceStorageScope {
  const MusicSourceStorageScope.builtIn(this.sourceId)
    : _origin = 'builtin',
      _accountConfig = null,
      _userId = null;
  const MusicSourceStorageScope.extension(this.sourceId)
    : _origin = 'extension',
      _accountConfig = null,
      _userId = null;
  const MusicSourceStorageScope._(
    this._origin,
    this.sourceId,
    this._accountConfig,
    this._userId,
  );

  final String _origin, sourceId;
  final String? _accountConfig, _userId;

  MusicSourceStorageScope account(
    String? userId, {
    String configuration = '',
  }) => MusicSourceStorageScope._(_origin, sourceId, configuration, userId);

  /// Host-owned namespace separate from all guest-readable keys.
  MusicSourceStorageScope get canvas =>
      MusicSourceStorageScope._('canvas:$_origin', sourceId, null, null);

  bool get isExtension => _origin == 'extension';

  String get identifier =>
      jsonEncode([_origin, sourceId, _accountConfig, _userId]);
}
