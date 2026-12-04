import 'dart:convert';
import 'src/bridge.dart' as bridge;
import 'storage.dart';

abstract interface class Extension {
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
  ExtensionStorage get storage => const _LocalStorage(false);
  ExtensionStorage get accountStorage => const _LocalStorage(true);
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

class _LocalStorage implements ExtensionStorage {
  const _LocalStorage(this.account);
  final bool account;
  @override
  Future<Object?> read(String key) async => jsonDecode(
    await bridge.hostCall('storageRead', jsonEncode([account, key])),
  );
  @override
  Future<void> write(String key, Object? value) async {
    await bridge.hostCall('storageWrite', jsonEncode([account, key, value]));
  }

  @override
  Future<void> remove(String key) async {
    await bridge.hostCall('storageRemove', jsonEncode([account, key]));
  }

  @override
  Future<List<String>> keys() async => List<String>.from(
    jsonDecode(await bridge.hostCall('storageKeys', jsonEncode([account])))
        as List,
  );
}
