import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';

const _channel = MethodChannel('com.deskbtm.musaic/extension_cookie_login');

Future<List<String>?> openExtensionCookieLogin(
  String id,
  CookieAccountConfig config, {
  int? fixtureProxyPort,
}) => _channel.invokeListMethod<String>('login', {
  'sourceId': id,
  'loginUrl': config.loginOrigin + config.loginPath,
  'sessionUrl': config.apiOrigin + config.sessionPath,
  'names': config.cookieNames,
  if (kDebugMode && fixtureProxyPort != null)
    'fixtureProxyPort': fixtureProxyPort,
});
