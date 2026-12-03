import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../ui/dialogs/app_notification.dart';

class LegalDocumentView extends StatefulWidget {
  const LegalDocumentView({super.key, required this.url});

  final Uri url;

  @override
  State<LegalDocumentView> createState() => _LegalDocumentViewState();
}

class _LegalDocumentViewState extends State<LegalDocumentView> {
  WebViewController? _controller;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (WebViewPlatform.instance != null) {
      final controller = WebViewController();
      _controller = controller;
      unawaited(_configure(controller));
    }
  }

  Future<void> _configure(WebViewController controller) async {
    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _navigate,
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame != false) _showLoadError();
          },
          onHttpError: (error) {
            final url = error.request?.uri ?? error.response?.uri;
            if (url == null || url == widget.url) _showLoadError();
          },
        ),
      );
      if (mounted) await _load(controller);
    } catch (_) {
      _showLoadError();
    }
  }

  NavigationDecision _navigate(NavigationRequest request) {
    final url = Uri.tryParse(request.url);
    if (url == null) return NavigationDecision.prevent;
    final https = url.scheme == 'https' && url.host.isNotEmpty;
    if (https && url.origin == widget.url.origin) {
      return NavigationDecision.navigate;
    }
    if (request.isMainFrame && (https || url.scheme == 'mailto')) {
      unawaited(_openInBrowser(url));
    }
    return NavigationDecision.prevent;
  }

  Future<void> _load(WebViewController controller) async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      await controller.loadRequest(widget.url);
    } catch (_) {
      _showLoadError();
    }
  }

  void _showLoadError() {
    if (mounted) {
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _openInBrowser(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Show the same feedback when the platform cannot open the URL.
    }
    if (!mounted) return;
    showAppNotification(
      context,
      message: AppLocalizations.of(context).settingsContactLinkUnavailable,
    );
  }

  Widget _buildWebView(WebViewController controller) {
    final params = PlatformWebViewWidgetCreationParams(
      controller: controller.platform,
      // Claim vertical drags before the surrounding settings scroll view.
      gestureRecognizers: const {
        Factory<VerticalDragGestureRecognizer>(
          VerticalDragGestureRecognizer.new,
        ),
      },
    );
    // The Android texture layer can report stale touch offsets as the route slides.
    return WebViewWidget.fromPlatformCreationParams(
      params: controller.platform is AndroidWebViewController
          ? AndroidWebViewWidgetCreationParams.fromPlatformWebViewWidgetCreationParams(
              params,
              displayWithHybridComposition: true,
            )
          : params,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = _controller;
    final openInBrowser = TextButton(
      onPressed: () => _openInBrowser(widget.url),
      child: Text(l10n.settingsOpenInBrowser),
    );
    if (controller == null) return Center(child: openInBrowser);

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildWebView(controller),
        if (_loading)
          const ColoredBox(
            color: Colors.black,
            child: Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          ),
        if (_failed)
          ColoredBox(
            color: Colors.black,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l10n.settingsContactLinkUnavailable,
                    style: const TextStyle(color: Colors.white70),
                  ),
                  TextButton(
                    onPressed: () => _configure(controller),
                    child: Text(l10n.retry),
                  ),
                  openInBrowser,
                ],
              ),
            ),
          ),
      ],
    );
  }
}
