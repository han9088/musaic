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
    this.capabilities = const [],
    this.permissions = const [],
  });
  final String id, name, version, author, entrypoint;
  final int apiVersion;
  final List<MusicCapability> capabilities;
  final List<NetworkPermission> permissions;
}
