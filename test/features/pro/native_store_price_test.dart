import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:musaic/features/pro/native_store_price.dart';
import 'package:musaic/features/pro/pro_billing.dart';
import 'package:musaic/services/indiebase_runtime.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('App Store price takes precedence over Indiebase', () async {
    final runtime = _runtime((_) async => fail('Unexpected Indiebase call'));
    addTearDown(runtime.close);
    _mockStore(
      _Store([
        AppStoreProduct2Details.fromSK2Product(
          SK2Product(
            id: 'yearly',
            displayName: 'Pro',
            displayPrice: 'USD 29.99',
            description: '',
            price: 29.99,
            type: SK2ProductType.autoRenewable,
            priceLocale: SK2PriceLocale(
              currencyCode: 'USD',
              currencySymbol: 'USD',
            ),
            subscription: const SK2SubscriptionInfo(
              subscriptionGroupID: 'pro',
              promotionalOffers: [],
              subscriptionPeriod: SK2SubscriptionPeriod(
                value: 1,
                unit: SK2SubscriptionPeriodUnit.year,
              ),
            ),
          ),
        ),
      ]),
    );
    expect(await loadAnnualStorePrice(runtime, 'yearly', null), 'USD 29.99');
  });

  test(
    'Indiebase fallback uses the Google Play region and same base plan',
    () async {
      _mockPackage('com.android.vending');
      _mockStore(_Store(null, region: 'GB'));
      final runtime = _runtime((request) async {
        expect(request.url.path, '/v1/iap/subscription-price');
        expect(request.url.queryParameters, containsPair('store', 'google'));
        expect(
          request.url.queryParameters,
          containsPair('application', 'com.example.app'),
        );
        expect(
          request.url.queryParameters,
          containsPair('basePlanId', 'annual'),
        );
        expect(request.url.queryParameters, containsPair('region', 'GB'));
        expect(request.headers['X-Indiebase-Key'], 'client-key');
        expect(request.headers['Authorization'], isNull);
        return _json({
          'store': 'google',
          'productId': 'yearly',
          'region': 'GB',
          'localizedPrice': '£24.99',
        });
      });
      addTearDown(runtime.close);
      expect(await loadAnnualStorePrice(runtime, 'yearly', 'annual'), '£24.99');
    },
  );

  for (final playInstall in [true, false]) {
    test(
      'Android pricing follows installer (Google Play: $playInstall)',
      () async {
        _mockPackage(playInstall ? 'com.android.vending' : null);
        final runtime = _runtime((request) async {
          expect(request.url.path, '/v1/payments/storefront');
          return _json({
            'provider': 'paddle',
            'environment': 'production',
            'clientToken': 'public',
            'offers': [
              {
                'key': 'annual',
                'entitlementKey': 'pro',
                'priceId': 'pri_annual',
              },
            ],
          });
        });
        addTearDown(runtime.close);
        final billing = ProBilling(
          runtime: runtime,
          entitlementKey: 'pro',
          googleProductId: 'yearly',
          googleBasePlanId: 'annual',
          paddleOfferKey: 'annual',
          loadStorePrice: (_, productId, plan) async {
            expect(playInstall, isTrue);
            expect(productId, 'yearly');
            expect(plan, 'annual');
            return 'Google Play price';
          },
          previewPaddlePrice: (_, _, _) async {
            expect(playInstall, isFalse);
            return 'Paddle price';
          },
        );
        addTearDown(billing.dispose);

        await billing.loadOffer();
        expect(billing.offerAvailable, isTrue);
        expect(billing.usesGooglePlayPricing, playInstall);
        expect(
          billing.localizedPrice,
          playInstall ? 'Google Play price' : 'Paddle price',
        );
      },
    );
  }
}

class _Store extends InAppPurchasePlatform {
  _Store(this.products, {this.region = 'USA'});

  final List<ProductDetails>? products;
  final String region;

  @override
  Future<String> countryCode() async => region;

  @override
  Future<ProductDetailsResponse> queryProductDetails(
    Set<String> identifiers,
  ) async {
    expect(identifiers, {'yearly'});
    final details = products;
    if (details == null) throw PlatformException(code: 'store_unavailable');
    return ProductDetailsResponse(productDetails: details, notFoundIDs: []);
  }
}

void _mockStore(_Store store) {
  final originalPlatform = debugDefaultTargetPlatformOverride;
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  try {
    final _ = InAppPurchase.instance;
  } finally {
    debugDefaultTargetPlatformOverride = originalPlatform;
  }
  final previous = InAppPurchasePlatform.instance;
  InAppPurchasePlatform.instance = store;
  addTearDown(() => InAppPurchasePlatform.instance = previous);
}

void _mockPackage(String? installer) {
  PackageInfo.setMockInitialValues(
    appName: 'Example',
    packageName: 'com.example.app',
    version: '1.0',
    buildNumber: '1',
    buildSignature: '',
    installerStore: installer,
  );
}

IndiebaseRuntime _runtime(
  Future<http.Response> Function(http.Request) handler,
) => IndiebaseRuntime.fromEnvironment(
  baseUrl: 'https://runtime.example',
  apiKey: 'client-key',
  httpClient: MockClient(handler),
)!;

http.Response _json(Object value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);
