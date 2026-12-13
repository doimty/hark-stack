import UIKit
@_weakLinked import WebKit

/// Unified login channel (fluxdo-derived design, original code):
/// one WKWebView on https://app.hark.com/login for email + Google + Apple.
/// - Full Safari UA (same as native requests) so Google accepts the webview.
/// - iOS 15 polyfill injected at document start, main frame only.
/// - JS errors reported to log for white-screen diagnosis.
/// - window.open popups handled in-place / new webview.
/// - Success = in-webview fetch of /api/auth/get-session returns a user,
///   then cookies read via WKHTTPCookieStore.getAllCookies (HttpOnly incl.),
///   with brief retries.
/// - Default website data store kept so the web session can silently
///   re-login later; stale auth cookies are NOT injected before login and
///   cookie write-back is paused during login.
final class WebLoginViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKHTTPCookieStoreObserver {
    private let completion: (Result<String, HarkError>) -> Void
    private var webView: WKWebView!
    private var pollTimer: Timer?
    private var finished = false
    private var checking = false
    private let startedAt = Date()
    private let timeout: TimeInterval = 600
    private var popupWebView: WKWebView?

    init(completion: @escaping (Result<String, HarkError>) -> Void) {
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "登录 Hark"
        view.backgroundColor = Theme.bg
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消", style: .plain, target: self, action: #selector(cancelTapped))

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        // Polyfill + error reporter at document start, main frame only.
        if let path = Bundle.main.path(forResource: "polyfill", ofType: "js"),
           let source = try? String(contentsOfFile: path, encoding: .utf8) {
            config.userContentController.addUserScript(WKUserScript(
                source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let errorReporter = """
        window.addEventListener('error', function(e) {
          try { window.webkit.messageHandlers.harkJsError.postMessage(
            String(e.message || 'error') + ' @ ' + String(e.filename || '') + ':' + String(e.lineno || 0)); } catch (_) {}
        });
        window.addEventListener('unhandledrejection', function(e) {
          try { window.webkit.messageHandlers.harkJsError.postMessage(
            'unhandledrejection: ' + String(e.reason && e.reason.message || e.reason)); } catch (_) {}
        });
        """
        config.userContentController.addUserScript(WKUserScript(
            source: errorReporter, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(self, name: "harkJsError")

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.customUserAgent = HarkAPI.safariUA
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        view.addSubview(webView)
        if let url = URL(string: "https://app.hark.com/login") {
            webView.load(URLRequest(url: url))
        }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    @objc private func cancelTapped() {
        finish(.failure(HarkError("已取消登录")))
    }

    private func finish(_ result: Result<String, HarkError>) {
        guard !finished else { return }
        finished = true
        pollTimer?.invalidate()
        pollTimer = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "harkJsError")
        dismiss(animated: true) { [completion] in
            completion(result)
        }
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        if message.name == "harkJsError" {
            NSLog("[hark-web-login] JS error: %@", String(describing: message.body))
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        finish(.failure(HarkError(
            "无法打开 Hark 登录页：\(error.localizedDescription)。当前网络可能无法直连，请检查网络、系统代理或 VPN 后重试")))
    }

    // window.open popups (Google OAuth often uses them): load in a child
    // webview sharing the same configuration/data store.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        let popup = WKWebView(frame: view.bounds, configuration: configuration)
        popup.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        popup.customUserAgent = HarkAPI.safariUA
        popup.navigationDelegate = self
        popup.uiDelegate = self
        view.addSubview(popup)
        popupWebView = popup
        if let url = navigationAction.request.url {
            popup.load(URLRequest(url: url))
        }
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView === popupWebView {
            popupWebView?.removeFromSuperview()
            popupWebView = nil
        }
    }

    private func poll() {
        guard !finished, !checking else { return }
        if Date().timeIntervalSince(startedAt) > timeout {
            finish(.failure(HarkError("登录超时，未检测到登录会话，请重试")))
            return
        }
        checking = true
        // Success detection: session endpoint from inside the webview
        // (same-origin fetch on hark.com; app.hark.com fallback).
        let script = """
        const paths = ['/api/auth/get-session', 'https://app.hark.com/api/auth/get-session'];
        for (const p of paths) {
          try {
            const r = await fetch(p, { credentials: 'include' });
            const t = await r.text();
            if (t && t.includes('"user"') && !t.includes('"user":null')) return t;
          } catch (e) {}
        }
        return '';
        """
        webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self, !self.finished else { return }
            switch result {
            case .success(let value):
                let text = (value as? String) ?? ""
                if text.contains("\"user\"") {
                    self.captureCookies(retriesLeft: 15)
                } else {
                    self.checking = false
                }
            case .failure:
                self.checking = false
            }
        }
    }

    private func captureCookies(retriesLeft: Int) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self, !self.finished else { return }
            let harkCookies = cookies.filter { cookie in
                let domain = CookieJar.normalizeDomain(cookie.domain)
                return domain == "hark.com" || domain.hasSuffix(".hark.com")
            }
            let hasSession = harkCookies.contains {
                $0.name.contains("session_token") && !$0.value.isEmpty
            }
            if !hasSession {
                if retriesLeft > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        self.captureCookies(retriesLeft: retriesLeft - 1)
                    }
                } else {
                    self.checking = false
                    self.finish(.failure(HarkError("已登录，但读取登录会话失败，请重试")))
                }
                return
            }
            if let packet = Self.serialize(harkCookies) {
                self.finish(.success(packet))
            } else {
                self.checking = false
                self.finish(.failure(HarkError("已登录，但读取登录会话失败，请重试")))
            }
        }
    }

    private static func serialize(_ cookies: [HTTPCookie]) -> String? {
        let items: [CookieJar.Cookie] = cookies.compactMap { cookie in
            guard ["/", "/api", "/api/"].contains(cookie.path) else { return nil }
            return CookieJar.Cookie(
                name: cookie.name, value: cookie.value, domain: cookie.domain,
                path: cookie.path, secure: cookie.isSecure, httpOnly: cookie.isHTTPOnly,
                sameSite: nil,
                expirationDate: cookie.expiresDate?.timeIntervalSince1970)
        }
        guard items.contains(where: { $0.name.contains("session_token") }),
              let data = try? JSONEncoder().encode(items) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
