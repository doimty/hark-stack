import UIKit
@_weakLinked import WebKit

/// Email login channel.
///
/// Device test 2026-12-14 (iOS 15.1.1): the full https://app.hark.com/login
/// page renders as a white screen — the Hark frontend bundle needs JS the
/// 15.1 WebKit cannot run (syntax-level gaps cannot be polyfilled).
/// So the primary path is a fluxdo-style lightweight page: local HTML with
/// baseURL https://app.hark.com (same origin), only an email/password
/// form, JS fetch with credentials:'include' to the better-auth email
/// sign-in endpoint. The lightweight page renders the CAPTCHA widget
/// itself (provider + sitekey auto-discovered from Hark's own login
/// page/bundles, or captchaOverride below) and sends the token in the
/// x-captcha-response header — without a token the server answers
/// CAPTCHA_REQUIRED every time, and auto-switching to the full page
/// would just white-screen again, so a captcha failure stays on the
/// lightweight page with a visible message; the full page (polyfill +
/// visible JS-error overlay + blank-page detection) is user-initiated
/// only via the top-right button.
///
/// Success = in-webview fetch of /api/auth/get-session returns a user,
/// then cookies read via WKHTTPCookieStore.getAllCookies (HttpOnly incl.).
/// The webview uses a NON-persistent data store: finishLogin dual-writes
/// the session into WKWebsiteDataStore.default(), so a default-store
/// webview would see another account's session and "log in" as them.
/// The captured session lives in the keychain; the webview needs no
/// persistence of its own.
final class WebLoginViewController: UIViewController, WKNavigationDelegate, WKUIDelegate,
                                    WKScriptMessageHandler {
    private let completion: (Result<String, HarkError>) -> Void
    private var webView: WKWebView!
    private var pollTimer: Timer?
    private var finished = false
    private var checking = false
    private let now: () -> TimeInterval
    private let startedAt: TimeInterval
    private let timeout: TimeInterval
    private let makeWebView: (WKWebViewConfiguration) -> WKWebView
    private var popupWebView: WKWebView?
    private var showingFullPage = false

    /// Hardcode after capturing the real sign-in request, e.g.
    /// ["provider": "turnstile", "sitekey": "0x4AAAA..."]; nil = the
    /// lightweight page auto-discovers provider + sitekey from Hark's
    /// own /login HTML and entry scripts.
    static var captchaOverride: [String: String]? = nil
    private var blankCheckWork: DispatchWorkItem?
    private let statusLabel = InsetLabel(insets: UIEdgeInsets(top: Theme.Space.regular, left: Theme.Space.page, bottom: Theme.Space.regular, right: Theme.Space.page))

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         timeout: TimeInterval = 600,
         makeWebView: @escaping (WKWebViewConfiguration) -> WKWebView = {
             WKWebView(frame: .zero, configuration: $0)
         },
         completion: @escaping (Result<String, HarkError>) -> Void) {
        self.now = now
        self.startedAt = now()
        #if DEBUG && targetEnvironment(simulator)
        self.timeout = UIAutomation.enabled && UIAutomation.holdsEmailSessionProbe ? 12 : timeout
        #else
        self.timeout = timeout
        #endif
        self.makeWebView = makeWebView
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "邮箱登录"
        navigationItem.backButtonTitle = "返回"
        view.backgroundColor = Theme.bg
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消", style: .plain, target: self, action: #selector(cancelTapped))
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完整网页", style: .plain, target: self, action: #selector(fullPageTapped))
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "login.cancel"
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "login.fullPage"
        navigationItem.rightBarButtonItem?.setTitleTextAttributes([
            .font: Theme.Font.body, .foregroundColor: Theme.accent,
        ], for: .normal)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent() // isolate: default store may hold another account's session
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled {
            config.userContentController.addUserScript(WKUserScript(
                source: UIAutomation.loginScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        #endif

        // Polyfill at document start. All frames (the file is small; the
        // fluxdo iframe-explosion came from a full core-js bundle), guarded
        // so it applies once per frame.
        if let path = Bundle.main.path(forResource: "polyfill", ofType: "js"),
           let source = try? String(contentsOfFile: path, encoding: .utf8) {
            config.userContentController.addUserScript(WKUserScript(
                source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        // JS error reporter + visible overlay: a white screen must show
        // the error instead of staying blank.
        let errorReporter = """
        (function () {
          if (window.__harkErrHook) return; window.__harkErrHook = true;
          function show(msg) {
            try { window.webkit.messageHandlers.harkJsError.postMessage(String(msg)); } catch (_) {}
            try {
              var el = document.getElementById('__hark_err');
              if (!el && document.body) {
                el = document.createElement('div');
                el.id = '__hark_err';
                el.style.cssText = 'position:fixed;left:\(Theme.Space.regular)px;right:\(Theme.Space.regular)px;bottom:\(Theme.Space.regular)px;z-index:2147483647;' +
                  'background:rgba(180,30,30,.95);color:#fff;font:\(Theme.TypeSize.caption)px -apple-system;' +
                  'padding:\(Theme.Space.medium)px \(Theme.Space.regular)px;border-radius:\(Theme.Radius.control)px;word-break:break-all;';
                document.body.appendChild(el);
              }
              if (el) el.textContent = '页面脚本错误：' + msg;
            } catch (_) {}
          }
          window.addEventListener('error', function (e) {
            show((e.message || 'error') + ' @ ' + (e.filename || '') + ':' + (e.lineno || 0));
          });
          window.addEventListener('unhandledrejection', function (e) {
            show('unhandledrejection: ' + (e.reason && e.reason.message || e.reason));
          });
        })();
        """
        config.userContentController.addUserScript(WKUserScript(
            source: errorReporter, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        config.userContentController.add(self, name: "harkJsError")
        config.userContentController.add(self, name: "harkLoginEvent")
        config.userContentController.add(self, name: "harkSessionCheck")

        webView = makeWebView(config)
        webView.accessibilityIdentifier = "login.webView"
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = Theme.bg
        webView.scrollView.keyboardDismissMode = .interactive
        webView.customUserAgent = HarkAPI.safariUA
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        statusLabel.font = Theme.Font.detail
        statusLabel.textColor = .white
        statusLabel.backgroundColor = Theme.toastBg
        Theme.round(statusLabel)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        statusLabel.isHidden = true
        view.addSubview(statusLabel)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Layout.pageInset),
            statusLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Layout.pageInset),
            statusLabel.bottomAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.medium),
        ])

        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled {
            config.websiteDataStore.httpCookieStore.setCookie(UIAutomation.cookie) { [weak self] in
                self?.loadLightweightPage()
            }
        } else { loadLightweightPage() }
        #else
        loadLightweightPage()
        #endif
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    // MARK: pages

    private func loadLightweightPage() {
        showingFullPage = false
        navigationItem.rightBarButtonItem?.title = "完整网页"
        statusLabel.isHidden = true
        var capJSON = "null"
        if let override = Self.captchaOverride,
           let data = try? JSONSerialization.data(withJSONObject: override),
           let text = String(data: data, encoding: .utf8) {
            capJSON = text
        }
        let html = Self.lightweightHTML.replacingOccurrences(of: "__HARK_CAP__", with: capJSON)
        webView.loadHTMLString(html, baseURL: URL(string: "https://app.hark.com"))
    }

    private func loadFullPage() {
        showingFullPage = true
        navigationItem.rightBarButtonItem?.title = "简易登录"
        if let url = URL(string: "https://app.hark.com/login") {
            webView.load(URLRequest(url: url))
        }
        scheduleBlankCheck()
    }

    @objc private func fullPageTapped() {
        if showingFullPage { loadLightweightPage() } else { loadFullPage() }
    }

    /// After the full page loads, if the body is (near-)empty it white-
    /// screened on this WebKit: say so and offer the lightweight page.
    private func scheduleBlankCheck() {
        blankCheckWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.showingFullPage, !self.finished else { return }
            self.webView.evaluateJavaScript(
                "(document.body ? document.body.innerText.trim().length : 0)") { [weak self] value, _ in
                guard let self, self.showingFullPage, !self.finished else { return }
                let length = (value as? NSNumber)?.intValue ?? 0
                if length < 8 {
                    self.statusLabel.text = "完整网页在此系统上白屏，已可切换「简易登录」"
                    self.statusLabel.isHidden = false
                }
            }
        }
        blankCheckWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    @objc private func cancelTapped() {
        finish(.failure(HarkError("已取消登录")))
    }

    private func finish(_ result: Result<String, HarkError>) {
        guard !finished else { return }
        finished = true
        pollTimer?.invalidate()
        pollTimer = nil
        blankCheckWork?.cancel()
        blankCheckWork = nil
        checking = false
        webView.stopLoading()
        popupWebView?.stopLoading()
        webView.configuration.userContentController
            .removeScriptMessageHandler(forName: "harkJsError")
        webView.configuration.userContentController
            .removeScriptMessageHandler(forName: "harkLoginEvent")
        webView.configuration.userContentController
            .removeScriptMessageHandler(forName: "harkSessionCheck")
        if presentingViewController != nil {
            dismiss(animated: true) { [completion] in completion(result) }
        } else {
            completion(result)
        }
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        switch message.name {
        case "harkSessionCheck":
            guard !finished, checking, message.frameInfo.isMainFrame,
                  message.webView === webView,
                  let body = message.body as? [String: Any],
                  let signedIn = body["signedIn"] as? Bool else { return }
            if signedIn {
                captureCookies(retriesLeft: 15)
            } else {
                checking = false
            }
        case "harkJsError":
            NSLog("[hark-web-login] JS error: %@", String(describing: message.body))
            if showingFullPage {
                statusLabel.text = "页面脚本错误：\(String(describing: message.body))"
                statusLabel.isHidden = false
            }
        case "harkLoginEvent":
            // Lightweight page reports: "cap:<provider>:<sitekey>" |
            // "captcha:..." | "error:<msg>" | "ok"
            let event = String(describing: message.body)
            NSLog("[hark-web-login] %@", event)
            if event.hasPrefix("captcha") {
                // Do NOT auto-switch to the full page: it white-screens
                // on iOS 15.1, which would loop straight back here.
                statusLabel.text = "验证码未通过，可点右上角「完整网页」重试"
                statusLabel.isHidden = false
            } else if event.hasPrefix("error:") {
                statusLabel.text = String(event.dropFirst(6))
                statusLabel.isHidden = false
            }
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if showingFullPage { scheduleBlankCheck() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
        if showingFullPage {
            statusLabel.text = "无法打开完整网页：\(error.localizedDescription)"
            statusLabel.isHidden = false
            return
        }
        finish(.failure(HarkError(
            "无法打开 Hark 登录页：\(error.localizedDescription)。当前网络可能无法直连，请检查网络、系统代理或 VPN 后重试")))
    }

    // window.open popups: child webview sharing configuration/data store.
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

    // MARK: session detection + cookie capture

    func poll() {
        guard !finished else { return }
        // A page load, JavaScript fetch or cookie capture may never call back.
        // They must not bypass the deadline or retain the global login lease.
        if now() - startedAt >= timeout {
            finish(.failure(HarkError("登录超时，未检测到登录会话，请重试")))
            return
        }
        guard !checking, !webView.isLoading else { return }
        checking = true
        let script = """
        void (async function () {
          const paths = ['/api/auth/get-session', 'https://app.hark.com/api/auth/get-session'];
          let signedIn = false;
          for (const p of paths) {
            try {
              const r = await fetch(p, { credentials: 'include' });
              const t = await r.text();
              if (t && t.includes('"user"') && !t.includes('"user":null')) {
                signedIn = true;
                break;
              }
            } catch (e) {}
          }
          window.webkit.messageHandlers.harkSessionCheck.postMessage({signedIn: signedIn});
        })();
        """
        // Use the original Objective-C WebKit API. The Result-based Swift
        // callAsyncJavaScript overlay can be absent from simulator runtimes
        // under the app's weak WebKit linkage (a null call site in UI CI).
        // The existing WKScriptMessageHandler carries the asynchronous result.
        webView.evaluateJavaScript(script) { [weak self] _, error in
            if error != nil { self?.checking = false }
        }
    }

    private func captureCookies(retriesLeft: Int) {
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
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

    // MARK: lightweight login page
    //
    // Same-origin (baseURL app.hark.com) minimal form. Posts to the
    // better-auth email endpoint verified from this VM:
    // POST /api/auth/sign-in/email {email, password}
    //   -> 403 {code:"CAPTCHA_REQUIRED"} without a captcha token. The
    //      browser flow only looks invisible because Hark's frontend
    //      runs a captcha widget; this page renders the widget itself
    //      (auto-discovered provider/sitekey, token in the
    //      x-captcha-response header — better-auth captcha plugin
    //      default; confirm by capturing the real request).
    // ES2017-safe JS only, so iOS 15.1 WebKit runs it as-is.
    private static let lightweightHTML = """
    <!doctype html>
    <html lang="zh-CN"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <style>
      :root { color-scheme:light dark; --bg:#fff; --ink:#151518; --muted:#686870;
              --field:#f2f2f7; --hint:#85858d; --accent:#007aff; --primary:#007aff;
              --pressed:#0062cc; --tint:rgba(0,122,255,.10); }
      @media (prefers-color-scheme:dark) {
        :root { --bg:#000; --ink:#fff; --muted:#aeaeb6; --field:#1c1c1e; --hint:#93939b;
                --accent:#52a8ff; --primary:#147deb; --pressed:#1266bf; --tint:rgba(82,168,255,.16); }
      }
      body { margin:0; background:var(--bg); color:var(--ink); font:\(Theme.TypeSize.title)px/\(Theme.Layout.Login.bodyLineHeight) -apple-system,system-ui,sans-serif;
             -webkit-text-size-adjust:100%; }
      .wrap { max-width:\(Theme.Layout.Login.maximumWidth)px; margin:0 auto;
              padding:clamp(\(Theme.Space.section)px,7vh,\(Theme.Layout.Login.maximumTopInset)px) \(Theme.Space.section)px \(Theme.Layout.Login.bottomInset)px; }
      header { text-align:center; margin-bottom:\(Theme.Space.extra)px; }
      .mark { display:block; color:var(--accent); background:var(--tint); margin:0 auto \(Theme.Space.page)px;
              width:\(Theme.Layout.Login.markSize)px; height:\(Theme.Layout.Login.markSize)px; padding:\(Theme.Space.page)px; border-radius:50%; }
      h1 { margin:0 0 \(Theme.Space.small)px; font-size:\(Theme.TypeSize.heading)px; line-height:\(Theme.Layout.Login.headingLineHeight); letter-spacing:\(Theme.Layout.Login.headingTracking)px; }
      .sub { margin:0; font-size:\(Theme.TypeSize.body)px; color:var(--muted); }
      label { display:block; font-size:\(Theme.TypeSize.detail)px; font-weight:500; margin:\(Theme.Space.page)px 0 \(Theme.Space.medium)px \(Theme.Space.xs)px; }
      input, #go { box-sizing:border-box; width:100%; min-height:\(Theme.Layout.actionHeight)px; padding:\(Theme.Space.regular)px \(Theme.Space.page)px; font:inherit;
                   border:none; border-radius:\(Theme.Radius.group)px; -webkit-appearance:none; }
      input { background:var(--field); color:var(--ink); caret-color:var(--accent); outline:none; }
      input::placeholder { color:var(--hint); opacity:1; }
      input:focus { box-shadow:inset 0 0 0 \(Theme.Layout.Login.focusBorder)px var(--accent),0 0 0 \(Theme.Layout.Login.focusHalo)px var(--tint); }
      #go { margin-top:\(Theme.Space.section)px; font-weight:600; color:#fff; background:var(--primary);
            -webkit-tap-highlight-color:transparent; }
      #go:active { background:var(--pressed); }
      #go:disabled { opacity:.55; }
      #msg { margin-top:\(Theme.Space.page)px; font-size:\(Theme.TypeSize.detail)px; line-height:\(Theme.Layout.Login.noticeLineHeight); color:#ff3b30; text-align:center;
             overflow-wrap:anywhere; }
      #cap { display:flex; justify-content:center; margin-top:\(Theme.Space.page)px; }
      @media (max-height:\(Theme.Layout.Login.compactHeight)px) {
        .wrap { padding-top:\(Theme.Space.large)px; } .mark { display:none; } header { margin-bottom:\(Theme.Space.large)px; }
      }
      @media (max-width:\(Theme.Layout.Login.narrowWidth)px) { .wrap { padding-inline:\(Theme.Space.page)px; } }
      @media (prefers-reduced-motion:no-preference) {
        input { transition:box-shadow .16s; } #go { transition:background-color .14s,opacity .14s; }
      }
    </style></head><body>
    <div class="wrap">
      <header>
        <svg class="mark" aria-hidden="true" viewBox="0 0 36 36" fill="none" stroke="currentColor" stroke-width="2.5">
          <rect x="2.5" y="6.5" width="31" height="23" rx="5"/>
          <path d="M4 9l11.5 9a4 4 0 0 0 5 0L32 9"/>
        </svg>
        <h1>登录 Hark</h1>
        <p class="sub">使用邮箱和密码登录</p>
      </header>
      <label for="email">邮箱</label>
      <input id="email" aria-label="邮箱" type="email" autocomplete="username" autocapitalize="none" placeholder="name@example.com">
      <label for="password">密码</label>
      <input id="password" aria-label="密码" type="password" autocomplete="current-password" placeholder="输入密码">
      <button id="go" type="button">登录</button>
      <div id="msg" role="status"></div>
      <div id="cap"></div>
    </div>
    <script>window.__HARK_CAP = __HARK_CAP__;</script>
    <script>
    (function () {
      var CAP = window.__HARK_CAP || null;
      var CAP_HEADER = 'x-captcha-response';
      var email = document.getElementById('email'), password = document.getElementById('password');
      var go = document.getElementById('go'), msg = document.getElementById('msg');
      var widgetId = null, pending = null, submitting = false;
      function report(v) { try { window.webkit.messageHandlers.harkLoginEvent.postMessage(v); } catch (e) {} }
      function fail(t) { submitting = false; msg.style.color = '#ff3b30'; msg.textContent = t; go.disabled = false; go.textContent = '登录'; }
      function loadScript(src) {
        return new Promise(function (res, rej) {
          if (document.querySelector('script[src="' + src + '"]')) { res(); return; }
          var sc = document.createElement('script'); sc.src = src; sc.async = true;
          sc.onload = function () { res(); };
          sc.onerror = function () { rej(new Error('无法加载验证码脚本')); };
          document.head.appendChild(sc);
        });
      }
      // Find the captcha provider + sitekey in Hark's own login page
      // HTML and entry scripts (same-origin fetch).
      function discover() {
        if (CAP) return Promise.resolve(CAP);
        return fetch('/login', { credentials: 'include' }).then(function (r) { return r.text(); })
          .then(function (html) {
            var srcs = [], m, re = /<(?:script[^>]+src|link[^>]+href)="([^"]+\\.js[^"]*)"/g;
            while ((m = re.exec(html)) !== null) srcs.push(m[1]);
            return Promise.all(srcs.slice(0, 60).map(function (u) {
              return fetch(u).then(function (r) { return r.text(); }).catch(function () { return ''; });
            })).then(function (b) { return html + '\\n' + b.join('\\n'); });
          })
          .then(function (all) {
            var t = all.match(/0x4AAAA[0-9A-Za-z_-]{12,}/);
            if (t) return { provider: 'turnstile', sitekey: t[0] };
            var h = all.match(/hcaptcha[\\s\\S]{0,400}?([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/);
            if (h) return { provider: 'hcaptcha', sitekey: h[1] };
            var g = all.match(/6L[0-9A-Za-z_-]{38}/);
            if (g) return { provider: 'recaptcha', sitekey: g[0] };
            return null;
          })
          .then(function (f) {
            CAP = f;
            report('cap:' + (f ? f.provider + ':' + f.sitekey : 'none'));
            return f;
          });
      }
      function getToken(cap) {
        if (!cap) return Promise.resolve(null);
        if (cap.provider === 'turnstile') {
          return loadScript('https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit').then(function () {
            return new Promise(function (res, rej) {
              if (widgetId !== null) { try { window.turnstile.remove(widgetId); } catch (e) {} }
              widgetId = window.turnstile.render('#cap', {
                sitekey: cap.sitekey, appearance: 'interaction-only', callback: res,
                'error-callback': function (c) { rej(new Error('Turnstile 失败：' + c)); }
              });
            });
          });
        }
        if (cap.provider === 'hcaptcha') {
          return loadScript('https://js.hcaptcha.com/1/api.js?render=explicit').then(function () {
            return new Promise(function (res, rej) {
              pending = { res: res, rej: rej };
              if (widgetId === null) {
                widgetId = window.hcaptcha.render('cap', { sitekey: cap.sitekey, size: 'invisible',
                  callback: function (t) { if (pending) pending.res(t); },
                  'error-callback': function (e) { if (pending) pending.rej(new Error('hCaptcha 失败：' + e)); } });
              } else { window.hcaptcha.reset(widgetId); }
              window.hcaptcha.execute(widgetId);
            });
          });
        }
        return loadScript('https://www.google.com/recaptcha/api.js?render=' + encodeURIComponent(cap.sitekey))
          .then(function () {
            return new Promise(function (res, rej) {
              window.grecaptcha.ready(function () {
                window.grecaptcha.execute(cap.sitekey, { action: 'login' }).then(res, rej);
              });
            });
          });
      }
      function submit() {
        // Disabling the button does not disable Enter in the password field.
        // Acquire before CAPTCHA/network work; success stays locked until the
        // native session check takes over, while fail() permits explicit retry.
        if (submitting) return;
        var e = email.value.trim(), p = password.value;
        if (!e || !p) { fail('请输入邮箱和密码'); return; }
        submitting = true;
        go.disabled = true; go.textContent = '验证中…'; msg.textContent = '';
        discover().catch(function () { return null; })
          .then(getToken)
          .then(function (token) {
            go.textContent = '登录中…';
            var headers = { 'Content-Type': 'application/json' };
            if (token) headers[CAP_HEADER] = token;
            return fetch('/api/auth/sign-in/email', { method: 'POST', credentials: 'include',
              headers: headers, body: JSON.stringify({ email: e, password: p }) });
          })
          .then(function (r) { return r.text().then(function (t) { return { status: r.status, text: t }; }); })
          .then(function (res) {
            var data = null; try { data = JSON.parse(res.text); } catch (x) {}
            if (res.status >= 200 && res.status < 300) {
              msg.style.color = '#34c759'; msg.textContent = '登录成功，正在进入…';
              report('ok'); return;
            }
            var code = data && data.code ? String(data.code) : '';
            if (/captcha/i.test(code) || /captcha/i.test(res.text)) {
              fail('验证码未通过（' + (CAP ? CAP.provider : '未找到验证码配置') + '）');
              report('captcha:' + res.status + ':' + res.text.slice(0, 160)); return;
            }
            fail(data && data.message ? String(data.message) : ('登录失败（HTTP ' + res.status + '）'));
          })
          .catch(function (err) {
            var t = err && err.message ? err.message : String(err);
            fail('出错：' + t); report('error:' + t);
          });
      }
      go.addEventListener('click', submit);
      password.addEventListener('keydown', function (ev) {
        if (ev.key === 'Enter') { ev.preventDefault(); submit(); }
      });
      discover().catch(function () {}); // warm-up probe; result lands in NSLog
    })();
    </script></body></html>
    """
}
