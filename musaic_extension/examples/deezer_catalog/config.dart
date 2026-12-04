import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

const config = ExtensionConfig(
  id: 'deezer_catalog',
  name: 'Deezer Catalog',
  version: '1.0.0',
  author: 'Musaic Lab',
  entrypoint: 'DeezerCatalog',
  capabilities: [
    MusicCapability.albums,
    MusicCapability.artists,
    MusicCapability.playlists,
    MusicCapability.tracks,
    MusicCapability.artwork,
  ],
  permissions: [
    NetworkPermission(
      origin: 'https://api.deezer.com',
      methods: [HttpMethod.get],
      paths: [
        '/album/**',
        '/artist/**',
        '/playlist/**',
        '/track/**',
        '/chart/**',
        '/search/**',
      ],
    ),
  ],
);
