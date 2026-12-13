import UIKit
@_weakLinked import AuthenticationServices

/// Login presentation: unified WKWebView channel primary (email/Google/Apple
/// all inside hark.com/login), native social-start + ASWebAuthenticationSession
/// as fallback with clear error.
enum LoginFlow {
    private static var authSession: ASWebAuthenticationSession?
    private static var anchor: AuthAnchor?

    private final class AuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        weak var window: UIWindow?
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            window ?? UIWindow()
        }
    }

    /// Google/Apple: ASWebAuthenticationSession + Hark desktop PKCE flow
    /// (upstream explicitly blocks Google OAuth in embedded webview).
    /// Email: WKWebView on hark.com/login + cookie capture.
    static func login(from presenter: UIViewController, provider: String = "email",
                      existingId: String?,
                      completion: @escaping (Result<Account, HarkError>) -> Void) {
        if provider == "google" || provider == "apple" {
            loginViaNativeOAuth(from: presenter, provider: provider,
                                existingId: existingId, completion: completion)
            return
        }
        let controller = WebLoginViewController { result in
            switch result {
            case .success(let raw):
                Task {
                    do {
                        let account = try await AuthService.finishLogin(
                            store: .shared, raw: raw, existingId: existingId)
                        DispatchQueue.main.async { completion(.success(account)) }
                    } catch let e as HarkError {
                        DispatchQueue.main.async { completion(.failure(e)) }
                    } catch {
                        DispatchQueue.main.async {
                            completion(.failure(HarkError(String(describing: error))))
                        }
                    }
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
        let nav = UINavigationController(rootViewController: controller)
        nav.modalPresentationStyle = .fullScreen
        presenter.present(nav, animated: true)
    }

    /// Fallback: native social-start + system auth session + redeem.
    static func loginViaNativeOAuth(from presenter: UIViewController, provider: String,
                                    existingId: String?,
                                    completion: @escaping (Result<Account, HarkError>) -> Void) {
        Task {
            do {
                let start = try await AuthService.startDesktopOAuth(provider: provider)
                let startedAt = Date()
                let callbackUrl: URL = try await withCheckedThrowingContinuation { cont in
                    DispatchQueue.main.async {
                        let session = ASWebAuthenticationSession(
                            url: start.browserUrl, callbackURLScheme: "hark-desktop"
                        ) { url, error in
                            authSession = nil
                            anchor = nil
                            if let url {
                                cont.resume(returning: url)
                            } else if let nsErr = error as NSError?,
                                      nsErr.domain == ASWebAuthenticationSessionErrorDomain,
                                      nsErr.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                                cont.resume(throwing: HarkError("已取消系统浏览器登录"))
                            } else {
                                cont.resume(throwing: HarkError(
                                    "系统浏览器登录失败: \(error?.localizedDescription ?? "未知错误")"))
                            }
                        }
                        let a = AuthAnchor()
                        a.window = presenter.view.window
                        anchor = a
                        session.presentationContextProvider = a
                        session.prefersEphemeralWebBrowserSession = true
                        authSession = session
                        if !session.start() {
                            authSession = nil
                            anchor = nil
                            cont.resume(throwing: HarkError("无法拉起 iOS 系统登录窗"))
                        }
                    }
                }
                if Date().timeIntervalSince(startedAt) > 600 {
                    throw HarkError("授权已超时，请重试")
                }
                guard let parsed = CookieJar.parseCallback(callbackUrl.absoluteString,
                                                           expectedNonce: start.pkce.nonce) else {
                    throw HarkError("授权回调不匹配，请重新登录")
                }
                let raw = try await AuthService.redeemDesktopCode(
                    code: parsed.code, verifier: start.pkce.verifier,
                    region: parsed.region ?? start.region)
                let account = try await AuthService.finishLogin(
                    store: .shared, raw: raw, existingId: existingId)
                DispatchQueue.main.async { completion(.success(account)) }
            } catch let e as HarkError {
                DispatchQueue.main.async { completion(.failure(e)) }
            } catch {
                DispatchQueue.main.async {
                    completion(.failure(HarkError("无法发起 Hark 登录：\(HarkAPI.describe(error))")))
                }
            }
        }
    }
}

/// Shared login choices block (welcome / add / reauth).
final class LoginChoicesView: UIView {
    var onLogin: ((String) -> Void)?
    var onProxy: (() -> Void)?
    private let googleButton = UIButton(type: .system)
    private let appleButton = UIButton(type: .system)
    private let emailButton = UIButton(type: .system)
    private let proxyRow = UIButton(type: .system)
    private let noteLabel = UILabel()
    private let proxyValueLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        stylePrimary(googleButton, title: "使用 Google 登录")
        styleAlt(appleButton, title: "使用 Apple 登录")
        styleAlt(emailButton, title: "使用邮箱登录")
        googleButton.addAction(UIAction { [weak self] _ in self?.onLogin?("google") }, for: .touchUpInside)
        appleButton.addAction(UIAction { [weak self] _ in self?.onLogin?("apple") }, for: .touchUpInside)
        emailButton.addAction(UIAction { [weak self] _ in self?.onLogin?("email") }, for: .touchUpInside)
        stack.addArrangedSubview(googleButton)
        stack.addArrangedSubview(appleButton)
        stack.addArrangedSubview(emailButton)

        proxyRow.backgroundColor = Theme.field
        proxyRow.layer.cornerRadius = 14
        proxyRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
        let proxyTitle = UILabel()
        proxyTitle.text = "网络代理"
        proxyTitle.font = .systemFont(ofSize: 17)
        proxyTitle.textColor = Theme.text
        proxyValueLabel.font = .systemFont(ofSize: 15)
        proxyValueLabel.textColor = Theme.text2
        proxyValueLabel.textAlignment = .right
        proxyValueLabel.lineBreakMode = .byTruncatingTail
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.tintColor = Theme.text3
        chevron.contentMode = .scaleAspectFit
        for sub in [proxyTitle, proxyValueLabel, chevron] {
            proxyRow.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
            sub.isUserInteractionEnabled = false
        }
        NSLayoutConstraint.activate([
            proxyTitle.leadingAnchor.constraint(equalTo: proxyRow.leadingAnchor, constant: 14),
            proxyTitle.centerYAnchor.constraint(equalTo: proxyRow.centerYAnchor),
            proxyValueLabel.leadingAnchor.constraint(greaterThanOrEqualTo: proxyTitle.trailingAnchor, constant: 8),
            proxyValueLabel.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -6),
            proxyValueLabel.centerYAnchor.constraint(equalTo: proxyRow.centerYAnchor),
            chevron.trailingAnchor.constraint(equalTo: proxyRow.trailingAnchor, constant: -12),
            chevron.centerYAnchor.constraint(equalTo: proxyRow.centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 12),
        ])
        proxyRow.addAction(UIAction { [weak self] _ in self?.onProxy?() }, for: .touchUpInside)
        stack.addArrangedSubview(proxyRow)

        noteLabel.text = "通过网页登录，登录信息保存在本机钥匙串。连不上 Hark 时先检查系统代理或 VPN。"
        noteLabel.font = .systemFont(ofSize: 13)
        noteLabel.textColor = Theme.text2
        noteLabel.textAlignment = .center
        noteLabel.numberOfLines = 0
        stack.addArrangedSubview(noteLabel)
        stack.setCustomSpacing(16, after: proxyRow)
        refreshProxyValue()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func stylePrimary(_ button: UIButton, title: String) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        button.backgroundColor = Theme.accent
        button.layer.cornerRadius = 14
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
    }
    private func styleAlt(_ button: UIButton, title: String) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(Theme.accent, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        button.backgroundColor = Theme.field
        button.layer.cornerRadius = 14
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
    }

    func refreshProxyValue() {
        let proxy = AccountStore.shared.proxyUrl
        if let proxy, !proxy.isEmpty {
            proxyValueLabel.text = proxy.hasSuffix("/") ? String(proxy.dropLast()) : proxy
        } else {
            proxyValueLabel.text = "未设置（系统代理）"
        }
    }

    func setBusy(_ busy: Bool) {
        for button in [googleButton, appleButton, emailButton] {
            button.isEnabled = !busy
            button.alpha = busy ? 0.4 : 1
        }
        noteLabel.text = busy
            ? "请在登录窗口完成登录…"
            : "通过网页登录，登录信息保存在本机钥匙串。连不上 Hark 时先检查系统代理或 VPN。"
    }
}
