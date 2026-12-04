import 'package:extrt_compiler/config_reader.dart' as core;
import 'package:musaic_extension_runtime/musaic_extension_runtime.dart';
export 'package:extrt_compiler/config_reader.dart' show parseDart;

const publicSdk = 'package:musaic_extension_sdk/musaic_extension_sdk.dart';
ExtensionConfig readConfig(String source) => core.readExtensionConfig(
  source,
  format: musaicFormat,
  sdkImport: publicSdk,
  capabilityEnum: 'MusicCapability',
);
