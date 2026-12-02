import 'package:musaic_extension_api/configuration.dart';
import 'artifact.dart';
import 'host.dart';

class RuntimeCapabilities {
  const RuntimeCapabilities({
    required this.asyncCalls,
    required this.streams,
    required this.cancellation,
    required this.multipleInstances,
    required this.dynamicLoading,
  });
  final bool asyncCalls,
      streams,
      cancellation,
      multipleInstances,
      dynamicLoading;
}

abstract interface class ExtensionRuntime {
  RuntimeCapabilities get capabilities;
  Future<void> initialize();
  Future<ExtensionInstance> load(
    ExtensionArtifact artifact,
    ExtensionHost host,
  );
  Future<void> unload(ExtensionInstance instance);
  Future<void> dispose();
}

abstract interface class ExtensionInstance {
  ExtensionConfig get config;
  Future<Object?> invoke(String method, [Object? argument]);
  Future<void> dispose();
}

class ExtensionRuntimeException implements Exception {
  const ExtensionRuntimeException(this.message);
  final String message;
  @override
  String toString() => 'ExtensionRuntimeException: $message';
}
