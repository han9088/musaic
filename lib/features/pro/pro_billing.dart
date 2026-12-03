import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';
import 'package:indiebase/indiebase.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../config/env.dart';
import '../../services/indiebase_runtime.dart';
import 'native_store_price.dart';
import 'paddle_price_preview.dart';

class ProBilling {
  ProBilling({
    required this.runtime,
    required this.entitlementKey,
    this.appleProductId = '',
    this.paddleOfferKey = '',
    this.googleProductId = '',
    this.googleBasePlanId = '',
    this._loadStorePrice = loadAnnualStorePrice,
    this._storage = const FlutterSecureStorage(),
    Future<bool> Function(Uri) openCheckout = _openCheckout,
    this._previewPaddlePrice = previewPaddleAnnualPrice,
  }) : _launch = openCheckout {
    if (usesApple) {
      if (!_usesIosPricing) InAppPurchaseStoreKitPlatform.registerPlatform();
      final updates = _usesIosPricing
          ? InAppPurchase.instance.purchaseStream
          : InAppPurchasePlatform.instance.purchaseStream;
      _appleUpdates = updates.listen((updates) {
        if (user != null && updates.any(_isApplePurchaseUpdate)) {
          unawaited(refreshInBackground());
        }
      });
    }
  }

  final IndiebaseRuntime runtime;
  final String entitlementKey;
  final String appleProductId;
  final String paddleOfferKey;
  final String googleProductId;
  final String googleBasePlanId;
  final Future<String?> Function(IndiebaseRuntime, String, String?)
  _loadStorePrice;
  final _loadingPrice = signal(false);
  final FlutterSecureStorage _storage;
  final Future<bool> Function(Uri) _launch;
  final Future<String?> Function(Uri, PaymentStorefront, PaymentOffer)
  _previewPaddlePrice;
  String? _paddlePriceId;
  final _busy = signal(false);
  StreamSubscription<List<PurchaseDetails>>? _appleUpdates;
  bool _disposed = false;
  final _membershipRevision = signal(0);
  Timer? _expiryTimer;
  Future<void>? _appleStartup;
  AccountMemberships? _membershipSnapshot;
  String? _appleAccountToken;
  AppUser? user;
  bool pending = false;
  bool applePaymentReceived = false;
  String? localizedPrice;
  final _offerAvailable = signal(false);
  bool _usesGooglePlayPricing = false;

  bool get usesGooglePlayPricing => _usesGooglePlayPricing;

  bool get offerAvailable => _offerAvailable.value;

  bool get usesApple => appleProductId.isNotEmpty;
  bool get usesPaddle => paddleOfferKey.isNotEmpty;
  bool get _hasGooglePlayPlan =>
      googleProductId.isNotEmpty && googleBasePlanId.isNotEmpty;
  bool get _usesIosPricing =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS && usesApple;
  bool get loadsPriceIndependently => _usesIosPricing || _hasGooglePlayPlan;
  ReadonlySignal<bool> get loadingPrice => _loadingPrice;
  bool get _requiresSandbox =>
      runtime.projectEndpoint == Env.indiebaseSandboxBaseUrl;
  ReadonlySignal<bool> get busy => _busy;

  Iterable<Membership> get memberships {
    _membershipRevision.value;
    return _membershipSnapshot?.memberships.where(
          (item) => item.entitlementKey == entitlementKey,
        ) ??
        const [];
  }

  AvailableTrial? get availableTrial => _membershipSnapshot?.availableTrials
      .where((item) => item.entitlementKey == entitlementKey)
      .firstOrNull;

  bool get active => memberships.any(isMembershipActive);
  bool get hasPaidAccess => memberships.any(
    (item) => item.source != 'trial' && isMembershipActive(item),
  );
  bool get appleReady => !usesApple || _appleAccountToken != null;

  static bool isMembershipActive(Membership membership) =>
      membership.active &&
      (membership.expiresAt == null || membership.expiresAt! > _nowSeconds);

  static int get _nowSeconds => DateTime.now().millisecondsSinceEpoch ~/ 1000;
  static const _requestTimeout = Duration(seconds: 8);
  String get _sessionKey => 'indiebase.pro.session.${runtime.projectEndpoint}';
  String _appleBindingKey(String userId) =>
      'indiebase.pro.apple.${runtime.projectEndpoint}.$userId';
  String _checkoutKey(String userId) =>
      'indiebase.pro.checkout.${runtime.projectEndpoint}.$userId.$paddleOfferKey';

  static Future<bool> _openCheckout(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  bool _isApplePurchaseUpdate(PurchaseDetails purchase) =>
      purchase.productID == appleProductId &&
      (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored);

  Future<void> refreshInBackground() async {
    if (user == null) return;
    try {
      await run(refresh);
    } catch (error) {
      // Unfinished purchases are retried when the Pro page refreshes.
      debugPrint('Pro purchase refresh failed: ${error.runtimeType}');
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (_disposed || _busy.value) return;
    _busy.value = true;
    try {
      await action();
    } finally {
      if (!_disposed) _busy.value = false;
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(_appleUpdates?.cancel());
    _expiryTimer?.cancel();
    _membershipRevision.dispose();
    _busy.dispose();
    _loadingPrice.dispose();
    _offerAvailable.dispose();
  }

  Future<void> prepareApplePurchases() => _appleStartup ??= run(() async {
    try {
      await restoreSession();
      await refresh();
    } catch (error) {
      // The foreground path retries recovery when the service is reachable.
      debugPrint('Pro purchase startup failed: ${error.runtimeType}');
    }
  });

  Future<void> restoreSession() async {
    if (user != null) return;
    final saved = await _storage.read(key: _sessionKey);
    if (saved == null) return;
    final auth = runtime.client.auth;
    if (saved.startsWith('{')) {
      final session = jsonDecode(saved) as Map<String, Object?>;
      auth.sessionToken = session['token'] as String;
      await _useAccount(
        AppUser.fromJson(session['user'] as Map<String, Object?>),
      );
      return;
    }

    // Migrate the session format used before StoreKit bindings were cached.
    auth.sessionToken = saved;
    try {
      final profile = (await auth.me().timeout(_requestTimeout)).user;
      await _saveSession(profile, saved);
    } on IndiebaseError catch (error) {
      if (error.code != 'unauthorized') rethrow;
      await _clearSession();
    }
  }

  Future<EmailVerificationDelivery?> signIn({
    required String email,
    required String password,
    required bool register,
  }) async {
    final auth = runtime.client.auth;
    final result = register
        ? await auth.register(email: email, password: password)
        : await auth.login(email: email, password: password);
    final token = result.sessionToken;
    if (token == null || token.isEmpty) {
      throw StateError('Missing Indiebase session');
    }
    try {
      await _saveSession(result.user, token);
    } catch (_) {
      auth.sessionToken = null;
      _resetAccount();
      rethrow;
    }
    return result.emailVerification;
  }

  Future<void> _saveSession(AppUser account, String token) async {
    await _storage.write(
      key: _sessionKey,
      value: jsonEncode({
        'token': token,
        'user': {
          'id': account.id,
          'email': account.email,
          'emailVerified': account.emailVerified,
        },
      }),
    );
    await _useAccount(account);
  }

  Future<void> _useAccount(AppUser account) async {
    if (user?.id != account.id) _resetAccount();
    user = account;
    if (usesApple) {
      _appleAccountToken = await _storage.read(
        key: _appleBindingKey(account.id),
      );
    }
  }

  Future<void> verifyEmail(String code) async {
    final auth = runtime.client.auth;
    final result = await auth.verifyEmail(code);
    await _saveSession(result.user, auth.sessionToken!);
  }

  Future<bool> resendVerificationEmail() async {
    final auth = runtime.client.auth;
    final result = await auth.resendVerificationEmail();
    await _saveSession(result.user, auth.sessionToken!);
    final status = result.emailVerification?.status;
    return status == 'queued' || status == 'sent';
  }

  Future<void> signOut() async {
    try {
      await runtime.client.auth.logout();
    } on IndiebaseError catch (error) {
      if (error.code != 'unauthorized') rethrow;
    }
    await _clearSession();
  }

  Future<void> _clearSession() async {
    runtime.client.auth.sessionToken = null;
    _resetAccount();
    await _storage.delete(key: _sessionKey);
  }

  void _resetAccount() {
    user = null;
    _appleAccountToken = null;
    _membershipSnapshot = null;
    _expiryTimer?.cancel();
    pending = false;
    applePaymentReceived = false;
  }

  Future<void> loadOffer() async {
    if (_disposed) return;
    if (!loadsPriceIndependently) {
      await _loadOffer();
      return;
    }
    if (_loadingPrice.value) return;
    _loadingPrice.value = true;
    try {
      if (_hasGooglePlayPlan) {
        _usesGooglePlayPricing = await _installedFromGooglePlay();
      }
      if (_disposed) return;
      if (!_usesIosPricing && !usesGooglePlayPricing) {
        await _loadOffer();
        return;
      }
      final price = await _loadStorePrice(
        runtime,
        usesApple ? appleProductId : googleProductId,
        usesApple ? null : googleBasePlanId,
      );
      if (_disposed) return;
      localizedPrice = price;
      if (usesApple) _offerAvailable.value = price != null;
    } finally {
      if (!_disposed) _loadingPrice.value = false;
    }
    if (!_disposed && usesGooglePlayPricing && usesPaddle) {
      await _loadPaddleOffer();
    }
  }

  static Future<bool> _installedFromGooglePlay() async {
    try {
      final app = await PackageInfo.fromPlatform().timeout(
        const Duration(seconds: 2),
      );
      return app.installerStore == 'com.android.vending';
    } on Exception {
      return false;
    }
  }

  Future<void> _loadOffer() async {
    if (usesApple) {
      final products = await SK2Product.products([appleProductId]);
      if (_disposed) return;
      final product = products
          .where((product) => product.id == appleProductId)
          .firstOrNull;
      final period = product?.subscription?.subscriptionPeriod;
      localizedPrice =
          period?.unit == SK2SubscriptionPeriodUnit.year && period?.value == 1
          ? product?.displayPrice
          : null;
      _offerAvailable.value = localizedPrice != null;
    } else if (usesPaddle) {
      final available = await _loadPaddleOffer();
      if (available != null && !usesGooglePlayPricing) {
        localizedPrice = await _previewPaddlePrice(
          Uri.parse(runtime.projectEndpoint),
          available.storefront,
          available.offer,
        );
      }
    }
  }

  Future<({PaymentStorefront storefront, PaymentOffer offer})?>
  _loadPaddleOffer() async {
    final storefront = await runtime.client.payments.storefront().timeout(
      _requestTimeout,
    );
    final offer = _requiresSandbox && storefront.environment != 'sandbox'
        ? null
        : storefront.offers
              .where(
                (offer) =>
                    offer.key == paddleOfferKey &&
                    offer.entitlementKey == entitlementKey,
              )
              .firstOrNull;
    if (_disposed) return null;
    _offerAvailable.value = offer != null;
    if (offer == null || _paddlePriceId != offer.priceId) {
      if (!usesGooglePlayPricing) localizedPrice = null;
      _paddlePriceId = offer?.priceId;
    }
    return offer == null ? null : (storefront: storefront, offer: offer);
  }

  Future<void> refresh({bool restoreApple = false}) async {
    var account = user;
    if (account == null || _disposed) return;
    if (!account.emailVerified) {
      final auth = runtime.client.auth;
      try {
        account = (await auth.me().timeout(_requestTimeout)).user;
      } on IndiebaseError catch (error) {
        if (error.code != 'unauthorized') rethrow;
        await _clearSession();
        return;
      }
      if (!account.emailVerified || _disposed) return;
      await _saveSession(account, auth.sessionToken!);
    }
    try {
      if (usesApple) {
        if (_appleAccountToken == null) await _prepareAppleBinding(account.id);
        if (restoreApple) await AppStore().sync();
        await _verifyApplePurchases(includeCurrent: restoreApple || pending);
      }
    } finally {
      await _refreshMemberships(account.id);
    }
  }

  Future<void> _prepareAppleBinding(String userId) async {
    final account = await runtime.client.iap.account().timeout(_requestTimeout);
    if (user?.id != userId || _disposed) return;
    _appleAccountToken = account.appleAppAccountToken;
    await _storage.write(
      key: _appleBindingKey(userId),
      value: _appleAccountToken,
    );
  }

  Future<void> _refreshMemberships(String userId) async {
    final AccountMemberships snapshot;
    try {
      snapshot = await runtime.client.entitlements.memberships().timeout(
        _requestTimeout,
      );
    } on IndiebaseError catch (error) {
      if (error.code != 'unauthorized') rethrow;
      if (user?.id == userId && !_disposed) await _clearSession();
      return;
    }
    if (user?.id != userId || _disposed) return;
    _membershipSnapshot = snapshot;
    _membershipRevision.value++;
    _scheduleExpiry();
    if (hasPaidAccess) {
      pending = false;
      applePaymentReceived = false;
      if (usesPaddle) await _storage.delete(key: _checkoutKey(userId));
    }
  }

  void _scheduleExpiry() {
    _expiryTimer?.cancel();
    final expiry = memberships
        .where(isMembershipActive)
        .map((item) => item.expiresAt)
        .nonNulls
        .fold<int?>(
          null,
          (next, item) => next == null || item < next ? item : next,
        );
    if (expiry == null) return;
    _expiryTimer = Timer(
      DateTime.fromMillisecondsSinceEpoch(expiry * 1000)
          .difference(DateTime.now()),
      () {
        _membershipRevision.value++;
        _scheduleExpiry();
        unawaited(refreshInBackground());
      },
    );
  }

  Future<void> startTrial() async {
    final account = user;
    if (account == null || active || availableTrial == null) return;
    await runtime.client.entitlements.startTrial(entitlementKey);
    await _refreshMemberships(account.id);
  }

  Future<void> redeem(String code) async {
    final account = user;
    if (account == null || !usesPaddle) return;
    await runtime.client.entitlements.redeem(code);
    await _refreshMemberships(account.id);
  }

  Future<void> manage(Membership membership) async {
    final checkoutId = membership.paddleCheckoutId;
    final url = checkoutId == null
        ? Uri.tryParse(membership.managementUrl ?? '')
        : await runtime.client.payments.openBillingPortal(checkoutId);
    await _openExternal(url);
  }

  Future<void> _openExternal(Uri? uri) async {
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        !await _launch(uri)) {
      throw StateError('Could not open payment link');
    }
  }

  Future<void> purchase() async {
    final account = user;
    if (account == null || !account.emailVerified || !offerAvailable) {
      throw StateError('No subscription is available for this account');
    }
    if (usesApple) {
      if (hasPaidAccess) return;
      await _purchaseApple();
      return;
    }

    await _refreshMemberships(account.id);
    if (hasPaidAccess || user == null) return;
    if (_requiresSandbox) {
      if (await _loadPaddleOffer() == null) {
        throw StateError('Sandbox offer is unavailable');
      }
    }

    final key = _checkoutKey(account.id);
    var actionId = await _storage.read(key: key);
    if (actionId == null) {
      actionId = const Uuid().v4();
      await _storage.write(key: key, value: actionId);
    }
    final PaymentCheckout checkout;
    try {
      checkout = await runtime.client.payments.createCheckout(
        offerKey: paddleOfferKey,
        idempotencyKey: actionId,
      );
    } on IndiebaseError catch (error) {
      if (error.code != 'payment_entitlement_active') rethrow;
      await _refreshMemberships(account.id);
      if (hasPaidAccess || user == null) return;
      rethrow;
    }
    await _openExternal(Uri.tryParse(checkout.checkoutUrl ?? ''));
    pending = true;
  }

  Future<void> _purchaseApple() async {
    final token = _appleAccountToken;
    if (token == null) {
      throw StateError('StoreKit account binding is unavailable');
    }
    final current = await SK2Transaction.currentEntitlements();
    if (!current.any((item) => _matchesApplePurchase(item, token))) {
      final result = await SK2Product.purchase(
        appleProductId,
        options: SK2ProductPurchaseOptions(appAccountToken: token),
      );
      switch (result) {
        case SK2ProductPurchaseResult.userCancelled:
          return;
        case SK2ProductPurchaseResult.unverified:
          throw StateError('StoreKit could not verify the purchase');
        case SK2ProductPurchaseResult.pending:
          pending = true;
          return;
        case SK2ProductPurchaseResult.success:
          break;
      }
    }
    pending = true;
    applePaymentReceived = true;
    unawaited(Future<void>.delayed(Duration.zero, refreshInBackground));
  }

  bool _matchesApplePurchase(SK2Transaction purchase, String token) =>
      purchase.productId == appleProductId &&
      purchase.appAccountToken?.toLowerCase() == token.toLowerCase();

  Future<void> _verifyApplePurchases({required bool includeCurrent}) async {
    final token = _appleAccountToken;
    if (token == null) return;
    final unfinished = await SK2Transaction.unfinishedTransactions();
    final purchases = {
      if (includeCurrent)
        for (final purchase in await SK2Transaction.currentEntitlements())
          purchase.id: purchase,
      for (final purchase in unfinished) purchase.id: purchase,
    };
    final iap = runtime.client.iap;
    final unfinishedIds = unfinished.map((purchase) => purchase.id).toSet();
    for (final purchase in purchases.values) {
      if (!_matchesApplePurchase(purchase, token)) continue;
      final expiresAt = int.tryParse(purchase.expirationDate ?? '');
      if (expiresAt != null &&
          expiresAt > DateTime.now().millisecondsSinceEpoch) {
        pending = true;
        applePaymentReceived = true;
      }
      final verification = await iap
          .verifyApple(purchase.id)
          .timeout(_requestTimeout);
      if (!verification.verified || !verification.granted) continue;
      if (unfinishedIds.contains(purchase.id)) {
        await SK2Transaction.finish(int.parse(purchase.id));
      }
    }
  }
}
