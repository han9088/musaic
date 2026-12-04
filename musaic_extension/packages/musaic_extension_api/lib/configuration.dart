import 'package:extrt_sdk/configuration.dart' as core;
export 'package:extrt_sdk/configuration.dart' hide ExtensionConfig;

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

typedef ExtensionConfig = core.ExtensionConfig<MusicCapability>;
