import 'package:extrt_sdk/extrt_sdk.dart';

const config = ExtensionConfig(
  id: 'hello',
  name: 'Hello',
  version: '1.0.0',
  author: 'Example',
  entrypoint: 'HelloExtension',
  permissions: [
    NetworkPermission(
      origin: 'https://example.com',
      methods: [HttpMethod.get],
      paths: ['/hello'],
    ),
  ],
);
