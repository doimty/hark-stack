import UIKit
@_weakLinked import AuthenticationServices

/// Email uses an isolated WKWebView; Google/Apple use the system browser.
/// Every entry holds the global login lease and the reauthenticated account's
/// task slot through browser completion, identity checks and vault persistence.
enum LoginFlow {
    private static var browserAttempt: OAuthBrowserAttempt?

    private final class AuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        weak var window: UIWindow?
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            window ?? UIWindow()
        }
    }

    /// Retain the presentation anchor for exactly this browser's lifetime.
    /// A late callback from it cannot clear a newer browser or its anchor.
    private final class SystemOAuthBrowser: OAuthBrowser {
        private let session: ASWebAuthenticationSession
        private let anchor: AuthAnchor
        private let observe: (String) -> Void

        init(url: URL, window: UIWindow?, observe: @escaping (String) -> Void,
             completion: @escaping (URL?, Error?) -> Void) {
            let anchor = AuthAnchor()
            anchor.window = window
            self.anchor = anchor
            self.observe = observe
            session = ASWebAuthenticationSession(url: url, callbackURLScheme: "hark-desktop") { url, error in
                if let nsError = error as NSError?,
                   nsError.domain == ASWebAuthenticationSessionErrorDomain,
                   nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    completion(nil, HarkError("已取消系统浏览器登录"))
                } else if let error {
                    completion(nil, HarkError("系统浏览器登录失败：\(error.localizedDescription)"))
                } else { completion(url, nil) }
            }
            observe(window == nil ? "browser-window-missing" : "browser-window-ready")
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = true
        }

        func start() -> Bool {
            let accepted = session.start()
            observe(accepted ? "browser-start-accepted" : "browser-start-rejected")
            return accepted
        }
        func cancel() { session.cancel() }
    }

    /// Google/Apple: ASWebAuthenticationSession + Hark desktop PKCE flow
    /// (upstream explicitly blocks Google OAuth in embedded webview).
    /// Email: WKWebView on hark.com/login + cookie capture.
    static func login(from presenter: UIViewController, provider: String = "email",
                      existingId: String?,
                      completion: @escaping (Result<Account, HarkError>) -> Void) {
        let lease: ChatService.LoginLease
        do {
            lease = try ChatService.shared.beginLogin(existingId: existingId)
        } catch {
            completion(.failure(HarkError(HarkAPI.describe(error))))
            return
        }
        let complete: (Result<Account, HarkError>) -> Void = { result in
            guard lease.finish() else { return }
            completion(result)
        }
        if provider == "google" || provider == "apple" {
            performNativeOAuth(from: presenter, provider: provider,
                               existingId: existingId, completion: complete)
            return
        }
        let controller = WebLoginViewController { result in
            switch result {
            case .success(let raw):
                Task {
                    do {
                        let account = try await AuthService.finishLogin(
                            store: .shared, raw: raw, existingId: existingId)
                        DispatchQueue.main.async { complete(.success(account)) }
                    } catch let e as HarkError {
                        DispatchQueue.main.async { complete(.failure(e)) }
                    } catch {
                        DispatchQueue.main.async {
                            complete(.failure(HarkError(HarkAPI.describe(error))))
                        }
                    }
                }
            case .failure(let error):
                complete(.failure(error))
            }
        }
        let nav = UINavigationController(rootViewController: controller)
        nav.modalPresentationStyle = .fullScreen
        presenter.present(nav, animated: true)
    }

    /// Preserve the native entry point while sharing the same login lease.
    static func loginViaNativeOAuth(from presenter: UIViewController, provider: String,
                                    existingId: String?,
                                    completion: @escaping (Result<Account, HarkError>) -> Void) {
        login(from: presenter, provider: provider == "apple" ? "apple" : "google",
              existingId: existingId, completion: completion)
    }

    private static func performNativeOAuth(from presenter: UIViewController, provider: String,
                                          existingId: String?,
                                          completion: @escaping (Result<Account, HarkError>) -> Void) {
        // Expose stage names only to the Simulator harness. A browser that
        // never appears must be distinguishable from an intercepted API call
        // that has not completed; no URL, nonce or credential is recorded.
        func observe(_ stage: String) {
            #if DEBUG && targetEnvironment(simulator)
            if UIAutomation.enabled {
                DispatchQueue.main.async {
                    presenter.view.accessibilityIdentifier = "login.oauth.diagnostics"
                    presenter.view.accessibilityValue = "OAuth stage: \(stage)"
                    NSLog("UI OAuth stage: %@", stage)
                }
            }
            #endif
        }
        observe("start-request")
        Task {
            do {
                let start = try await AuthService.startDesktopOAuth(provider: provider)
                observe("start-ready")
                let callbackUrl: URL = try await withCheckedThrowingContinuation { cont in
                    DispatchQueue.main.async {
                        var timeout: TimeInterval = 600
                        #if DEBUG && targetEnvironment(simulator)
                        if UIAutomation.enabled && UIAutomation.timesOutOAuthBrowser {
                            timeout = 45
                        }
                        #endif
                        let attempt = OAuthBrowserAttempt(timeout: timeout) { callback in
                            SystemOAuthBrowser(url: start.browserUrl, window: presenter.view.window,
                                               observe: observe, completion: callback)
                        }
                        browserAttempt = attempt
                        attempt.start { [weak attempt] result in
                            // The attempt completes once and owns its timer.
                            // Keep the global login lease until redemption and
                            // persistence also finish, as on the email path.
                            if let attempt, browserAttempt === attempt { browserAttempt = nil }
                            observe("browser-completed")
                            cont.resume(with: result)
                        }
                    }
                }
                guard let parsed = CookieJar.parseCallback(callbackUrl.absoluteString,
                                                           expectedNonce: start.pkce.nonce) else {
                    throw HarkError("授权回调不匹配，请重新登录")
                }
                let raw = try await AuthService.redeemDesktopCode(
                    code: parsed.code, verifier: start.pkce.verifier,
                    region: parsed.region ?? start.region)
                observe("identity-verification")
                let account = try await AuthService.finishLogin(
                    store: .shared, raw: raw, existingId: existingId)
                DispatchQueue.main.async { completion(.success(account)) }
            } catch let e as HarkError {
                observe("failed")
                DispatchQueue.main.async { completion(.failure(e)) }
            } catch {
                observe("failed")
                DispatchQueue.main.async {
                    completion(.failure(HarkError("Hark 登录未完成：\(HarkAPI.describe(error))")))
                }
            }
        }
    }
}

/// Shared login choices block (welcome / add / reauth).
final class LoginChoicesView: UIView {
    var onLogin: ((String) -> Void)?
    var onProxy: (() -> Void)?
    private let googleButton = PressButton(frame: .zero)
    private let appleButton = PressButton(frame: .zero)
    private let emailButton = PressButton(frame: .zero)
    private let proxyRow = PressButton(frame: .zero)
    private let noteLabel = UILabel()
    private let proxyValueLabel = UILabel()
    private let rowColor: UIColor
    private let note = "登录信息保存在本机钥匙串。若无法连接 Hark，请检查代理或 VPN。"

    init(onWelcomePage: Bool) {
        rowColor = onWelcomePage ? Theme.field : Theme.sheetCell
        super.init(frame: .zero)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = Theme.Space.regular
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // TG ItemListActionItem reference: matched icon boxes, inset rules, full-width tap targets.
        styleRow(googleButton, title: "使用 Google 登录", symbol: "g.circle.fill", tint: .systemBlue)
        styleRow(appleButton, title: "使用 Apple 登录", symbol: "apple.logo", tint: Theme.text)
        styleRow(emailButton, title: "使用邮箱登录", symbol: "envelope.fill", tint: .systemTeal)
        googleButton.accessibilityIdentifier = "login.google"
        appleButton.accessibilityIdentifier = "login.apple"
        emailButton.accessibilityIdentifier = "login.email"
        googleButton.addAction(UIAction { [weak self] _ in self?.onLogin?("google") }, for: .touchUpInside)
        appleButton.addAction(UIAction { [weak self] _ in self?.onLogin?("apple") }, for: .touchUpInside)
        emailButton.addAction(UIAction { [weak self] _ in self?.onLogin?("email") }, for: .touchUpInside)
        let providers = UIStackView(arrangedSubviews: [googleButton, appleButton, emailButton])
        providers.axis = .vertical
        Theme.round(providers)
        stack.addArrangedSubview(providers)

        proxyValueLabel.font = Theme.Font.detail
        proxyValueLabel.textColor = Theme.text2
        proxyValueLabel.textAlignment = .right
        proxyValueLabel.lineBreakMode = .byTruncatingMiddle
        proxyValueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        styleRow(proxyRow, title: "网络代理", symbol: "globe", tint: .systemIndigo, detail: proxyValueLabel)
        Theme.round(proxyRow)
        proxyRow.addAction(UIAction { [weak self] _ in self?.onProxy?() }, for: .touchUpInside)
        stack.addArrangedSubview(proxyRow)

        noteLabel.text = note
        noteLabel.font = Theme.Font.caption
        noteLabel.textColor = Theme.text2
        noteLabel.textAlignment = .center
        noteLabel.numberOfLines = 0
        stack.addArrangedSubview(noteLabel)
        stack.setCustomSpacing(Theme.Space.medium, after: proxyRow)
        refreshProxyValue()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func styleRow(_ button: PressButton, title: String, symbol: String, tint: UIColor,
                          detail: UILabel? = nil) {
        button.accessibilityLabel = title
        button.backgroundColor = rowColor
        button.pressedFill = Theme.cellPress
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration:
            UIImage.SymbolConfiguration(pointSize: Theme.Icon.row, weight: .medium)))
        icon.contentMode = .center
        icon.tintColor = symbol == "apple.logo" ? Theme.bg : .white
        icon.backgroundColor = tint
        Theme.round(icon, radius: Theme.Radius.small)
        let label = UILabel()
        label.text = title
        label.font = Theme.Font.body
        label.textColor = Theme.text
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: Theme.Icon.small, weight: .semibold)))
        chevron.contentMode = .scaleAspectFit
        chevron.tintColor = Theme.text3
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let contents = UIStackView(arrangedSubviews: [icon, label])
        contents.alignment = .center
        contents.spacing = Theme.Space.medium
        contents.setCustomSpacing(Theme.Space.regular, after: icon)
        if let detail { contents.addArrangedSubview(detail) }
        contents.addArrangedSubview(chevron)
        contents.isUserInteractionEnabled = false
        button.addSubview(contents)
        contents.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: Theme.Layout.actionHeight),
            icon.widthAnchor.constraint(equalToConstant: Theme.Layout.providerIconBox),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            chevron.widthAnchor.constraint(equalToConstant: Theme.Icon.chevron.width),
            chevron.heightAnchor.constraint(equalToConstant: Theme.Icon.chevron.height),
            contents.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: Theme.Space.regular),
            contents.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -Theme.Space.regular),
            contents.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
        if button === googleButton || button === appleButton {
            let rule = UIView()
            rule.backgroundColor = Theme.sep
            rule.isUserInteractionEnabled = false
            button.addSubview(rule)
            rule.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                rule.leadingAnchor.constraint(equalTo: label.leadingAnchor),
                rule.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                rule.heightAnchor.constraint(equalToConstant: Theme.Layout.pixel),
                rule.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            ])
        }
    }

    func refreshProxyValue() {
        let proxy = AccountStore.shared.proxyUrl
        if let proxy, !proxy.isEmpty {
            proxyValueLabel.text = proxy.hasSuffix("/") ? String(proxy.dropLast()) : proxy
        } else {
            proxyValueLabel.text = "未设置（系统代理）"
        }
        proxyRow.accessibilityValue = proxyValueLabel.text
    }

    func setBusy(_ busy: Bool) {
        for button in [googleButton, appleButton, emailButton] {
            button.isEnabled = !busy
            button.alpha = busy ? 0.4 : 1
        }
        noteLabel.text = busy ? "请在登录窗口完成登录…" : note
    }
}
