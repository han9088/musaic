import 'package:extrt_sdk/configuration.dart';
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

abstract interface class ExtensionRuntime<C extends Enum> {
  RuntimeCapabilities get capabilities;
  Future<void> initialize();
  Future<ExtensionInstance<C>> load(
    ExtensionArtifact<C> artifact,
    ExtensionHost<C> host,
  );
  Future<void> unload(ExtensionInstance<C> instance);
  Future<void> dispose();
}

abstract interface class ExtensionInstance<C extends Enum> {
  ExtensionConfig<C> get config;
  Future<Object?> invoke(String method, [Object? argument]);
  Future<void> dispose();
}

class ExtensionRuntimeException implements Exception {
  const ExtensionRuntimeException(this.message);
  final String message;
  @override
  String toString() => 'ExtensionRuntimeException: $message';
}
