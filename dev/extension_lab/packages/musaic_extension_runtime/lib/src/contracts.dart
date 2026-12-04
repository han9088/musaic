import 'package:extrt/extrt.dart' as core;
import 'package:musaic_extension_api/configuration.dart';
export 'package:extrt/extrt.dart'
    show RuntimeCapabilities, ExtensionRuntimeException;

typedef ExtensionRuntime = core.ExtensionRuntime<MusicCapability>;
typedef ExtensionInstance = core.ExtensionInstance<MusicCapability>;
