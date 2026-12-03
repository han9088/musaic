import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

const config = ExtensionConfig(
  id: 'record_shelf_cookie',
  name: 'Record Shelf Web',
  version: '1.1.0',
  author: 'Musaic Lab',
  entrypoint: 'ShelfWeb',
  capabilities: [MusicCapability.playlists, MusicCapability.authentication],
  permissions: [
    NetworkPermission(
      origin: 'https://api.records.example.org',
      methods: [HttpMethod.get],
      paths: ['/web/session/**'],
    ),
  ],
  account: CookieAccountConfig(
    apiOrigin: 'https://api.records.example.org',
    loginOrigin: 'https://accounts.records.example.org',
    loginPath: '/web/login',
    sessionPath: '/web/session/me',
    cookieNames: ['shelf_session'],
  ),
);
