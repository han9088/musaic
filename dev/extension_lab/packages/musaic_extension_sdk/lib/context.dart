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

  Future<bool> isSignedIn() async =>
      (await bridge.hostCall('accountStatus', '')) == 'true';

  Future<NetworkResponse> requestAuthenticated(String method, String url) =>
      _request('accountRequest', method, url);
  Future<NetworkResponse> request(String method, String url) =>
      _request('network', method, url);
  Future<NetworkResponse> _request(
    String operation,
    String method,
    String url,
  ) async {
    final data = jsonDecode(
      await bridge.hostCall(operation, jsonEncode([method, url])),
    );
    return NetworkResponse(data['status'] as int, data['body'] as String);
  }
}
