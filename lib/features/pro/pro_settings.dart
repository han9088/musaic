import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:indiebase/indiebase.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../ui/dialogs/app_alert_dialog.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_radius.dart';
import '../../ui/thinking_orbs/thinking_orb.dart';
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
  bool _accountDialogOpen = false;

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
    if (billing.loadsPriceIndependently) {
      unawaited(_run(billing, billing.loadOffer, independent: true));
    }
    if (billing.usesApple) await billing.prepareApplePurchases();
    if (!mounted || _billing != billing) return;
    await _run(billing, () async {
      await billing.restoreSession();
      try {
        if (!billing.loadsPriceIndependently) {
          await billing.loadOffer();
        }
      } finally {
        await billing.refresh();
      }
    });
  }

  Future<void> _run(
    ProBilling billing,
    Future<void> Function() action, {
    bool independent = false,
  }) async {
    try {
      if (independent) {
        await action();
      } else {
        await billing.run(action);
      }
    } catch (error) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final message = switch (error) {
        IndiebaseError(code: 'invalid_credentials') =>
          l10n.proInvalidCredentials,
        IndiebaseError(code: 'invalid_email') => l10n.proInvalidEmail,
        IndiebaseError(code: 'invalid_password') =>
          l10n.proPasswordRequirements,
        IndiebaseError(code: 'email_conflict') =>
          l10n.proEmailAlreadyRegistered,
        IndiebaseError(code: 'invalid_verification_code') =>
          l10n.proInvalidVerificationCode,
        IndiebaseError(code: 'verification_throttled') =>
          l10n.proResendThrottled,
        IndiebaseError(code: 'email_unavailable') =>
          l10n.proVerificationDeliveryFailed,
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

  Future<void> _enterAccount(ProBilling billing) async {
    setState(() => _accountDialogOpen = true);
    try {
      await showAppDialog<void>(
        context: context,
        barrierDismissible: false,
        waitForDismissal: true,
        builder: (_) => _ProAccountDialog(
          billing: billing,
          run: (action) => _run(billing, action),
        ),
      );
    } finally {
      if (mounted) setState(() => _accountDialogOpen = false);
    }
  }

  Future<void> _redeem(ProBilling billing) async {
    final code = await showAppDialog<String>(
      context: context,
      builder: (dialog) {
        final l10n = AppLocalizations.of(dialog);
        final label = l10n.proRedeemCode;
        var input = '';
        return StatefulBuilder(
          builder: (context, setState) => AppAlertDialog(
            title: Text(label),
            scrollable: true,
            content: TextField(
              autofocus: true,
              style: _dialogInputStyle,
              cursorColor: AppColors.dialogForeground,
              decoration: _dialogInputDecoration(l10n.proRedemptionCode),
              onChanged: (value) => setState(() => input = value.trim()),
              onSubmitted: (_) {
                if (input.isNotEmpty) Navigator.of(dialog).pop(input);
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(),
                child: Text(MaterialLocalizations.of(dialog).cancelButtonLabel),
              ),
              FilledButton(
                style: _dialogActionStyle,
                onPressed: input.isEmpty
                    ? null
                    : () => Navigator.of(dialog).pop(input),
                child: Text(label),
              ),
            ],
          ),
        );
      },
    );
    if (code == null || !mounted) return;
    await _run(billing, () => billing.redeem(code));
  }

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
        final priceLoading = billing.loadsPriceIndependently
            ? billing.loadingPrice.value
            : busy;
        final trial = billing.availableTrial;
        final priceFallback =
            billing.usesPaddle &&
                !billing.usesGooglePlayPricing &&
                billing.offerAvailable
            ? l10n.proPriceAtCheckout
            : l10n.proPriceUnavailable;
        return Column(
          children: [
            ListTile(
              title: Text(l10n.proAnnualPlan),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (price != null) ...[
                    if (billing.usesGooglePlayPricing)
                      Text(l10n.proSourceGoogle),
                    const SizedBox(height: 4),
                    Text(
                      l10n.proAnnualPrice(price),
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: AppColors.dialogForeground,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(l10n.proAnnualRenewal),
                    if (billing.usesPaddle) Text(l10n.proPriceAtCheckoutNote),
                  ] else if (!priceLoading)
                    Text(priceFallback),
                  if (billing.hasPaidAccess) Text(l10n.proActive),
                ],
              ),
              trailing: priceLoading && !_accountDialogOpen
                  ? ThinkingOrb(
                      size: ThinkingOrbSize.inline,
                      theme: ThinkingOrbTheme.dark,
                      semanticLabel: l10n.proLoading,
                    )
                  : !priceLoading &&
                        price == null &&
                        (billing.usesApple ||
                            billing.usesPaddle ||
                            billing.usesGooglePlayPricing)
                  ? IconButton(
                      tooltip: l10n.proRetryPrice,
                      icon: const Icon(PhosphorIcons.arrowClockwise),
                      color: AppColors.dialogForeground,
                      onPressed: () => _run(
                        billing,
                        billing.loadOffer,
                        independent: billing.loadsPriceIndependently,
                      ),
                    )
                  : null,
            ),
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
              if (!signedIn)
                TextButton(
                  onPressed: busy ? null : () => _enterAccount(billing),
                  child: Text(l10n.proVerifyEmail),
                ),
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

const _dialogInputStyle = TextStyle(color: AppColors.dialogForeground);

final _dialogActionStyle = FilledButton.styleFrom(
  backgroundColor: AppColors.settingsAccent,
  foregroundColor: AppColors.dialogForeground,
  disabledBackgroundColor: Colors.white12,
  disabledForegroundColor: Colors.white54,
);

final _dialogLinkStyle = TextButton.styleFrom(
  foregroundColor: AppColors.dialogForeground,
  disabledForegroundColor: Colors.white54,
);

InputDecoration _dialogInputDecoration(String label, {String? helperText}) =>
    InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: Colors.white70),
      helperText: helperText,
      helperStyle: const TextStyle(color: Colors.white70),
      filled: true,
      fillColor: Colors.white10,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.medium),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.medium),
        borderSide: const BorderSide(color: Colors.white70),
      ),
    );

class _ProAccountDialog extends StatefulWidget {
  const _ProAccountDialog({required this.billing, required this.run});

  final ProBilling billing;
  final Future<void> Function(Future<void> Function()) run;

  @override
  State<_ProAccountDialog> createState() => _ProAccountDialogState();
}

class _ProAccountDialogState extends State<_ProAccountDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _register = false;
  late bool _verifying = widget.billing.user != null;
  bool? _emailRequested;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  bool get _canSubmit {
    if (_verifying) return _code.text.trim().isNotEmpty;
    return _email.text.trim().isNotEmpty &&
        _password.text.isNotEmpty &&
        (!_register || _password.text.length >= 12);
  }

  void _submit() {
    if (!_canSubmit || widget.billing.busy.value) return;
    unawaited(widget.run(_verifying ? _verify : _authenticate));
  }

  Future<void> _authenticate() async {
    final delivery = await widget.billing.signIn(
      email: _email.text.trim(),
      password: _password.text,
      register: _register,
    );
    if (!mounted) return;
    TextInput.finishAutofillContext();
    _password.clear();
    if (widget.billing.user?.emailVerified == true) {
      await _finish();
      return;
    }
    setState(() => _verifying = true);
    if (_register || delivery != null) {
      _showEmailStatus(
        delivery?.status == 'queued' || delivery?.status == 'sent',
      );
    } else {
      await _sendEmail();
    }
  }

  Future<void> _verify() async {
    await widget.billing.verifyEmail(_code.text.trim());
    await _finish();
  }

  Future<void> _sendEmail() async {
    final requested = await widget.billing.resendVerificationEmail();
    if (widget.billing.user?.emailVerified == true) {
      await _finish();
    } else {
      _showEmailStatus(requested);
    }
  }

  void _showEmailStatus(bool requested) {
    if (mounted) setState(() => _emailRequested = requested);
  }

  Future<void> _finish() async {
    try {
      await widget.billing.refresh();
      if (!widget.billing.offerAvailable) await widget.billing.loadOffer();
    } finally {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final action = _verifying
        ? l10n.proVerifyEmail
        : _register
        ? l10n.proCreateAccount
        : l10n.proLogIn;
    return SignalBuilder(
      builder: (context) {
        final busy = widget.billing.busy.value;
        final emailStatus = switch (_emailRequested) {
          true => l10n.proVerificationQueued,
          false => l10n.proVerificationDeliveryFailed,
          null => null,
        };
        return PopScope(
          canPop: !busy,
          child: AppAlertDialog(
            title: Text(action),
            scrollable: true,
            content: _verifying
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(widget.billing.user?.email ?? _email.text.trim()),
                      if (emailStatus != null) ...[
                        const SizedBox(height: 4),
                        Semantics(liveRegion: true, child: Text(emailStatus)),
                      ],
                      const SizedBox(height: 12),
                      TextField(
                        controller: _code,
                        enabled: !busy,
                        style: _dialogInputStyle,
                        cursorColor: AppColors.dialogForeground,
                        decoration: _dialogInputDecoration(l10n.proEmailCode),
                        autofillHints: const [AutofillHints.oneTimeCode],
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.done,
                        autocorrect: false,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _submit(),
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          style: _dialogLinkStyle,
                          onPressed: busy ? null : () => widget.run(_sendEmail),
                          child: Text(l10n.proResendVerification),
                        ),
                      ),
                    ],
                  )
                : AutofillGroup(
                    onDisposeAction: AutofillContextAction.cancel,
                    child: Column(
                      children: [
                        TextField(
                          controller: _email,
                          enabled: !busy,
                          style: _dialogInputStyle,
                          cursorColor: AppColors.dialogForeground,
                          decoration: _dialogInputDecoration(l10n.proEmail),
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.email],
                          autocorrect: false,
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) => _passwordFocus.requestFocus(),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _password,
                          focusNode: _passwordFocus,
                          enabled: !busy,
                          style: _dialogInputStyle,
                          cursorColor: AppColors.dialogForeground,
                          decoration: _dialogInputDecoration(
                            l10n.proPassword,
                            helperText: _register
                                ? l10n.proPasswordRequirements
                                : null,
                          ),
                          autofillHints: [
                            _register
                                ? AutofillHints.newPassword
                                : AutofillHints.password,
                          ],
                          textInputAction: TextInputAction.done,
                          obscureText: true,
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) => _submit(),
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            style: _dialogLinkStyle,
                            onPressed: busy
                                ? null
                                : () => setState(() => _register = !_register),
                            child: Text(
                              _register ? l10n.proLogIn : l10n.proCreateAccount,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.of(context).pop(),
                child: Text(
                  MaterialLocalizations.of(context).cancelButtonLabel,
                ),
              ),
              FilledButton(
                style: _dialogActionStyle,
                onPressed: !busy && _canSubmit ? _submit : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (busy) ...[
                      ThinkingOrb(
                        size: ThinkingOrbSize.inline,
                        theme: ThinkingOrbTheme.dark,
                        semanticLabel: l10n.proLoading,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Flexible(child: Text(action)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
