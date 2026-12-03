package com.deskbtm.musaic

import android.app.Activity
import android.app.AlertDialog
import android.net.Uri
import android.webkit.WebResourceResponse
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.CookieManagerCompat
import androidx.webkit.ProfileStore
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

internal fun registerExtensionCookieLogin(activity: Activity, messenger: BinaryMessenger) {
    var busy = false
    MethodChannel(messenger, "com.deskbtm.musaic/extension_cookie_login").setMethodCallHandler { call, result ->
        if (call.method != "login") { result.notImplemented(); return@setMethodCallHandler }
        val login = Uri.parse(call.argument<String>("loginUrl") ?: "")
        val api = Uri.parse(call.argument<String>("sessionUrl") ?: "")
        val sourceId = call.argument<String>("sourceId").orEmpty()
        val names = call.argument<List<String>>("names")?.toSet().orEmpty()
        fun valid(url: Uri) = url.scheme == "https" && !url.host.isNullOrBlank() && url.userInfo == null && url.port in listOf(-1, 443)
        fun permits(url: Uri) = valid(url) && (url.host == login.host || url.host == api.host)
        if (busy || !valid(login) || !valid(api) || names.isEmpty() ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.GET_COOKIE_INFO)) {
            result.error("isolatedWebViewUnavailable", null, null)
            return@setMethodCallHandler
        }
        val profiles = ProfileStore.getInstance()
        val prefix = "musaic-extension-login-"
        val name = prefix + UUID.randomUUID()
        val page = runCatching { WebView(activity) }.getOrElse {
            result.error("isolatedWebViewUnavailable", null, null)
            return@setMethodCallHandler
        }
        busy = true
        var finished = false
        fun finish(cookies: List<String>?) {
            if (finished) return
            finished = true
            page.stopLoading()
            (page.parent as? android.view.ViewGroup)?.removeView(page)
            page.destroy()
            runCatching { profiles.deleteProfile(name) }
            busy = false
            result.success(cookies)
        }
        try {
            // Clean up abandoned one-use profiles after process death.
            profiles.allProfileNames.filter { it.startsWith(prefix) }.forEach { runCatching { profiles.deleteProfile(it) } }
            WebViewCompat.setProfile(page, name)
            page.settings.javaScriptEnabled = true
            page.settings.domStorageEnabled = true
            page.settings.allowFileAccess = false
            page.settings.allowContentAccess = false
            page.settings.mixedContentMode = android.webkit.WebSettings.MIXED_CONTENT_NEVER_ALLOW
            var dialog: AlertDialog? = null
            page.webViewClient = object : WebViewClient() {
                override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                    if (request.isForMainFrame && !permits(request.url)) {
                        return WebResourceResponse("text/plain", "UTF-8", 403, "Forbidden", emptyMap(), null)
                    }
                    return super.shouldInterceptRequest(view, request)
                }
                override fun onPageStarted(view: WebView, url: String, favicon: android.graphics.Bitmap?) {
                    val current = Uri.parse(url)
                    if (permits(current)) dialog?.setTitle("$sourceId · ${current.host}") else view.stopLoading()
                }
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = !permits(request.url)
                @Deprecated("Legacy WebView")
                override fun shouldOverrideUrlLoading(view: WebView, url: String) = !permits(Uri.parse(url))
            }
            var confirmed: List<String>? = null
            dialog = AlertDialog.Builder(activity).setTitle("$sourceId · ${login.host}").setView(page)
                .setNegativeButton(android.R.string.cancel, null)
                .setPositiveButton(android.R.string.ok) { _, _ ->
                    if (page.url?.let { permits(Uri.parse(it)) } == true) {
                        confirmed = runCatching {
                            val manager = WebViewCompat.getProfile(page).cookieManager
                            CookieManagerCompat.getCookieInfo(manager, api.toString()).filter {
                                it.substringBefore('=').trim() in names
                            }
                        }.getOrDefault(emptyList())
                    }
                }.create()
            dialog.setOnDismissListener { finish(confirmed) }
            dialog.show()
            dialog.window?.setLayout(android.view.ViewGroup.LayoutParams.MATCH_PARENT, android.view.ViewGroup.LayoutParams.MATCH_PARENT)
            page.loadUrl(login.toString())
        } catch (e: RuntimeException) {
            finish(null)
        }
    }
}
