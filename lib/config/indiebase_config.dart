import 'package:flutter/foundation.dart';

const indiebaseSandboxBaseUrl = 'https://indiebase-musaic.deskbtm.workers.dev';
const indiebaseBaseUrl = String.fromEnvironment(
  'MUSAIC_INDIEBASE_BASE_URL',
  defaultValue: indiebaseSandboxBaseUrl,
);
const indiebaseApiKey = String.fromEnvironment('MUSAIC_INDIEBASE_API_KEY');
const proAppleProductId = String.fromEnvironment('MUSAIC_PRO_APPLE_PRODUCT_ID');
const proPaddleOfferKey = String.fromEnvironment(
  'MUSAIC_PRO_PADDLE_OFFER_KEY',
  defaultValue: 'pro.yearly',
);
const proEntitlementKey = String.fromEnvironment(
  'MUSAIC_PRO_ENTITLEMENT_KEY',
  defaultValue: 'pro',
);

const _macOSDistribution = String.fromEnvironment('MUSAIC_MACOS_DISTRIBUTION');

enum ProPaymentChannel { apple, paddle }

ProPaymentChannel? proPaymentChannel(
  TargetPlatform platform, {
  bool isWeb = kIsWeb,
  String macOSDistribution = _macOSDistribution,
}) {
  if (isWeb) return null;
  return switch (platform) {
    TargetPlatform.iOS => ProPaymentChannel.apple,
    TargetPlatform.android ||
    TargetPlatform.windows => ProPaymentChannel.paddle,
    TargetPlatform.macOS => switch (macOSDistribution) {
      'app-store' => ProPaymentChannel.apple,
      'website' => ProPaymentChannel.paddle,
      _ => null,
    },
    _ => null,
  };
}
