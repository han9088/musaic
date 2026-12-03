import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:indiebase/indiebase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../ui/dialogs/app_notification.dart';
import 'pro_billing.dart';
import 'pro_membership_tile.dart';

class ProBillingScope extends InheritedWidget {
  const ProBillingScope({
    super.key,
    required this.billing,
    required super.child,
  });

  final ProBilling billing;

  static ProBilling? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ProBillingScope>()?.billing;

  @override
  bool updateShouldNotify(ProBillingScope oldWidget) =>
      billing != oldWidget.billing;
}

class ProSettings extends StatefulWidget {
  const ProSettings({super.key});

  @override
  State<ProSettings> createState() => _ProSettingsState();
}

class _ProSettingsState extends State<ProSettings> {
  ProBilling? _billing;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final billing = ProBillingScope.maybeOf(context);
    if (billing == _billing) return;
    _billing = billing;
    if (billing == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _billing != billing) return;
      unawaited(_initialize(billing));
    });
  }

  Future<void> _initialize(ProBilling billing) async {
    if (billing.usesApple) await billing.prepareApplePurchases();
    if (!mounted || _billing != billing) return;
    await _run(billing, () async {
      await billing.restoreSession();
      try {
        await billing.loadOffer();
      } finally {
        await billing.refresh();
      }
    });
  }

  Future<void> _run(ProBilling billing, Future<void> Function() action) async {
    try {
      await billing.run(action);
    } catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final message = switch (error) {
        IndiebaseError(code: 'invalid_credentials') =>
          l10n.proInvalidCredentials,
        IndiebaseError(code: 'email_conflict') =>
          l10n.proEmailAlreadyRegistered,
        IndiebaseError(code: 'invalid_verification_code') =>
          l10n.proInvalidVerificationCode,
        IndiebaseError(code: 'verification_throttled') =>
          l10n.proResendThrottled,
        IndiebaseError(code: 'trial_unavailable') => l10n.proTrialUnavailable,
        IndiebaseError(
          code: 'invalid_license_key' || 'license_key_unavailable',
        ) =>
          l10n.proInvalidCode,
        IndiebaseError(code: 'payment_checkout_requires_reconciliation') =>
          l10n.proCheckoutNeedsSupport,
        _ => l10n.proActionFailed,
      };
      showAppNotification(
        context,
        message: message,
        type: AppNotificationType.error,
      );
    }
  }

  Future<void> _enterAccount(ProBilling billing, {bool verify = false}) async {
    final form = await showDialog<_ProAccountInput>(
      context: context,
      builder: (_) => _ProAccountDialog(
        mode: verify ? _ProForm.verification : _ProForm.account,
      ),
    );
    if (form == null || !mounted) return;
    await _run(billing, () async {
      if (verify) {
        await billing.verifyEmail(form.value);
      } else {
        await billing.signIn(
          email: form.value,
          password: form.password,
          register: form.register,
        );
      }
      await billing.refresh();
      if (!billing.offerAvailable) await billing.loadOffer();
    });
  }

  Future<void> _redeem(ProBilling billing) async {
    final form = await showDialog<_ProAccountInput>(
      context: context,
      builder: (_) => const _ProAccountDialog(mode: _ProForm.redemption),
    );
    if (form == null || !mounted) return;
    await _run(billing, () => billing.redeem(form.value));
  }

  Future<void> _resend(ProBilling billing) => _run(billing, () async {
    final queued = await billing.resendVerificationEmail();
    if (billing.user?.emailVerified == true) {
      await billing.refresh();
      return;
    }
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    showAppNotification(
      context,
      message: queued ? l10n.proVerificationQueued : l10n.proActionFailed,
      type: queued ? AppNotificationType.info : AppNotificationType.error,
    );
  });

  String _trialDuration(AppLocalizations l10n, int minutes) {
    if (minutes % 1440 == 0) return l10n.proTrialDays(minutes ~/ 1440);
    if (minutes % 60 == 0) return l10n.proTrialHours(minutes ~/ 60);
    return l10n.proTrialMinutes(minutes);
  }

  Future<void> _restore(ProBilling billing) => _run(billing, () async {
    await billing.refresh(restoreApple: true);
    if (!billing.offerAvailable) await billing.loadOffer();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    showAppNotification(
      context,
      message: billing.active
          ? l10n.proActive
          : billing.applePaymentReceived
          ? l10n.proApplePaymentReceived
          : billing.pending
          ? l10n.proPaymentPending
          : l10n.proNoPurchases,
    );
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final billing = _billing;
    if (billing == null) {
      return Column(
        children: [
          ListTile(
            title: Text(l10n.proAnnualPlan),
            subtitle: Text(l10n.proPriceUnavailable),
          ),
          TextButton(onPressed: null, child: Text(l10n.proRestorePurchases)),
        ],
      );
    }

    return SignalBuilder(
      builder: (_) {
        final busy = billing.busy.value;
        final billingActionsDisabled = kIsWeb || busy;
        final user = billing.user;
        final signedIn = user?.emailVerified == true;
        final price = billing.localizedPrice;
        final trial = billing.availableTrial;
        final subtitle = billing.hasPaidAccess
            ? l10n.proActive
            : price != null
            ? l10n.proAnnualPrice(price)
            : billing.usesPaddle && billing.offerAvailable
            ? l10n.proPriceAtCheckout
            : l10n.proPriceUnavailable;
        return Column(
          children: [
            ListTile(title: Text(l10n.proAnnualPlan), subtitle: Text(subtitle)),
            if (busy) const LinearProgressIndicator(),
            if (user == null)
              TextButton(
                onPressed: busy ? null : () => _enterAccount(billing),
                child: Text(l10n.proSignIn),
              )
            else ...[
              ListTile(
                title: Text(user.email ?? l10n.proAccount),
                trailing: TextButton(
                  onPressed: busy ? null : () => _run(billing, billing.signOut),
                  child: Text(l10n.proSignOut),
                ),
              ),
              if (!signedIn) ...[
                TextButton(
                  onPressed: busy
                      ? null
                      : () => _enterAccount(billing, verify: true),
                  child: Text(l10n.proVerifyEmail),
                ),
                TextButton(
                  onPressed: busy ? null : () => _resend(billing),
                  child: Text(l10n.proResendVerification),
                ),
              ],
              if (signedIn)
                for (final membership in billing.memberships)
                  ProMembershipTile(
                    membership: membership,
                    onManage: billingActionsDisabled
                        ? null
                        : () => _run(billing, () => billing.manage(membership)),
                  ),
              if (signedIn && !billing.active && trial != null)
                TextButton(
                  onPressed: billingActionsDisabled
                      ? null
                      : () => _run(billing, billing.startTrial),
                  child: Text(
                    l10n.proStartTrial(
                      _trialDuration(l10n, trial.durationMinutes),
                    ),
                  ),
                ),
              if (signedIn && !billing.hasPaidAccess && billing.offerAvailable)
                FilledButton(
                  onPressed:
                      billingActionsDisabled ||
                          !billing.appleReady ||
                          (billing.usesApple && billing.pending)
                      ? null
                      : () => _run(billing, billing.purchase),
                  child: Text(
                    billing.usesPaddle && billing.pending
                        ? l10n.proReopenCheckout
                        : l10n.proSubscribe,
                  ),
                ),
              if (billing.pending)
                ListTile(
                  title: Text(
                    billing.applePaymentReceived
                        ? l10n.proApplePaymentReceived
                        : l10n.proPaymentPending,
                  ),
                ),
              if (signedIn && billing.usesPaddle)
                TextButton(
                  onPressed: billingActionsDisabled
                      ? null
                      : () => _redeem(billing),
                  child: Text(l10n.proRedeemCode),
                ),
            ],
            TextButton(
              onPressed: billingActionsDisabled || !signedIn
                  ? null
                  : () => _restore(billing),
              child: Text(l10n.proRestorePurchases),
            ),
          ],
        );
      },
    );
  }
}

enum _ProForm { account, verification, redemption }

typedef _ProAccountInput = ({String value, String password, bool register});

class _ProAccountDialog extends StatefulWidget {
  const _ProAccountDialog({required this.mode});

  final _ProForm mode;

  @override
  State<_ProAccountDialog> createState() => _ProAccountDialogState();
}

class _ProAccountDialogState extends State<_ProAccountDialog> {
  final _value = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _value.dispose();
    _password.dispose();
    super.dispose();
  }

  void _submit({bool register = false}) {
    Navigator.of(context).pop((
      value: _value.text.trim(),
      password: _password.text,
      register: register,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final credentials = widget.mode == _ProForm.account;
    final (action, label, inputType) = switch (widget.mode) {
      _ProForm.account => (
        l10n.proSignIn,
        l10n.proEmail,
        TextInputType.emailAddress,
      ),
      _ProForm.verification => (
        l10n.proVerifyEmail,
        l10n.proEmailCode,
        TextInputType.number,
      ),
      _ProForm.redemption => (
        l10n.proRedeemCode,
        l10n.proRedemptionCode,
        TextInputType.text,
      ),
    };
    final valid =
        _value.text.trim().isNotEmpty &&
        (!credentials || _password.text.isNotEmpty);
    return AlertDialog(
      title: Text(action),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _value,
            autofocus: true,
            decoration: InputDecoration(labelText: label),
            keyboardType: inputType,
            onChanged: (_) => setState(() {}),
          ),
          if (credentials)
            TextField(
              controller: _password,
              decoration: InputDecoration(labelText: l10n.proPassword),
              obscureText: true,
              onChanged: (_) => setState(() {}),
            ),
        ],
      ),
      actions: [
        if (credentials)
          TextButton(
            onPressed: valid ? () => _submit(register: true) : null,
            child: Text(l10n.proCreateAccount),
          ),
        FilledButton(onPressed: valid ? _submit : null, child: Text(action)),
      ],
    );
  }
}
