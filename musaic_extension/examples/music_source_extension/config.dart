import 'package:musaic_extension_sdk/musaic_extension_sdk.dart';

const config = ExtensionConfig(
  id: 'catalog_music',
  name: 'Catalog Music',
  version: '1.0.0',
  author: 'Musaic Lab',
  entrypoint: 'CatalogExtension',
  capabilities: [MusicCapability.search],
  permissions: [
    NetworkPermission(
      origin: 'https://example.com',
      methods: [HttpMethod.get],
      paths: ['/'],
    ),
  ],
);
