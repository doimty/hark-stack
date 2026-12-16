import AuthenticationServices
import Foundation
import Security
import Tauri
import UIKit
import WebKit

enum AccountSessionLanguage {
  private static let prefKey = "maam_ui_english"
  static var english: Bool = {
    if UserDefaults.standard.object(forKey: prefKey) != nil {
      return UserDefaults.standard.bool(forKey: prefKey)
    }
    return Locale.preferredLanguages.first?.hasPrefix("zh") != true
  }()

  static func text(_ chinese: String, _ english: String) -> String {
    return self.english ? english : chinese
  }

}

private struct OpenExternalUrlArgs: Decodable {
  let url: String
}

private struct AuthenticateWebSessionArgs: Decodable {
  let url: String
  let callbackScheme: String
  let ephemeral: Bool?
}

private struct AuthenticateWebSessionResult: Encodable {
  let callbackUrl: String
}

private struct HarkWebLoginResult: Encodable {
  let cookies: String
}

@_cdecl("init_plugin_account_session")
func initPlugin() -> Plugin {
  return AccountSessionPlugin()
}

public class AccountSessionPlugin: Plugin {
  private weak var hostWebView: WKWebView?
  private weak var hostWebViewSuperview: UIView?
  private var hostWebViewConstraints: [NSLayoutConstraint] = []
  private var orientationObserver: NSObjectProtocol?
  private var activeObserver: NSObjectProtocol?

  deinit {
    if let observer = orientationObserver {
      NotificationCenter.default.removeObserver(observer)
    }
    if let observer = activeObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  private static func shellBackgroundColor(themeOverride: String? = nil) -> UIColor {
    if themeOverride == "dark" {
      return UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0)
    }
    if themeOverride == "light" {
      return UIColor(red: 237.0 / 255.0, green: 237.0 / 255.0, blue: 237.0 / 255.0, alpha: 1.0)
    }
    return UIColor { traitCollection in
      if traitCollection.userInterfaceStyle == .dark {
        return UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 17.0 / 255.0, alpha: 1.0)
      }
      return UIColor(red: 237.0 / 255.0, green: 237.0 / 255.0, blue: 237.0 / 255.0, alpha: 1.0)
    }
  }

  private static func applyShellBackgroundColor(_ bgColor: UIColor, to wv: WKWebView) {
    wv.backgroundColor = bgColor
    wv.scrollView.backgroundColor = bgColor
    if #available(iOS 15.0, *) {
      wv.underPageBackgroundColor = bgColor
    }
    wv.superview?.backgroundColor = bgColor
  }

  private func applyHostWebViewLayout(_ webview: WKWebView, notifyResize: Bool = false) {
    let apply = { [weak self, weak webview] in
      guard let self = self, let wv = webview else { return }
      let bgColor = Self.shellBackgroundColor()
      wv.scrollView.contentInsetAdjustmentBehavior = .never
      if wv.scrollView.contentInset != .zero {
        wv.scrollView.contentInset = .zero
      }
      if wv.scrollView.scrollIndicatorInsets != .zero {
        wv.scrollView.scrollIndicatorInsets = .zero
      }
      wv.scrollView.bounces = false
      Self.applyShellBackgroundColor(bgColor, to: wv)

      if let superview = wv.superview {
        if let window = wv.window, superview.frame != window.bounds {
          superview.frame = window.bounds
        }
        if self.hostWebViewSuperview !== superview || self.hostWebViewConstraints.isEmpty {
          NSLayoutConstraint.deactivate(self.hostWebViewConstraints)
          wv.translatesAutoresizingMaskIntoConstraints = false
          let constraints = [
            wv.topAnchor.constraint(equalTo: superview.topAnchor),
            wv.bottomAnchor.constraint(equalTo: superview.bottomAnchor),
            wv.leadingAnchor.constraint(equalTo: superview.leadingAnchor),
            wv.trailingAnchor.constraint(equalTo: superview.trailingAnchor)
          ]
          NSLayoutConstraint.activate(constraints)
          self.hostWebViewConstraints = constraints
          self.hostWebViewSuperview = superview
        }
        superview.setNeedsLayout()
        superview.layoutIfNeeded()
        wv.setNeedsLayout()
        wv.layoutIfNeeded()
      }

      if wv.scrollView.contentOffset != .zero {
        wv.scrollView.setContentOffset(.zero, animated: false)
      }
      if notifyResize {
        wv.evaluateJavaScript("window.dispatchEvent(new Event('resize')); (document.documentElement.dataset.theme || '')") { [weak wv] result, _ in
          guard let wv = wv, let theme = result as? String, !theme.isEmpty else { return }
          let themedBg = Self.shellBackgroundColor(themeOverride: theme)
          Self.applyShellBackgroundColor(themedBg, to: wv)
        }
      }
    }

    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }

  private func relayoutHostWebView(notifyResize: Bool = false) {
    let run = { [weak self] in
      guard let self = self, let wv = self.hostWebView else { return }
      self.applyHostWebViewLayout(wv, notifyResize: notifyResize)
    }
    if Thread.isMainThread {
      run()
    } else {
      DispatchQueue.main.async(execute: run)
    }
  }

  @objc public override func load(webview: WKWebView) {
    let setup = { [weak self, weak webview] in
      guard let self = self, let webview = webview else { return }
      self.hostWebView = webview
      self.applyHostWebViewLayout(webview, notifyResize: false)

      if self.orientationObserver == nil {
        self.orientationObserver = NotificationCenter.default.addObserver(
          forName: UIDevice.orientationDidChangeNotification,
          object: nil,
          queue: .main
        ) { [weak self] _ in
          self?.relayoutHostWebView(notifyResize: true)
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            self?.relayoutHostWebView(notifyResize: true)
          }
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self?.relayoutHostWebView(notifyResize: true)
          }
        }
      }

      if self.activeObserver == nil {
        self.activeObserver = NotificationCenter.default.addObserver(
          forName: UIApplication.didBecomeActiveNotification,
          object: nil,
          queue: .main
        ) { [weak self] _ in
          self?.relayoutHostWebView(notifyResize: true)
        }
      }

      DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
        self?.relayoutHostWebView(notifyResize: true)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
        self?.relayoutHostWebView(notifyResize: true)
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
        self?.relayoutHostWebView(notifyResize: true)
      }
    }

    if Thread.isMainThread {
      setup()
    } else {
      DispatchQueue.main.async(execute: setup)
    }
  }

  @objc public func openExternalUrl(_ invoke: Invoke) {
    do {
      let args = try invoke.parseArgs(OpenExternalUrlArgs.self)
      guard let url = URL(string: args.url),
            let scheme = url.scheme?.lowercased(),
            scheme == "https", url.host != nil else {
        invoke.reject(AccountSessionLanguage.text("仅允许打开 HTTPS 外部链接", "Only HTTPS external URLs are allowed"))
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(url, options: [:]) { ok in
          if ok {
            invoke.resolve()
          } else {
            invoke.reject(AccountSessionLanguage.text("无法调用 Safari 打开链接", "Failed to open URL in Safari"))
          }
        }
      }
    } catch {
      invoke.reject(AccountSessionLanguage.text("无效的外部链接参数", "Invalid external URL arguments"))
    }
  }

  private var activeAuthSession: ASWebAuthenticationSession?
  private var activeAuthAnchor: IosWebAuthPresentationAnchor?
  private var activeWebLogin: HarkWebLoginController?

  @objc public func authenticateWebSession(_ invoke: Invoke) {
    do {
      let args = try invoke.parseArgs(AuthenticateWebSessionArgs.self)
      guard let url = URL(string: args.url), url.scheme?.lowercased() == "https" else {
        invoke.reject(AccountSessionLanguage.text("无效的认证地址", "Invalid authorization URL"))
        return
      }
      let scheme = args.callbackScheme.trimmingCharacters(in: .whitespacesAndNewlines)
      guard scheme == "hark-desktop", url.host?.lowercased() == "app.hark.com",
            url.port == nil, url.user == nil, url.password == nil else {
        invoke.reject(AccountSessionLanguage.text("无效的回调 Scheme", "Invalid callback scheme"))
        return
      }
      DispatchQueue.main.async { [weak self] in
        guard let self = self else {
          invoke.reject(AccountSessionLanguage.text("插件已释放", "Plugin deallocated"))
          return
        }
        guard self.activeAuthSession == nil else { invoke.reject("登录窗口已打开"); return }
        let anchorWindow = UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }
          .flatMap { $0.windows }
          .first { $0.isKeyWindow }
          ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first
        let anchor = IosWebAuthPresentationAnchor(window: anchorWindow)
        let session = ASWebAuthenticationSession(
          url: url,
          callbackURLScheme: scheme
        ) { [weak self] callbackURL, error in
          DispatchQueue.main.async {
            self?.activeAuthSession = nil
            self?.activeAuthAnchor = nil
          }
          if let callbackURL = callbackURL {
            invoke.resolve(AuthenticateWebSessionResult(callbackUrl: callbackURL.absoluteString))
            return
          }
          if let nsErr = error as NSError?,
             nsErr.domain == ASWebAuthenticationSessionErrorDomain,
             nsErr.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
            invoke.reject(AccountSessionLanguage.text("已取消系统浏览器登录", "System browser sign-in cancelled"))
            return
          }
          invoke.reject(AccountSessionLanguage.text(
            "系统浏览器登录失败: \(error?.localizedDescription ?? "未知错误")",
            "System browser sign-in failed: \(error?.localizedDescription ?? "Unknown error")"
          ))
        }
        session.presentationContextProvider = anchor
        session.prefersEphemeralWebBrowserSession = true
        self.activeAuthAnchor = anchor
        self.activeAuthSession = session
        if !session.start() {
          self.activeAuthSession = nil
          self.activeAuthAnchor = nil
          invoke.reject(AccountSessionLanguage.text("无法拉起 iOS 系统登录窗", "Unable to start iOS sign-in session"))
        }
      }
    } catch {
      invoke.reject(AccountSessionLanguage.text("解析系统认证参数失败", "Invalid auth session arguments"))
    }
  }

  /// Email login: Hark's email endpoints require a CAPTCHA token when hit
  /// from non-browser clients, but the web login page passes invisibly.
  /// Present hark.com/login in an isolated (non-persistent) WKWebView,
  /// poll its cookie store for a session cookie, verify via get-session,
  /// and hand the cookies to Rust for the same Keychain storage path as
  /// Google/Apple login. Note: WKWebView follows the system network
  /// configuration, not the in-app proxy setting.
  @objc public func harkWebLogin(_ invoke: Invoke) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else {
        invoke.reject("插件已释放")
        return
      }
      guard self.activeWebLogin == nil else {
        invoke.reject("登录窗口已打开")
        return
      }
      guard let presenter = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .flatMap({ $0.windows })
        .first(where: { $0.isKeyWindow })?.rootViewController else {
        invoke.reject("无法打开登录窗口：找不到当前界面")
        return
      }
      let controller = HarkWebLoginController { [weak self] result in
        self?.activeWebLogin = nil
        switch result {
        case .success(let cookies):
          invoke.resolve(HarkWebLoginResult(cookies: cookies))
        case .failure(let failure):
          invoke.reject(failure.message)
        }
      }
      self.activeWebLogin = controller
      let nav = UINavigationController(rootViewController: controller)
      nav.modalPresentationStyle = .fullScreen
      presenter.present(nav, animated: true)
    }
  }

}

private final class IosWebAuthPresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
  private weak var window: UIWindow?

  init(window: UIWindow?) {
    self.window = window
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    if let window = window {
      return window
    }
    return UIWindow()
  }
}



private struct HarkWebLoginFailure: Error {
  let message: String
}

/// Full-screen WKWebView login for hark.com. Polls the isolated cookie
/// store for a Hark session cookie and confirms it with get-session before
/// returning the serialized cookie packet (same JSON shape the Rust side
/// stores in the Keychain for OAuth logins).
private final class HarkWebLoginController: UIViewController, WKNavigationDelegate {
  private let completion: (Result<String, HarkWebLoginFailure>) -> Void
  private var webView: WKWebView!
  private var pollTimer: Timer?
  private var finished = false
  private var checking = false
  private let startedAt = Date()
  private let timeout: TimeInterval = 600

  init(completion: @escaping (Result<String, HarkWebLoginFailure>) -> Void) {
    self.completion = completion
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "登录 Hark"
    navigationItem.leftBarButtonItem = UIBarButtonItem(
      title: "取消", style: .plain, target: self, action: #selector(cancelTapped))
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    webView = WKWebView(frame: view.bounds, configuration: config)
    webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    webView.navigationDelegate = self
    webView.allowsBackForwardNavigationGestures = true
    view.addSubview(webView)
    if let url = URL(string: "https://hark.com/login") {
      webView.load(URLRequest(url: url))
    }
    pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
      self?.poll()
    }
  }

  @objc private func cancelTapped() {
    finish(.failure(HarkWebLoginFailure(message: "已取消邮箱登录")))
  }

  private func finish(_ result: Result<String, HarkWebLoginFailure>) {
    guard !finished else { return }
    finished = true
    pollTimer?.invalidate()
    pollTimer = nil
    dismiss(animated: true) { [completion] in
      completion(result)
    }
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    let nsError = error as NSError
    // Ignore cancellations caused by redirects / policy changes.
    if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return }
    if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 { return }
    finish(.failure(HarkWebLoginFailure(message: "无法打开 Hark 登录页：\(error.localizedDescription)。当前网络可能无法直连，请检查网络、系统代理或 VPN 后重试")))
  }

  private func poll() {
    guard !finished, !checking else { return }
    if Date().timeIntervalSince(startedAt) > timeout {
      finish(.failure(HarkWebLoginFailure(message: "邮箱登录超时，未检测到登录会话，请重试")))
      return
    }
    checking = true
    webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
      guard let self = self, !self.finished else { return }
      let harkCookies = cookies.filter { cookie in
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        return domain == "hark.com" || domain.hasSuffix(".hark.com")
      }
      let hasSession = harkCookies.contains {
        $0.name.contains("session_token") && !$0.value.isEmpty
      }
      guard hasSession else {
        self.checking = false
        return
      }
      self.verifySession(cookies: harkCookies)
    }
  }

  private func verifySession(cookies: [HTTPCookie]) {
    let script = """
      const r = await fetch('/api/auth/get-session', { credentials: 'include' });
      return await r.text();
      """
    webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { [weak self] result in
      guard let self = self, !self.finished else { return }
      self.checking = false
      switch result {
      case .success(let value):
        let text = (value as? String) ?? ""
        guard text.contains("\"user\"") && !text.contains("\"user\":null") else { return }
        if let packet = Self.serialize(cookies) {
          self.finish(.success(packet))
        } else {
          self.finish(.failure(HarkWebLoginFailure(message: "已登录，但读取登录会话失败，请重试")))
        }
      case .failure:
        // Session cookie exists but verification could not run yet
        // (page still navigating); keep polling until timeout.
        return
      }
    }
  }

  private static func serialize(_ cookies: [HTTPCookie]) -> String? {
    let items: [[String: Any]] = cookies.compactMap { cookie in
      guard ["/", "/api", "/api/"].contains(cookie.path) else { return nil }
      var item: [String: Any] = [
        "name": cookie.name,
        "value": cookie.value,
        "domain": cookie.domain,
        "path": cookie.path,
        "secure": cookie.isSecure,
        "httpOnly": cookie.isHTTPOnly,
      ]
      if let expires = cookie.expiresDate {
        item["expirationDate"] = expires.timeIntervalSince1970
      }
      return item
    }
    guard items.contains(where: { ($0["name"] as? String)?.contains("session_token") == true }),
          let data = try? JSONSerialization.data(withJSONObject: items),
          let text = String(data: data, encoding: .utf8) else {
      return nil
    }
    return text
  }
}

// Internal plugin methods only. The app's local IPC capability does not expose
// the Keychain or a general HTTP / credential import/export operation.
private struct VaultRequest: Decodable {
  let id: String
  let operation: String
  let data: String?
}
private struct VaultResult: Encodable { let data: String? }

extension AccountSessionPlugin {
  @objc public func harkVault(_ invoke: Invoke) {
    guard let args = try? invoke.parseArgs(VaultRequest.self),
          let id = UUID(uuidString: args.id), id.uuidString.lowercased() == args.id else {
      invoke.reject("无效账号标识")
      return
    }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Hark") + ".hark.v1",
      kSecAttrAccount as String: args.id,
      kSecAttrSynchronizable as String: false
    ]
    var status: OSStatus
    var value: String?
    switch args.operation {
    case "store":
      guard let raw = args.data, !raw.isEmpty, let bytes = raw.data(using: .utf8) else {
        invoke.reject("授权信息无效")
        return
      }
      let fields: [String: Any] = [
        kSecValueData as String: bytes,
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      ]
      status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
      if status == errSecItemNotFound {
        status = SecItemAdd(query.merging(fields) { _, new in new } as CFDictionary, nil)
      }
    case "load":
      var request = query
      request[kSecReturnData as String] = true
      request[kSecMatchLimit as String] = kSecMatchLimitOne
      var item: CFTypeRef?
      status = SecItemCopyMatching(request as CFDictionary, &item)
      if let bytes = item as? Data { value = String(data: bytes, encoding: .utf8) }
      if status == errSecItemNotFound { status = errSecSuccess }
    case "remove":
      status = SecItemDelete(query as CFDictionary)
      if status == errSecItemNotFound { status = errSecSuccess }
    default:
      invoke.reject("不支持的操作")
      return
    }
    guard status == errSecSuccess else { invoke.reject("钥匙串暂不可用"); return }
    invoke.resolve(VaultResult(data: value))
  }
}
