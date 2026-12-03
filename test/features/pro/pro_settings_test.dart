import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:indiebase/indiebase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/pro/pro_billing.dart';
import 'package:musaic/features/pro/pro_settings.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/services/indiebase_runtime.dart';

void main() {
  testWidgets(
    'Pro shows the supplied price with platform-appropriate actions',
    (tester) async {
      final runtime = IndiebaseRuntime.fromEnvironment(
        baseUrl: 'https://musaic.example',
        apiKey: 'test',
        httpClient: MockClient((request) async {
          final response = switch (request.url.path) {
            '/v1/payments/storefront' => {
              'provider': 'paddle',
              'environment': 'sandbox',
              'clientToken': 'test_public',
              'offers': [
                {
                  'key': 'annual',
                  'priceId': 'pri_test',
                  'entitlementKey': 'pro',
                },
              ],
            },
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
      final billing =
          ProBilling(
              runtime: runtime,
              entitlementKey: 'pro',
              paddleOfferKey: 'annual',
            )
            ..user = AppUser.fromJson({
              'id': 'test-user',
              'emailVerified': true,
            })
            ..localizedPrice = '€19.99';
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
