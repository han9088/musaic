import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:indiebase/indiebase.dart';

import '../config/env.dart';

/// Owns one lazily created Project Runtime client for the app.
class IndiebaseRuntime {
  IndiebaseRuntime._(this._baseUrl, this._apiKey, this._httpClient);

  final Uri _baseUrl;
  final String? _apiKey;
  http.Client? _httpClient;
  IndiebaseClient? _client;

  static IndiebaseRuntime? fromEnvironment({
    String baseUrl = Env.indiebaseBaseUrl,
    String? apiKey,
    http.Client? httpClient,
  }) {
    final resolvedApiKey = apiKey ?? Env.indiebaseApiKey;
    final uri = Uri.tryParse(baseUrl.replaceFirst(RegExp(r'/+$'), ''));
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty ||
        (resolvedApiKey.isEmpty &&
            uri.toString() != Env.indiebaseSandboxBaseUrl)) {
      return null;
    }
    return IndiebaseRuntime._(
      uri,
      resolvedApiKey.isEmpty ? null : resolvedApiKey,
      httpClient,
    );
  }

  String get projectEndpoint => _baseUrl.toString();

  http.Client get _http => _httpClient ??= http.Client();

  IndiebaseClient get client => _client ??= IndiebaseClient(
    baseUrl: projectEndpoint,
    apiKey: _apiKey,
    httpClient: _http,
    collectClientContext: false,
  );

  Future<String?> annualSubscriptionPrice({
    required String store,
    required String application,
    required String productId,
    required String region,
    required String locale,
    String? basePlanId,
  }) async {
    final uri = _baseUrl.replace(
      path: '${_baseUrl.path}/v1/iap/subscription-price',
      queryParameters: {
        'store': store,
        'application': application,
        'productId': productId,
        'region': region,
        'locale': locale,
        'basePlanId': ?basePlanId,
      },
    );
    final response = await _http
        .get(uri, headers: {if (_apiKey != null) 'X-Indiebase-Key': _apiKey})
        .timeout(const Duration(seconds: 4));
    if (response.statusCode != 200) return null;
    final quote = jsonDecode(utf8.decode(response.bodyBytes));
    if (quote
        case {
          'store': final String resultStore,
          'productId': final String resultProduct,
          'region': final String resultRegion,
          'localizedPrice': final String price,
        }
        when resultStore == store &&
            resultProduct == productId &&
            resultRegion == region &&
            price.trim().isNotEmpty) {
      return price;
    }
    return null;
  }

  void close() {
    _client?.close();
    _httpClient?.close();
  }
}
