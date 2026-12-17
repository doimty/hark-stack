import XCTest
@testable import HarkStack

/// Drives the production OAuth start request through a local URLProtocol.
/// No live Hark, account store, Keychain or system browser is used.
final class OAuthRateLimitTests: XCTestCase {
    override func tearDown() {
        OAuthRateLimitProtocol.reset()
        super.tearDown()
    }

    func testRateLimitWaitHintHandlesIntegerBoundariesWithoutOverflow() {
        let examples: [(String, String)] = [
            ("0", "0 秒"), ("1", "1 秒"), ("59", "59 秒"),
            ("60", "1 分钟"), ("61", "2 分钟"), ("120", "2 分钟"),
            (" 121\r\n", "3 分钟"),
            ("9223372036854775807", "153722867280912931 分钟"),
            ("18446744073709551615", "307445734561825861 分钟"),
        ]
        for (header, expected) in examples {
            XCTAssertEqual(AuthService.oauthRateLimitMessage(retryAfter: header),
                           "Hark 接口触发临时限流（HTTP 429，约需等待 \(expected)）", header)
        }
    }

    func testMalformedNegativeOrUnrepresentableWaitUsesRetryHint() {
        for header in [nil, "", "  ", "-1", "-9223372036854775808", "1.5", "NaN",
                       "18446744073709551616", String(repeating: "9", count: 200)] {
            XCTAssertEqual(AuthService.oauthRateLimitMessage(retryAfter: header),
                           "Hark 接口触发临时限流（HTTP 429，请稍后重试）")
        }
    }

    func testRateLimitedStartCanRetryThenReturnValidOAuthURL() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OAuthRateLimitProtocol.self]
        let api = HarkAPI(timeout: 5, configuration: config)
        let authorization = "https://identity.example.invalid/authorize?state=retry-only"
        OAuthRateLimitProtocol.configure([
            .init(status: 429, headers: ["Retry-After": String(Int.max)], json: [:]),
            .init(status: 429, headers: ["Retry-After": "-1"], json: [:]),
            .init(status: 200, headers: ["x-hark-region": "eu"], json: ["url": authorization]),
        ])
        for expected in ["153722867280912931 分钟", "请稍后重试"] {
            do {
                _ = try await AuthService.startDesktopOAuth(provider: "google", api: api)
                XCTFail("429 must return a recoverable login error")
            } catch let error as HarkError {
                XCTAssertTrue(error.message.contains("HTTP 429"))
                XCTAssertTrue(error.message.contains(expected), error.message)
                XCTAssertFalse(error.message.contains("网络"))
            }
        }
        let result = try await AuthService.startDesktopOAuth(provider: "apple", api: api)
        let url = try XCTUnwrap(URLComponents(url: result.browserUrl, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "app.hark.com")
        XCTAssertEqual(url.path, "/api/auth/expo-authorization-proxy")
        XCTAssertEqual(url.queryItems?.first { $0.name == "authorizationURL" }?.value, authorization)
        XCTAssertEqual(url.queryItems?.first { $0.name == "hark_region" }?.value, "eu")
        XCTAssertEqual(result.region, "eu")
        XCTAssertTrue(result.pkce.nonce.hasPrefix("pkce."))
        let requests = OAuthRateLimitProtocol.requests
        XCTAssertEqual(requests.count, 3, "Only explicit attempts may issue a request")
        XCTAssertEqual(requests.map(\.provider), ["google", "google", "apple"])
        XCTAssertTrue(requests.allSatisfy { $0.method == "POST" && $0.host == "app.hark.com"
            && $0.path == "/api/auth/sign-in/social" && $0.disableRedirect })
        XCTAssertEqual(Set(requests.map(\.callback)).count, 3, "Every retry must use a fresh nonce")
        XCTAssertEqual(URLComponents(string: try XCTUnwrap(requests.last?.callback))?
            .queryItems?.first { $0.name == "nonce" }?.value, result.pkce.nonce)
    }
}

private final class OAuthRateLimitProtocol: URLProtocol {
    struct Response {
        let status: Int
        let headers: [String: String]
        let json: [String: Any]
    }

    struct Request {
        let method: String?
        let host: String?
        let path: String?
        let provider: String?
        let callback: String
        let disableRedirect: Bool
    }

    private static let lock = NSLock()
    private static var responses: [Response] = []
    private static var captured: [Request] = []

    static var requests: [Request] {
        lock.lock(); defer { lock.unlock() }
        return captured
    }

    static func configure(_ values: [Response]) {
        lock.lock(); defer { lock.unlock() }
        responses = values
        captured = []
    }

    static func reset() { configure([]) }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 { break }
                body.append(contentsOf: bytes.prefix(count))
            }
        }
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        Self.lock.lock()
        Self.captured.append(Request(method: request.httpMethod, host: request.url?.host,
                                     path: request.url?.path, provider: json?["provider"] as? String,
                                     callback: json?["callbackURL"] as? String ?? "",
                                     disableRedirect: json?["disableRedirect"] as? Bool == true))
        let next = Self.responses.isEmpty ? nil : Self.responses.removeFirst()
        Self.lock.unlock()
        guard let next, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: next.status,
                                             httpVersion: "HTTP/1.1", headerFields: next.headers),
              let data = try? JSONSerialization.data(withJSONObject: next.json) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
