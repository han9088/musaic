enum MusicCapability {
  search,
  albums,
  tracks,
  artists,
  playlists,
  favorites,
  authentication,
  playback,
  pagedSearch,
  artwork,
}

enum HttpMethod { get, post, put, patch, delete, head }

class NetworkPermission {
  const NetworkPermission({
    required this.origin,
    required this.methods,
    required this.paths,
  });
  final String origin;
  final List<HttpMethod> methods;
  final List<String> paths;
}

class ExtensionConfig {
  const ExtensionConfig({
    required this.id,
    required this.name,
    required this.version,
    required this.author,
    required this.entrypoint,
    this.apiVersion = 1,
    this.icon,
    this.account,
    this.capabilities = const [],
    this.permissions = const [],
  });
  final String id, name, version, author, entrypoint;

  /// Optional PNG file in the same directory as config.dart.
  final String? icon;
  final int apiVersion;
  final ExtensionAccountConfig? account;
  final List<MusicCapability> capabilities;
  final List<NetworkPermission> permissions;
}

// OAuth clients are public clients. Secrets are never part of a signed package.
class ExtensionAccountConfig {
  const ExtensionAccountConfig({
    required this.apiOrigin,
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    required this.clientId,
    this.scopes = const [],
  });
  final String apiOrigin, authorizationEndpoint, tokenEndpoint, clientId;
  final List<String> scopes;
}

/// For services that issue personal access tokens outside the application.
class TokenAccountConfig extends ExtensionAccountConfig {
  const TokenAccountConfig({
    required super.apiOrigin,
    this.header = 'Authorization',
    this.scheme = 'Bearer',
  }) : super(authorizationEndpoint: '', tokenEndpoint: '', clientId: '');
  final String header, scheme;
}

/// A website session scoped to one signed API origin and named service cookies.
class CookieAccountConfig extends ExtensionAccountConfig {
  const CookieAccountConfig({
    required String apiOrigin,
    String? loginOrigin,
    required this.loginPath,
    required this.sessionPath,
    required this.cookieNames,
  }) : loginOrigin = loginOrigin ?? apiOrigin,
       super(
         apiOrigin: apiOrigin,
         authorizationEndpoint: '',
         tokenEndpoint: '',
         clientId: '',
       );
  final String loginOrigin;
  final String loginPath, sessionPath;
  final List<String> cookieNames;
}
