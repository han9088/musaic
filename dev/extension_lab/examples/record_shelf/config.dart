import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

const config = ExtensionConfig(
  id: 'record_shelf',
  name: 'Record Shelf',
  version: '1.0.0',
  author: 'Musaic Lab',
  entrypoint: 'RecordShelf',
  capabilities: [
    MusicCapability.albums,
    MusicCapability.artists,
    MusicCapability.playlists,
    MusicCapability.tracks,
    MusicCapability.artwork,
    MusicCapability.authentication,
  ],
  permissions: [
    NetworkPermission(
      origin: 'https://records.example.org',
      methods: [HttpMethod.get],
      paths: ['/v1/**'],
    ),
  ],
  account: ExtensionAccountConfig(
    apiOrigin: 'https://records.example.org',
    authorizationEndpoint: 'https://records.example.org/oauth/authorize',
    tokenEndpoint: 'https://records.example.org/oauth/token',
    clientId: 'musaic-record-shelf',
    scopes: ['library.read'],
  ),
);
