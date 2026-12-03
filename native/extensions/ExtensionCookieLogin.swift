import Foundation
import WebKit
#if os(iOS) && targetEnvironment(simulator)
import Network
#endif
#if os(iOS)
import Flutter
import UIKit
#else
import FlutterMacOS
import AppKit
#endif

/// A new nonpersistent website store is created for every interactive login.
/// No operation can read another WebView, the default store or the system browser.
@MainActor
final class ExtensionCookieLogin: NSObject, WKNavigationDelegate {
  private var web: WKWebView?
  private var reply: FlutterResult?
  private var names = Set<String>()
  private var scope: URL?
  private var loginURL: URL?
  #if os(iOS)
  private var sheet: UINavigationController?
  #else
  private var sheet: NSWindow?
  #endif

  static func register(_ messenger: FlutterBinaryMessenger) {
    let login = ExtensionCookieLogin()
    let channel = FlutterMethodChannel(name: "com.deskbtm.musaic/extension_cookie_login", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "login" else { result(FlutterMethodNotImplemented); return }
      login.start(call.arguments, result)
    }
  }

  private func start(_ args: Any?, _ result: @escaping FlutterResult) {
    guard reply == nil, let args = args as? [String: Any], let raw = args["loginUrl"] as? String,
      let target = args["sessionUrl"] as? String, let url = URL(string: raw), let api = URL(string: target),
      let host = url.host, url.user == nil, url.password == nil,
      api.host != nil, api.user == nil, api.password == nil,
      api.scheme == "https", url.scheme == "https", (api.port ?? 443) == 443, (url.port ?? 443) == 443,
      let allowed = args["names"] as? [String], !allowed.isEmpty
    else { result(FlutterError(code: "unavailable", message: nil, details: nil)); return }
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    #if os(iOS) && targetEnvironment(simulator)
    // The integration host routes these two reserved names to its loopback TLS fixture.
    // WebKit still verifies the server certificate in the disposable simulator.
    if _isDebugAssertConfiguration(), #available(iOS 17.0, *),
       host == "accounts.records.example.org", api.host == "api.records.example.org",
       let number = args["fixtureProxyPort"] as? NSNumber, let rawPort = UInt16(exactly: number.intValue),
       rawPort > 0, let port = NWEndpoint.Port(rawValue: rawPort) {
      config.websiteDataStore.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port))]
    }
    #endif
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    let page = WKWebView(frame: .zero, configuration: config)
    page.navigationDelegate = self
    reply = result
    loginURL = url
    scope = api
    names = Set(allowed)
    web = page
    #if os(iOS)
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    guard var presenter = windows.first(where: { $0.isKeyWindow })?.rootViewController else { finish(nil); return }
    while let next = presenter.presentedViewController { presenter = next }
    let controller = UIViewController()
    controller.view = page
    controller.title = host
    controller.navigationItem.prompt = args["sourceId"] as? String
    controller.navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
    controller.navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(confirm))
    let panel = UINavigationController(rootViewController: controller)
    panel.modalPresentationStyle = .formSheet
    panel.isModalInPresentation = true
    sheet = panel
    presenter.present(panel, animated: true)
    #else
    guard let parent = NSApp.keyWindow ?? NSApp.mainWindow else { finish(nil); return }
    let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 590, height: 650), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    panel.title = host
    panel.subtitle = args["sourceId"] as? String ?? ""
    let controls = NSStackView(views: [
      NSButton(title: args["cancel"] as? String ?? "Cancel", target: self, action: #selector(cancel)),
      NSButton(title: args["done"] as? String ?? "Done", target: self, action: #selector(confirm))
    ])
    let content = NSStackView(views: [page, controls])
    content.orientation = .vertical
    content.alignment = .centerX
    panel.contentView = content
    page.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
    sheet = panel
    parent.beginSheet(panel) { [weak self, weak panel] _ in
      guard let self, let panel, self.sheet === panel else { return }
      self.finish(nil)
    }
    #endif
    page.load(URLRequest(url: url))
  }

  private func permits(_ url: URL?) -> Bool {
    guard let url, url.scheme == "https", url.user == nil, url.password == nil else { return false }
    return [loginURL, scope].contains { origin in
      guard let origin else { return false }
      return url.host == origin.host && (url.port ?? 443) == (origin.port ?? 443)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    decisionHandler(permits(action.request.url) ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    decisionHandler(permits(response.response.url) ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    guard permits(webView.url), let host = webView.url?.host else { return }
    #if os(iOS)
    sheet?.topViewController?.title = host
    #else
    sheet?.title = host
    #endif
  }

  @objc private func cancel() { finish(nil) }
  @objc private func confirm() {
    guard let page = web, let api = scope, let host = api.host, permits(page.url) else { return }
    let store = page.configuration.websiteDataStore.httpCookieStore
    let collect: @MainActor @Sendable ([HTTPCookie]) -> Void = { [weak self, weak page] cookies in
      guard let self, let page, self.web === page else { return }
      let date = DateFormatter()
      date.locale = Locale(identifier: "en_US_POSIX")
      date.timeZone = TimeZone(secondsFromGMT: 0)
      date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
      let lines = cookies.compactMap { cookie -> String? in
        let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard self.names.contains(cookie.name),
          !cookie.value.contains(";"), !cookie.path.contains(";") else { return nil }
        var line = "\(cookie.name)=\(cookie.value); Path=\(cookie.path)"
        if domain != host { line += "; Domain=" + domain }
        if let expiration = cookie.expiresDate, !cookie.isSessionOnly { line += "; Expires=" + date.string(from: expiration) }
        if cookie.isSecure { line += "; Secure" }
        if cookie.isHTTPOnly { line += "; HttpOnly" }
        return line
      }
      self.finish(lines)
    }
    #if compiler(>=6.4)
    if #available(iOS 27.0, macOS 27.0, *) {
      store.getCookies(for: api, completionHandler: collect)
      return
    }
    #endif
    store.getAllCookies { cookies in
      collect(cookies.filter { cookie in
        // Older WebKit versions expose domain cookies with a leading dot.
        let domain = cookie.domain.lowercased()
        let domainMatches = host == domain ||
          (domain.hasPrefix(".") && (host == String(domain.dropFirst()) || host.hasSuffix(domain)))
        let path = cookie.path
        let pathMatches = api.path == path || api.path.hasPrefix(path.hasSuffix("/") ? path : path + "/")
        return domainMatches && pathMatches
      })
    }
  }

  private func finish(_ value: Any?) {
    guard let result = reply, web != nil else { return }
    let complete = {
      self.reply = nil
      result(value)
    }
    web?.stopLoading()
    web?.navigationDelegate = nil
    web = nil
    scope = nil
    loginURL = nil
    names.removeAll()
    let panel = sheet
    sheet = nil
    #if os(iOS)
    // A following sign-in can start as soon as Flutter receives the reply.
    // Let UIKit finish removing this presenter before returning that reply.
    if let panel, panel.presentingViewController != nil {
      panel.dismiss(animated: true, completion: complete)
    } else {
      complete()
    }
    #else
    if let panel { panel.sheetParent?.endSheet(panel); panel.orderOut(nil) }
    complete()
    #endif
  }
}
