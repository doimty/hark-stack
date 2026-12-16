import XCTest
import UIKit
@testable import HarkStack

/// Intercepts every request. No Hark account, Keychain or live network is used.
final class ImageLoaderTests: XCTestCase {
    override func tearDown() {
        ImageProtocol.reset()
        super.tearDown()
    }

    private func loader() -> ImageLoader {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageProtocol.self]
        return ImageLoader(configuration: config, proxyURL: { nil })
    }

    @MainActor private func png(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }

    private func load(_ loader: ImageLoader, _ url: String, cookie: String?) async -> UIImage? {
        await withCheckedContinuation { continuation in
            loader.load(urlString: url, cookieHeader: cookie) { image in
                continuation.resume(returning: image)
            }
        }
    }

    @MainActor func testSameURLKeepsAccountAndSignedOutImagesSeparate() async throws {
        let red = png(.red), blue = png(.blue), gray = png(.gray)
        ImageProtocol.install { request in
            switch request.value(forHTTPHeaderField: "Cookie") {
            case "session=alpha": return (200, red)
            case "session=beta": return (200, blue)
            default: return (200, gray)
            }
        }
        let loader = loader()
        let url = "https://app.hark.com/test/private-image.png"
        let alphaResult = await load(loader, url, cookie: "session=alpha")
        let betaResult = await load(loader, url, cookie: "session=beta")
        let signedOutResult = await load(loader, url, cookie: nil)
        let alpha = try XCTUnwrap(alphaResult)
        let beta = try XCTUnwrap(betaResult)
        let signedOut = try XCTUnwrap(signedOutResult)
        XCTAssertNotEqual(alpha.pngData(), beta.pngData())
        XCTAssertNotEqual(alpha.pngData(), signedOut.pngData())
        XCTAssertEqual(ImageProtocol.requests.count, 3)
        let cached = await load(loader, url, cookie: "session=alpha")
        XCTAssertTrue(cached === alpha)
        XCTAssertEqual(ImageProtocol.requests.count, 3)
    }

    @MainActor func testOnlyHarkHTTPSOriginReceivesExplicitCookie() async throws {
        for (address, expected) in [
            ("https://app.hark.com/image.png", "session=alpha"),
            ("https://app.hark.com:443/image.png", "session=alpha"),
            ("https://app.hark.com:8443/image.png", nil),
            ("https://app.hark.com.example.invalid/image.png", nil),
            ("https://cdn.example.invalid/image.png", nil),
        ] as [(String, String?)] {
            let request = try XCTUnwrap(ImageLoader.request(url: URL(string: address)!, cookieHeader: "session=alpha"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), expected, address)
            XCTAssertFalse(request.httpShouldHandleCookies, address)
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        }
        for address in ["http://app.hark.com/image.png", "file:///image.png", "https://user:password@app.hark.com/image.png"] {
            XCTAssertNil(ImageLoader.request(url: URL(string: address)!, cookieHeader: "session=alpha"))
        }
        let data = png(.green)
        ImageProtocol.install { _ in (200, data) }
        let image = await load(loader(), "https://cdn.example.invalid/image.png", cookie: "session=alpha")
        XCTAssertNotNil(image)
        let request = try XCTUnwrap(ImageProtocol.requests.first)
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertFalse(request.httpShouldHandleCookies)
    }

    @MainActor func testHTTPErrorBodyIsNotDisplayedOrCached() async throws {
        let data = png(.orange)
        ImageProtocol.install { _ in (403, data) }
        let loader = loader()
        let url = "https://app.hark.com/test/expired.png"
        let rejected = await load(loader, url, cookie: "session=alpha")
        XCTAssertNil(rejected)
        ImageProtocol.install { _ in (200, data) }
        let recovered = await load(loader, url, cookie: "session=alpha")
        XCTAssertNotNil(recovered)
        XCTAssertEqual(ImageProtocol.requests.count, 2)
    }

    @MainActor func testRedirectRebuildsCredentialsAndRejectsHTTPDowngrade() throws {
        let origin = URL(string: "https://app.hark.com/image.png")!
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: origin)
        let response = HTTPURLResponse(url: origin, statusCode: 302, httpVersion: nil, headerFields: nil)!
        let delegate = ImageLoader.RedirectDelegate(cookieHeader: "session=alpha")
        for (address, expected) in [
            ("https://cdn.example.invalid/image.png", nil),
            ("https://app.hark.com/another.png", "session=alpha"),
        ] as [(String, String?)] {
            var redirected = URLRequest(url: URL(string: address)!)
            redirected.setValue("session=wrong", forHTTPHeaderField: "Cookie")
            var called = false
            delegate.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: redirected) {
                called = true
                XCTAssertNotNil($0)
                XCTAssertEqual($0?.url, redirected.url)
                XCTAssertEqual($0?.value(forHTTPHeaderField: "Cookie"), expected)
                XCTAssertEqual($0?.httpShouldHandleCookies, false)
            }
            XCTAssertTrue(called)
        }
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                            newRequest: URLRequest(url: URL(string: "http://app.hark.com/image.png")!)) {
            XCTAssertNil($0)
        }
    }
}

private final class ImageProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> (Int, Data))?
    private static var captured: [URLRequest] = []

    static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return captured
    }

    static func install(_ next: @escaping (URLRequest) -> (Int, Data)) {
        lock.lock(); defer { lock.unlock() }
        handler = next
    }

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        handler = nil
        captured = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handler
        Self.captured.append(request)
        Self.lock.unlock()
        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        let (code, data) = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "image/png"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
