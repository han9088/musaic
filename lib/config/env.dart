import 'package:envied/envied.dart';

part 'env.g.dart';

@Envied(path: '.env.local', inheritFrom: ['.env'], requireEnvFile: false)
abstract final class Env {
  static const String indiebaseSandboxBaseUrl =
      'https://indiebase-musaic.deskbtm.workers.dev';

  /// Audius developer app key used for catalog requests and account sign-in.
  @EnviedField(varName: 'AUDIUS_API_KEY', defaultValue: '', obfuscate: true)
  static final String audiusApiKey = _Env.audiusApiKey;

  /// Indiebase Project Runtime URL used for accounts, subscriptions, and prices.
  @EnviedField(
    varName: 'MUSAIC_INDIEBASE_BASE_URL',
    defaultValue: indiebaseSandboxBaseUrl,
  )
  static const String indiebaseBaseUrl = _Env.indiebaseBaseUrl;

  /// Client API key for the configured Indiebase Project Runtime.
  @EnviedField(
    varName: 'MUSAIC_INDIEBASE_API_KEY',
    defaultValue: '',
    obfuscate: true,
  )
  static final String indiebaseApiKey = _Env.indiebaseApiKey;

  /// Annual StoreKit subscription product ID for iOS and Mac App Store builds.
  @EnviedField(varName: 'MUSAIC_PRO_APPLE_PRODUCT_ID', defaultValue: '')
  static const String proAppleProductId = _Env.proAppleProductId;

  /// Google Play subscription product ID used to look up the localized price.
  @EnviedField(varName: 'MUSAIC_PRO_GOOGLE_PRODUCT_ID', defaultValue: '')
  static const String proGoogleProductId = _Env.proGoogleProductId;

  /// Annual Google Play base plan ID within the subscription product.
  @EnviedField(varName: 'MUSAIC_PRO_GOOGLE_BASE_PLAN_ID', defaultValue: '')
  static const String proGoogleBasePlanId = _Env.proGoogleBasePlanId;

  /// Indiebase offer key that selects the annual Paddle checkout plan.
  @EnviedField(
    varName: 'MUSAIC_PRO_PADDLE_OFFER_KEY',
    defaultValue: 'pro.yearly',
  )
  static const String proPaddleOfferKey = _Env.proPaddleOfferKey;

  /// Indiebase entitlement key that grants access to Musaic Pro.
  @EnviedField(varName: 'MUSAIC_PRO_ENTITLEMENT_KEY', defaultValue: 'pro')
  static const String proEntitlementKey = _Env.proEntitlementKey;

  /// macOS distribution channel. `app-store` selects StoreKit, `website` Paddle.
  @EnviedField(varName: 'MUSAIC_MACOS_DISTRIBUTION', defaultValue: '')
  static const String macOSDistribution = _Env.macOSDistribution;

  /// Numeric App Store Connect app ID used to open the Apple review listing.
  @EnviedField(varName: 'MUSAIC_APP_STORE_ID', defaultValue: '')
  static const String appleAppStoreId = _Env.appleAppStoreId;

  /// Recipient prefilled when someone emails a diagnostic report.
  @EnviedField(varName: 'MUSAIC_FEEDBACK_EMAIL', defaultValue: '')
  static const String feedbackEmail = _Env.feedbackEmail;
}
