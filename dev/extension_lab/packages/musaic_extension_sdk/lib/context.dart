import 'dart:convert';
import 'src/bridge.dart' as bridge;

abstract interface class MusicSourceExtension {
  Future<void> initialize(ExtensionContext context);
  Future<void> dispose();
}

class NetworkResponse {
  const NetworkResponse(this.status, this.body);
  final int status;
  final String body;
}

class ExtensionContext {
  const ExtensionContext();
  Future<String> getPlatformInfo() => bridge.hostCall('platform', '');
  Future<void> log(String message) async {
    await bridge.hostCall('log', message);
  }

  Future<NetworkResponse> request(String method, String url) async {
    final data = jsonDecode(
      await bridge.hostCall('network', jsonEncode([method, url])),
    );
    return NetworkResponse(data['status'] as int, data['body'] as String);
  }
}
