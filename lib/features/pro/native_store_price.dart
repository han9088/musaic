import 'dart:ui';

import 'package:in_app_purchase/in_app_purchase.dart';
// The main plugin supplies Android Billing. These types identify the base plan.
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../services/indiebase_runtime.dart';

Future<String?> loadAnnualStorePrice(
  IndiebaseRuntime runtime,
  String productId,
  String? googleBasePlanId,
) async {
  final purchases = InAppPurchase.instance;
  final apple = googleBasePlanId == null;

  try {
    final result = await purchases
        .queryProductDetails({productId})
        .timeout(const Duration(seconds: 8));
    for (final product in result.productDetails) {
      if (product.id != productId) continue;
      if (apple && product is AppStoreProduct2Details) {
        final period = product.sk2Product.subscription?.subscriptionPeriod;
        if (period?.unit == SK2SubscriptionPeriodUnit.year &&
            period?.value == 1 &&
            product.rawPrice > 0) {
          return product.price;
        }
      } else if (!apple && product is GooglePlayProductDetails) {
        final index = product.subscriptionIndex;
        final offers = product.productDetails.subscriptionOfferDetails;
        if (index == null || offers == null) continue;
        final offer = offers[index];
        if (offer.basePlanId != googleBasePlanId || offer.offerId != null) {
          continue;
        }
        for (final phase in offer.pricingPhases) {
          if (phase.billingPeriod == 'P1Y' &&
              phase.recurrenceMode == RecurrenceMode.infiniteRecurring &&
              phase.priceAmountMicros > 0) {
            return phase.formattedPrice;
          }
        }
      }
    }
  } on Exception {
    // Indiebase can quote the product when the store's product query fails.
  }

  try {
    final region = await purchases.countryCode().timeout(
      const Duration(seconds: 2),
    );
    if (region.isNotEmpty) {
      final app = await PackageInfo.fromPlatform().timeout(
        const Duration(seconds: 2),
      );
      final price = await runtime.annualSubscriptionPrice(
        store: apple ? 'apple' : 'google',
        application: app.packageName,
        productId: productId,
        region: region.toUpperCase(),
        locale: PlatformDispatcher.instance.locale.toLanguageTag(),
        basePlanId: googleBasePlanId,
      );
      if (price != null) return price;
    }
  } on Exception {
    // Without a known storefront, an Indiebase quote could use the wrong currency.
  }

  return null;
}
