import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:musaic/features/pro/pro_billing.dart';
import 'package:musaic/services/indiebase_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'retries Paddle checkout for the same account until access is verified',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final actionIds = <String>[];
      final opened = <Uri>[];
      var grantActive = false;
      final runtime = IndiebaseRuntime.fromEnvironment(
        baseUrl: 'https://musaic.example',
        apiKey: 'test-project-key',
        httpClient: MockClient((request) async {
          expect(request.headers['X-Indiebase-Key'], 'test-project-key');
          switch (request.url.path) {
            case '/v1/auth/login':
              return _json({
                'sessionToken': 'test-session',
                'user': {
                  'id': 'test-user',
                  'email': 'listener@example.com',
                  'emailVerified': true,
                },
              });
            case '/v1/payments/storefront':
              return _json({
                'provider': 'paddle',
                'environment': 'sandbox',
                'clientToken': 'test_public',
                'offers': [
                  {
                    'key': 'annual',
                    'priceId': 'pri_example',
                    'entitlementKey': 'pro',
                  },
                ],
              });
            case '/v1/entitlements/memberships':
              expect(request.headers['Authorization'], 'Bearer test-session');
              return _json(_memberships(grantActive ? [_membership()] : []));
            case '/v1/payments/checkouts':
              expect(request.headers['Authorization'], 'Bearer test-session');
              final body = jsonDecode(request.body) as Map<String, Object?>;
              expect(body['offerKey'], 'annual');
              actionIds.add(body['idempotencyKey']! as String);
              return _json({
                'provider': 'paddle',
                'transactionId': 'txn_example',
                'checkoutUrl': 'https://checkout.example/?_ptxn=txn_example',
              });
            default:
              fail('Unexpected request: ${request.url.path}');
          }
        }),
      )!;
      addTearDown(runtime.close);

      final billing = ProBilling(
        runtime: runtime,
        entitlementKey: 'pro',
        paddleOfferKey: 'annual',
        openCheckout: (uri) async {
          opened.add(uri);
          return opened.length > 1;
        },
      );
      addTearDown(billing.dispose);

      await billing.loadOffer();
      expect(billing.offerAvailable, isTrue);
      await billing.signIn(
        email: 'listener@example.com',
        password: 'example-password',
        register: false,
      );
      await expectLater(billing.purchase(), throwsStateError);
      await billing.purchase();

      expect(actionIds, hasLength(2));
      expect(actionIds.toSet(), hasLength(1));
      expect(opened[1], opened[0]);
      expect(billing.active, isFalse);
      expect(billing.pending, isTrue);

      grantActive = true;
      await billing.refresh();
      expect(billing.active, isTrue);
      expect(billing.pending, isFalse);

      await billing.purchase();
      expect(actionIds, hasLength(2));
    },
  );

  test(
    'uses server expiry, trials, redemption and the billing portal',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final requests = <String>[];
      final opened = <Uri>[];
      var phase = 'available';
      final runtime = IndiebaseRuntime.fromEnvironment(
        baseUrl: 'https://musaic.example',
        apiKey: 'test-project-key',
        httpClient: MockClient((request) async {
          final path = request.url.path;
          requests.add(path);
          switch (path) {
            case '/v1/auth/login':
              return _json({
                'sessionToken': 'test-session',
                'user': {
                  'id': 'test-user',
                  'email': 'listener@example.com',
                  'emailVerified': true,
                },
              });
            case '/v1/entitlements/memberships':
              return _json(
                _memberships([
                  _membership(
                    active: false,
                    status: 'refunded',
                    expiresAt: now + 100,
                  ),
                  _membership(
                    active: true,
                    status: 'active',
                    source: 'apple',
                    expiresAt: now - 1,
                  ),
                  if (phase == 'trial')
                    _membership(source: 'trial', expiresAt: now + 1200),
                  if (phase == 'redemption')
                    _membership(source: 'redemption', expiresAt: now + 3600),
                ], trialAvailable: phase == 'available'),
              );
            case '/v1/entitlements/pro/trial':
              expect(request.method, 'POST');
              phase = 'trial';
              return _json({'expiresAt': now + 1200});
            case '/v1/entitlements/redeem':
              expect(jsonDecode(request.body), {'code': 'test-redemption'});
              phase = 'redemption';
              return _json({'entitlementKey': 'pro'});
            case '/v1/payments/checkouts/checkout-example/portal':
              expect(request.method, 'POST');
              return _json({'url': 'https://billing.example/customer'});
            default:
              fail('Unexpected request: $path');
          }
        }),
      )!;
      addTearDown(runtime.close);
      final billing = ProBilling(
        runtime: runtime,
        entitlementKey: 'pro',
        paddleOfferKey: 'annual',
        openCheckout: (uri) async {
          opened.add(uri);
          return true;
        },
      );
      addTearDown(billing.dispose);

      await billing.signIn(
        email: 'listener@example.com',
        password: 'example-password',
        register: false,
      );
      await billing.refresh();
      expect(billing.active, isFalse);
      expect(billing.availableTrial?.durationMinutes, 20);
      expect(billing.memberships.first.status, 'refunded');

      await billing.startTrial();
      expect(billing.active, isTrue);
      expect(billing.hasPaidAccess, isFalse);
      expect(billing.availableTrial, isNull);
      expect(billing.memberships.last.expiresAt, now + 1200);

      await billing.redeem('test-redemption');
      expect(billing.hasPaidAccess, isTrue);
      expect(billing.memberships.last.expiresAt, now + 3600);
      await billing.manage(billing.memberships.first);
      expect(opened.single, Uri.parse('https://billing.example/customer'));
      expect(requests.last, '/v1/payments/checkouts/checkout-example/portal');
    },
  );
}

http.Response _json(Object value) => http.Response(
  jsonEncode(value),
  200,
  headers: {'content-type': 'application/json'},
);

Map<String, Object?> _memberships(
  List<Object> memberships, {
  bool trialAvailable = false,
}) => {
  'memberships': memberships,
  'availableTrials': [
    if (trialAvailable) {'entitlementKey': 'pro', 'durationMinutes': 20},
  ],
};

Map<String, Object?> _membership({
  String source = 'paddle',
  bool active = true,
  String status = 'active',
  int? expiresAt,
}) => {
  'entitlementKey': 'pro',
  'source': source,
  'active': active,
  'status': status,
  'expiresAt': expiresAt,
  if (source == 'paddle') 'paddleCheckoutId': 'checkout-example',
};
