import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:indiebase/indiebase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/pro/pro_billing.dart';
import 'package:musaic/features/pro/pro_settings.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/services/indiebase_runtime.dart';
import 'package:musaic/ui/dialogs/app_alert_dialog.dart';
import 'package:musaic/ui/thinking_orbs/thinking_orb.dart';

void main() {
  for (final register in [true, false]) {
    testWidgets(
      '${register ? 'Registration' : 'Sign-in'} verifies in the same Pro dialog',
      (tester) async {
        FlutterSecureStorage.setMockInitialValues({});
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 670);
        addTearDown(tester.view.reset);
        final pendingAuth = Completer<http.Response>();
        var resendCount = 0;
        const email = 'listener@example.com';
        const unverified = {
          'id': 'test-user',
          'email': email,
          'emailVerified': false,
        };
        final runtime = IndiebaseRuntime.fromEnvironment(
          baseUrl: 'https://musaic.example',
          apiKey: 'test',
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/v1/payments/storefront':
                return _response(_storefront);
              case '/v1/auth/register':
              case '/v1/auth/login':
                expect(
                  request.url.path,
                  '/v1/auth/${register ? 'register' : 'login'}',
                );
                expect(jsonDecode(request.body)['email'], email);
                return pendingAuth.future;
              case '/v1/auth/verify-email/resend':
                resendCount++;
                return _response({
                  'user': unverified,
                  'emailVerification': {
                    'deliveryId': 'resent',
                    'status': 'queued',
                  },
                });
              case '/v1/auth/verify-email':
                expect(request.headers['Authorization'], 'Bearer test-session');
                if (jsonDecode(request.body)['code'] != '123456') {
                  return _response({
                    'error': {
                      'code': 'invalid_verification_code',
                      'message': 'Invalid code',
                    },
                  }, 400);
                }
                return _response({
                  'user': {...unverified, 'emailVerified': true},
                });
              case '/v1/entitlements/memberships':
                return _response({'memberships': [], 'availableTrials': []});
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
          previewPaddlePrice: (_, _, _) async => '€19.99',
        );
        addTearDown(billing.dispose);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: ProBillingScope(
              billing: billing,
              child: const Scaffold(
                body: SingleChildScrollView(child: ProSettings()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final l10n = AppLocalizations.of(
          tester.element(find.byType(ProSettings)),
        );
        expect(find.text(l10n.proAnnualPrice('€19.99')), findsOneWidget);
        expect(find.text(l10n.proAnnualRenewal), findsOneWidget);
        await tester.tap(find.text(l10n.proSignIn));
        await tester.pumpAndSettle();
        final dialog = find.byType(AppAlertDialog);
        final dialogElement = tester.element(dialog);
        final primary = find.descendant(
          of: dialog,
          matching: find.byType(FilledButton),
        );
        if (register) {
          await tester.tap(
            find.widgetWithText(TextButton, l10n.proCreateAccount),
          );
          await tester.pumpAndSettle();
        }
        final fields = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), email);
        await tester.enterText(fields.at(1), 'example-password');
        tester.view.viewInsets = const FakeViewPadding(bottom: 380);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(primary);
        tester.view.resetViewInsets();
        await tester.pump();
        expect(find.byType(ThinkingOrb), findsOneWidget);
        expect(tester.widget<FilledButton>(primary).enabled, isFalse);

        pendingAuth.complete(
          _response({
            'user': unverified,
            'sessionToken': 'test-session',
            if (register)
              'emailVerification': {
                'deliveryId': 'registered',
                'status': 'queued',
              },
          }),
        );
        await tester.pumpAndSettle();
        expect(tester.element(dialog), same(dialogElement));
        expect(find.text(l10n.proVerificationQueued), findsOneWidget);
        expect(fields, findsOneWidget);
        expect(resendCount, register ? 0 : 1);
        await tester.tap(
          find.widgetWithText(TextButton, l10n.proResendVerification),
        );
        await tester.pumpAndSettle();
        expect(resendCount, register ? 1 : 2);

        await tester.enterText(fields, '000000');
        await tester.pump();
        await tester.tap(primary);
        await tester.pumpAndSettle();
        expect(find.text(l10n.proInvalidVerificationCode), findsOneWidget);
        expect(tester.element(dialog), same(dialogElement));
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        await tester.enterText(fields, '123456');
        await tester.pump();
        await tester.tap(primary);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(billing.user?.emailVerified, isTrue);
        expect(find.text(email), findsOneWidget);
      },
    );
  }

  testWidgets(
    'Pro shows the supplied price with platform-appropriate actions',
    (tester) async {
      var previewAttempts = 0;
      final runtime = IndiebaseRuntime.fromEnvironment(
        baseUrl: 'https://musaic.example',
        apiKey: 'test',
        httpClient: MockClient((request) async {
          final response = switch (request.url.path) {
            '/v1/payments/storefront' => _storefront,
            '/v1/entitlements/memberships' => {
              'memberships': [
                {
                  'source': 'paddle',
                  'entitlementKey': 'pro',
                  'active': false,
                  'status': 'expired',
                  'paddleCheckoutId': 'previous',
                },
              ],
              'availableTrials': [
                {'entitlementKey': 'pro', 'durationMinutes': 20},
              ],
            },
            _ => throw StateError('Unexpected request: ${request.url.path}'),
          };
          return http.Response(jsonEncode(response), 200);
        }),
      )!;
      addTearDown(runtime.close);
      final billing = ProBilling(
        runtime: runtime,
        entitlementKey: 'pro',
        paddleOfferKey: 'annual',
        previewPaddlePrice: (url, storefront, offer) async {
          expect(url.host, 'musaic.example');
          expect(storefront.environment, 'sandbox');
          expect(offer.priceId, 'pri_test');
          return ++previewAttempts == 1 ? null : '€19.99';
        },
      )..user = AppUser.fromJson({'id': 'test-user', 'emailVerified': true});
      addTearDown(billing.dispose);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: ProBillingScope(
            billing: billing,
            child: const Scaffold(body: ProSettings()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
        tester.element(find.byType(ProSettings)),
      );
      expect(find.text(l10n.proPriceAtCheckout), findsOneWidget);
      await tester.tap(find.byTooltip(l10n.proRetryPrice));
      await tester.pumpAndSettle();
      expect(find.text(l10n.proAnnualPrice('€19.99')), findsOneWidget);
      for (final label in [
        l10n.proManage,
        l10n.proStartTrial(l10n.proTrialMinutes(20)),
        l10n.proRedeemCode,
        l10n.proRestorePurchases,
      ]) {
        final button = tester.widget<TextButton>(
          find.widgetWithText(TextButton, label),
        );
        expect(button.enabled, !kIsWeb, reason: label);
      }
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).enabled,
        !kIsWeb,
      );
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, l10n.proSignOut),
            )
            .enabled,
        isTrue,
      );
    },
  );
}

const _storefront = {
  'provider': 'paddle',
  'environment': 'sandbox',
  'clientToken': 'test_public',
  'offers': [
    {'key': 'annual', 'priceId': 'pri_test', 'entitlementKey': 'pro'},
  ],
};

http.Response _response(Map<String, Object?> body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);
