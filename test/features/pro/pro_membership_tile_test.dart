import 'package:flutter_test/flutter_test.dart';
import 'package:indiebase/indiebase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/pro/pro_membership_tile.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('shows local expiry, renewal and refund separately', (
    tester,
  ) async {
    final expiry = DateTime(2099, 9, 12, 14, 30);
    var manageRequested = false;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: const [
          ...AppLocalizations.localizationsDelegates,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              ProMembershipTile(
                membership: Membership.fromJson({
                  'entitlementKey': 'pro',
                  'source': 'paddle',
                  'status': 'active',
                  'active': true,
                  'expiresAt': expiry.millisecondsSinceEpoch ~/ 1000,
                  'autoRenews': false,
                  'paddleCheckoutId': 'checkout-test',
                }),
                onManage: () => manageRequested = true,
              ),
              ProMembershipTile(
                membership: Membership.fromJson({
                  'entitlementKey': 'pro',
                  'source': 'apple',
                  'status': 'refunded',
                  'active': false,
                }),
              ),
            ],
          ),
        ),
      ),
    );

    final context = tester.element(find.byType(ProMembershipTile).first);
    final localizations = MaterialLocalizations.of(context);
    final date = localizations.formatShortDate(expiry);
    final time = TimeOfDay.fromDateTime(expiry).format(context);
    expect(
      find.text('Active\nExpires $date, $time\nDoes not renew'),
      findsOneWidget,
    );
    expect(find.text('Refunded'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Manage'));
    expect(manageRequested, isTrue);
  });
}
