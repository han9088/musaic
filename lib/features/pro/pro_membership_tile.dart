import 'package:indiebase/indiebase.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import 'pro_billing.dart';

class ProMembershipTile extends StatelessWidget {
  const ProMembershipTile({super.key, required this.membership, this.onManage});

  final Membership membership;
  final VoidCallback? onManage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final active = ProBilling.isMembershipActive(membership);
    final source = switch (membership.source) {
      'apple' => l10n.proSourceApple,
      'google' => l10n.proSourceGoogle,
      'paddle' => 'Paddle',
      'redemption' => l10n.proRedeemCode,
      'trial' => l10n.proFreeTrial,
      _ => l10n.settingsPro,
    };
    final status = switch (membership.status) {
      'refunded' => l10n.proMembershipRefunded,
      'revoked' => l10n.proMembershipRevoked,
      'expired' => l10n.proMembershipExpired,
      'scheduled' => l10n.proMembershipScheduled,
      _ when active => l10n.proMembershipActive,
      _ when membership.active => l10n.proMembershipExpired,
      _ => l10n.proMembershipInactive,
    };
    final expiry = membership.expiresAt;
    final date = expiry == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            expiry * 1000,
            isUtc: true,
          ).toLocal();
    final billing = membership.billingStatus;
    final billingLabel = switch (billing) {
      'canceled' => l10n.proBillingCanceled,
      'pause' || 'paused' => l10n.proBillingPaused,
      'past_due' || 'billing_retry' || 'on_hold' => l10n.proBillingIssue,
      'grace' => l10n.proBillingGrace,
      _ => null,
    };
    final autoRenews = membership.autoRenews;
    final details = [
      status,
      if (date != null)
        l10n.proMembershipExpiry(
          MaterialLocalizations.of(context).formatShortDate(date),
          TimeOfDay.fromDateTime(date).format(context),
        )
      else if (active)
        l10n.proMembershipNoExpiry,
      ?billingLabel,
      if (active &&
          autoRenews != null &&
          billing != 'canceled' &&
          membership.source != 'trial')
        autoRenews ? l10n.proAutoRenews : l10n.proDoesNotRenew,
    ];
    return ListTile(
      title: Text(source),
      subtitle: Text(details.join('\n')),
      trailing:
          membership.managementUrl != null ||
              membership.paddleCheckoutId != null
          ? TextButton(onPressed: onManage, child: Text(l10n.proManage))
          : null,
    );
  }
}
