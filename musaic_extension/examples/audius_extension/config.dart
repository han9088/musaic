import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

const config = ExtensionConfig(
  id: 'audius',
  name: 'Audius',
  icon: 'icon.png',
  version: '1.0.0',
  author: 'Musaic Lab',
  entrypoint: 'AudiusExtension',
  capabilities: [
    MusicCapability.search,
    MusicCapability.pagedSearch,
    MusicCapability.playback,
  ],
  permissions: [
    NetworkPermission(
      origin: 'https://api.audius.co',
      methods: [HttpMethod.get],
      paths: ['/v1/tracks/**'],
    ),
    NetworkPermission(
      origin: 'https://creatornode.audius.co',
      methods: [HttpMethod.get],
      paths: ['/tracks/cidstream/**'],
    ),
    NetworkPermission(
      origin:
          'https://validator.eeba4a6ca56a0d87af802270217c2a51.r2.cloudflarestorage.com',
      methods: [HttpMethod.get],
      paths: ['/**'],
    ),
  ],
);
