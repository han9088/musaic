import 'package:extrt/extrt.dart' as core;
import 'package:musaic_extension_api/configuration.dart';
export 'package:extrt/extrt.dart' show ExtensionSessionStore, OpenAuthorization;

const extensionRedirectUri = 'com.deskbtm.musaic.extension://oauth/callback';

extension type ExtensionAccount(core.ExtensionAccount delegate)
    implements core.ExtensionAccount {
  static Future<ExtensionAccount> open(
    String sourceId,
    ExtensionAccountConfig config,
    core.ExtensionSessionStore store,
    core.OpenAuthorization browser, {
    core.AccountTransport? transport,
    core.CookieLogin? cookieLogin,
  }) async => ExtensionAccount(
    await core.ExtensionAccount.open(
      sourceId,
      config,
      store,
      browser,
      redirectUri: Uri.parse(extensionRedirectUri),
      transport: transport,
      cookieLogin: cookieLogin,
    ),
  );
}
