import 'dart:async';
import 'dart:convert';

import 'package:indiebase/indiebase.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Reads the localized annual total through Paddle.js using the public storefront.
Future<String?> previewPaddleAnnualPrice(
  Uri storefrontUrl,
  PaymentStorefront storefront,
  PaymentOffer offer,
) async {
  if (WebViewPlatform.instance == null) return null;
  final controller = WebViewController();
  final result = Completer<String?>();
  void complete(String? value) {
    if (!result.isCompleted) result.complete(value);
  }

  final origin = storefrontUrl.origin;
  final config = jsonEncode({
    'sandbox': storefront.environment == 'sandbox',
    'token': storefront.clientToken,
    'priceId': offer.priceId,
  }).replaceAll('<', r'\u003c');
  final html =
      '''
<!doctype html>
<html><head><meta charset="utf-8">
<script src="https://cdn.paddle.com/paddle/v2/paddle.js"></script>
<script>
(async () => {
  const config = $config;
  try {
    if (config.sandbox) Paddle.Environment.set("sandbox");
    Paddle.Initialize({ token: config.token });
    const { data } = await Paddle.PricePreview({
      items: [{ priceId: config.priceId, quantity: 1 }],
    });
    const item = data.details.lineItems.find(item => item.price.id === config.priceId);
    const cycle = item?.price.billingCycle;
    const total = cycle?.interval === "year" && cycle.frequency === 1
      ? item.formattedTotals.total : "";
    MusaicPrice.postMessage(typeof total === "string" ? total : "");
  } catch {
    MusaicPrice.postMessage("");
  }
})();
</script></head><body></body></html>''';

  try {
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) =>
            !request.isMainFrame ||
                request.url == origin ||
                request.url == '$origin/'
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onWebResourceError: (error) {
          if (error.isForMainFrame == true) complete(null);
        },
      ),
    );
    await controller.addJavaScriptChannel(
      'MusaicPrice',
      onMessageReceived: (message) {
        final total = message.message.trim();
        complete(total.isEmpty ? null : total);
      },
    );
    await controller.loadHtmlString(html, baseUrl: '$origin/');
    return await result.future.timeout(const Duration(seconds: 8));
  } on Exception {
    return null;
  } finally {
    try {
      await controller.removeJavaScriptChannel('MusaicPrice');
    } on Exception {
      // The native controller may already be gone when the app closes.
    }
  }
}
