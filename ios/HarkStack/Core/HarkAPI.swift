import Foundation
import CryptoKit
#if canImport(UIKit)
import UIKit
#endif

/// Port of protocol_client.rs outcome taxonomy + protocol_hark.rs transport.
/// URLSession default configuration: system proxy/VPN applies automatically
/// (the Tauri build failed login because reqwest .no_proxy() bypassed it).
/// Redirects are NOT followed, matching reqwest Policy::none().
enum ProtocolOutcome<T> {
    case ok(T)
    case needsAuth(String)
    case needsApproval(partialText: String, threadUrl: String?, approval: ApprovalRequest,
                       serverId: String?, userServerId: String?, notice: String?)
    case failed(String)
    case staleApproval(String)
    case unavailable(String)
}

struct HarkError: Error, LocalizedError, CustomStringConvertible {
    let message: String
    var description: String { message }
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

final class HarkAPI {
    static let base = "https://app.hark.com/api"
    static let origin = "https://app.hark.com"
    /// Full Safari UA, identical for WKWebView login and native requests
    /// (fluxdo lesson: UA mismatch breaks cf_clearance / Google webview check).
    /// Version derived from the real OS version.
    static var safariUA: String {
        #if canImport(UIKit)
        let version = UIDevice.current.systemVersion
        #else
        let version = "15.1.1"
        #endif
        let underscored = version.replacingOccurrences(of: ".", with: "_")
        let majorMinor = version.split(separator: ".").prefix(2).joined(separator: ".")
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(underscored) like Mac OS X) "
            + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(majorMinor) "
            + "Mobile/15E148 Safari/604.1"
    }

    /// Captures raw Set-Cookie lines from authenticated responses for renewal merge.
    final class CookieSink {
        private let lock = NSLock()
        private var lines: [String] = []
        func capture(_ response: HTTPURLResponse) {
            // URLSession folds multiple Set-Cookie headers; allHeaderFields may
            // comma-join them. Prefer the raw field via value(forHTTPHeaderField:)
            // is also joined. Split conservatively: HTTPCookie parsing handles
            // the joined form poorly with Expires commas, so split on ", " only
            // when followed by a cookie-name= pattern.
            guard let raw = response.value(forHTTPHeaderField: "Set-Cookie") else { return }
            let split = Self.splitSetCookieHeader(raw)
            lock.lock(); lines.append(contentsOf: split); lock.unlock()
        }
        func drain() -> [String] {
            lock.lock(); defer { lock.unlock() }
            let out = lines; lines = []; return out
        }
        static func splitSetCookieHeader(_ raw: String) -> [String] {
            // Split on ", " where the next token looks like name= and the
            // preceding segment already contains '='. Expires dates contain
            // ", " followed by digits, which we must not split on.
            var result: [String] = []
            var current = ""
            let chars = Array(raw)
            var i = 0
            while i < chars.count {
                if chars[i] == ",", i + 1 < chars.count, chars[i + 1] == " " {
                    // Look ahead for name= pattern
                    var j = i + 2
                    var name = ""
                    while j < chars.count, chars[j].isLetter || chars[j].isNumber
                            || chars[j] == "-" || chars[j] == "_" || chars[j] == "." {
                        name.append(chars[j]); j += 1
                    }
                    if !name.isEmpty, j < chars.count, chars[j] == "=",
                       current.contains("=") {
                        result.append(current.trimmingCharacters(in: .whitespaces))
                        current = ""
                        i += 2
                        continue
                    }
                }
                current.append(chars[i])
                i += 1
            }
            let last = current.trimmingCharacters(in: .whitespaces)
            if !last.isEmpty { result.append(last) }
            return result
        }
    }

    private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session: URLSession
    private let delegate = NoRedirectDelegate()
    let timeout: TimeInterval

    convenience init(timeout: TimeInterval) {
        let config = URLSessionConfiguration.default
        // Default: system proxy/VPN applies automatically. Optional user
        // proxy (http/https/socks5) overrides when configured.
        if let proxy = AccountStore.shared.proxyUrl, !proxy.isEmpty,
           let dict = Self.proxyDictionary(proxy) {
            config.connectionProxyDictionary = dict
        }
        #if DEBUG && targetEnvironment(simulator)
        if UIAutomation.enabled {
            config.protocolClasses = [UIAutomationProtocol.self]
            config.connectionProxyDictionary = nil
        }
        #endif
        self.init(timeout: timeout, configuration: config)
    }

    init(timeout: TimeInterval, configuration: URLSessionConfiguration,
         makeSession: (URLSessionConfiguration, URLSessionTaskDelegate) -> URLSession = {
             URLSession(configuration: $0, delegate: $1, delegateQueue: nil)
         }) {
        self.timeout = timeout
        let config = configuration.copy() as! URLSessionConfiguration
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = makeSession(config, delegate)
    }

    deinit {
        // A session retains its delegate until invalidated. Keep it reusable
        // for the whole API operation, then let any started tasks finish.
        session.finishTasksAndInvalidate()
    }

    struct Response {
        var status: Int
        var headers: HTTPURLResponse
        var data: Data
        var text: String { String(data: data, encoding: .utf8) ?? "" }
        var json: [String: Any]? {
            (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
        var isSuccess: Bool { (200..<300).contains(status) }
    }

    /// Describe a transport error distinguishing timeout / connect / DNS.
    static func describe(_ error: Error) -> String {
        if let error = error as? HarkError { return error.message }
        if let error = error as? AccountStore.StoreError { return error.description }
        if let error = error as? KeychainVault.VaultError { return error.description }
        if error is CancellationError { return "已取消" }
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else {
            if ns.domain == NSCocoaErrorDomain || ns.domain == NSPOSIXErrorDomain {
                return AccountStore.storageReason(error)
            }
            return "操作未完成（代码 \(ns.code)），请重试"
        }
        switch ns.code {
        case NSURLErrorTimedOut:
            return "连接 app.hark.com 超时，请检查网络或代理后重试"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return "无法解析 app.hark.com（DNS），请检查网络或代理设置"
        case NSURLErrorNotConnectedToInternet:
            return "设备未连接互联网，请检查 Wi-Fi 或蜂窝网络"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot:
            return "无法与 app.hark.com 建立安全连接，请检查设备时间及代理证书"
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost,
             NSURLErrorDataNotAllowed:
            return "无法连接 app.hark.com，请检查网络、VPN 或代理设置"
        case NSURLErrorCancelled:
            return "已取消"
        default:
            return "连接 app.hark.com 失败（网络代码 \(ns.code)），请检查网络或代理"
        }
    }

    func request(method: String, url: URL, headers: [String: String],
                 jsonBody: [String: Any]? = nil, rawBody: Data? = nil,
                 sink: CookieSink? = nil) async throws -> Response {
        try Task.checkCancellation()
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue(Self.safariUA, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        } else if let rawBody {
            req.httpBody = rawBody
        }
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw HarkError("响应异常")
        }
        sink?.capture(http)
        return Response(status: http.statusCode, headers: http, data: data)
    }

    /// Authenticated headers (hark_headers in the reference).
    static func authHeaders(cookieHeader: String) -> [String: String] {
        [
            "Cookie": cookieHeader,
            "Origin": origin,
            "Referer": origin + "/",
            "Accept": "application/json",
        ]
    }

    /// OAuth start/redeem headers.
    static func oauthHeaders(region: String? = nil) -> [String: String] {
        var h = ["Origin": origin, "Referer": origin + "/login"]
        if let region, !region.trimmingCharacters(in: .whitespaces).isEmpty {
            h["X-Hark-Region"] = region.trimmingCharacters(in: .whitespaces)
        }
        return h
    }

    static func validateProxyURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https", "socks5", "socks5h"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        return trimmed
    }

    static func proxyDictionary(_ proxy: String) -> [AnyHashable: Any]? {
        guard let url = URL(string: proxy), let host = url.host else { return nil }
        let port = url.port ?? 80
        switch url.scheme?.lowercased() {
        case "http", "https":
            return [
                "HTTPEnable": true,
                "HTTPProxy": host,
                "HTTPPort": port,
                "HTTPSEnable": true,
                "HTTPSProxy": host,
                "HTTPSPort": port,
            ]
        case "socks5", "socks5h":
            return [
                "SOCKSEnable": true,
                "SOCKSProxy": host,
                "SOCKSPort": port,
            ]
        default:
            return nil
        }
    }

    static func url(_ path: String, query: [(String, String)] = []) -> URL {
        var comps = URLComponents(string: base + path)!
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
        }
        return comps.url!
    }
}

// MARK: - PKCE (non-standard: challenge smuggled in callback nonce)

struct HarkPKCE {
    let verifier: String
    let nonce: String

    static func generate() -> HarkPKCE {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &rng) }
        }
        let verifier = base64url(Data(bytes))
        let challenge = base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        return HarkPKCE(verifier: verifier, nonce: "pkce." + challenge)
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
