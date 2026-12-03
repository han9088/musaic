import 'package:http/http.dart' as http;
import 'package:indiebase/indiebase.dart';

import '../config/indiebase_config.dart';

/// Owns one lazily created Project Runtime client for the app.
class IndiebaseRuntime {
  IndiebaseRuntime._(this._baseUrl, this._apiKey, this._httpClient);

  final Uri _baseUrl;
  final String? _apiKey;
  http.Client? _httpClient;
  IndiebaseClient? _client;

  static IndiebaseRuntime? fromEnvironment({
    String baseUrl = indiebaseBaseUrl,
    String apiKey = indiebaseApiKey,
    http.Client? httpClient,
  }) {
    final uri = Uri.tryParse(baseUrl.replaceFirst(RegExp(r'/+$'), ''));
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty ||
        (apiKey.isEmpty && uri.toString() != indiebaseSandboxBaseUrl)) {
      return null;
    }
    return IndiebaseRuntime._(uri, apiKey.isEmpty ? null : apiKey, httpClient);
  }

  String get projectEndpoint => _baseUrl.toString();

  http.Client get _http => _httpClient ??= http.Client();

  IndiebaseClient get client => _client ??= IndiebaseClient(
    baseUrl: projectEndpoint,
    apiKey: _apiKey,
    httpClient: _http,
    collectClientContext: false,
  );

  void close() {
    _client?.close();
    _httpClient?.close();
  }
}
