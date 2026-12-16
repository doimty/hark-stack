import XCTest
@testable import HarkStack

/// Uses real URLSession tasks with a local URLProtocol. No account store,
/// Keychain, proxy settings or live network is accessed.
final class HarkAPILifecycleTests: XCTestCase {
    override func tearDown() {
        LifecycleProtocol.reset()
        super.tearDown()
    }

    private final class Lifetime {
        weak var session: URLSession?
        weak var delegate: AnyObject?
    }

    private func api(_ lifetime: Lifetime) -> HarkAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LifecycleProtocol.self]
        return HarkAPI(timeout: 5, configuration: config) { configuration, delegate in
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            lifetime.session = session
            lifetime.delegate = delegate
            return session
        }
    }

    private func url(_ path: String) -> URL {
        URL(string: "https://lifecycle.example.invalid/\(path)")!
    }

    private func assertReleased(_ lifetime: Lifetime,
                                file: StaticString = #filePath, line: UInt = #line) async {
        // URLSession invalidation and delegate release happen asynchronously.
        // Observing both weak references detects the original retained session.
        let released = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            lifetime.session == nil && lifetime.delegate == nil
        }, object: nil)
        await fulfillment(of: [released], timeout: 5)
        XCTAssertNil(lifetime.session, file: file, line: line)
        XCTAssertNil(lifetime.delegate, file: file, line: line)
    }

    func testConsecutiveRequestsReuseSessionThenReleaseItWithOwner() async throws {
        let lifetime = Lifetime()
        var client: HarkAPI? = api(lifetime)
        weak var owner = client
        let identity = lifetime.session.map { ObjectIdentifier($0) }
        XCTAssertNotNil(identity)
        for path in ["first", "second", "third"] {
            let response = try await client!.request(method: "GET", url: url(path), headers: [:])
            XCTAssertTrue(response.isSuccess)
            XCTAssertEqual(response.text, "/\(path)")
            XCTAssertEqual(lifetime.session.map { ObjectIdentifier($0) }, identity)
            XCTAssertNotNil(lifetime.delegate)
        }
        XCTAssertEqual(LifecycleProtocol.paths, ["/first", "/second", "/third"])
        client = nil
        XCTAssertNil(owner)
        await assertReleased(lifetime)
    }

    func testTransportAndHTTPErrorsPermitReuseAndRelease() async throws {
        let lifetime = Lifetime()
        var client: HarkAPI? = api(lifetime)
        let identity = lifetime.session.map { ObjectIdentifier($0) }
        do {
            _ = try await client!.request(method: "GET", url: url("error"), headers: [:])
            XCTFail("expected the local transport failure")
        } catch {
            let error = error as NSError
            XCTAssertEqual(error.domain, NSURLErrorDomain)
            XCTAssertEqual(error.code, NSURLErrorNetworkConnectionLost)
        }
        let rejected = try await client!.request(method: "GET", url: url("unavailable"), headers: [:])
        XCTAssertEqual(rejected.status, 503)
        XCTAssertFalse(rejected.isSuccess)
        let recovered = try await client!.request(method: "GET", url: url("recovered"), headers: [:])
        XCTAssertTrue(recovered.isSuccess)
        XCTAssertEqual(lifetime.session.map { ObjectIdentifier($0) }, identity)
        XCTAssertEqual(LifecycleProtocol.paths, ["/error", "/unavailable", "/recovered"])
        client = nil
        await assertReleased(lifetime)
    }

    func testInFlightCancellationStopsTaskThenSessionCanBeReusedAndReleased() async throws {
        let started = expectation(description: "local request started")
        let stopped = expectation(description: "local request cancelled")
        LifecycleProtocol.hold(started: { started.fulfill() }, stopped: { stopped.fulfill() })
        let lifetime = Lifetime()
        var client: HarkAPI? = api(lifetime)
        let identity = lifetime.session.map { ObjectIdentifier($0) }
        let heldURL = url("hold")
        var worker: Task<HarkAPI.Response, Error>? = Task { [client = client!] in
            try await client.request(method: "GET", url: heldURL, headers: [:])
        }
        defer { worker?.cancel() }
        await fulfillment(of: [started], timeout: 3)
        worker!.cancel()
        do {
            _ = try await worker!.value
            XCTFail("expected cancellation of the in-flight request")
        } catch {
            XCTAssertTrue(error is CancellationError || (error as NSError).code == NSURLErrorCancelled)
        }
        worker = nil
        await fulfillment(of: [stopped], timeout: 3)
        let recovered = try await client!.request(method: "GET", url: url("after-cancel"), headers: [:])
        XCTAssertTrue(recovered.isSuccess)
        XCTAssertEqual(lifetime.session.map { ObjectIdentifier($0) }, identity)
        XCTAssertEqual(LifecycleProtocol.paths, ["/hold", "/after-cancel"])
        client = nil
        await assertReleased(lifetime)
    }
}

private final class LifecycleProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var captured: [String] = []
    private static var onStart: (() -> Void)?
    private static var onStop: (() -> Void)?

    static var paths: [String] {
        lock.lock(); defer { lock.unlock() }
        return captured
    }

    static func hold(started: @escaping () -> Void, stopped: @escaping () -> Void) {
        lock.lock(); defer { lock.unlock() }
        onStart = started
        onStop = stopped
    }

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        captured = []
        onStart = nil
        onStop = nil
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url!.path
        Self.lock.lock()
        Self.captured.append(path)
        let onStart = Self.onStart
        Self.lock.unlock()
        if path == "/hold" {
            onStart?()
            return
        }
        if path == "/error" {
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: path == "/unavailable" ? 503 : 200,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(path.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        guard request.url?.path == "/hold" else { return }
        Self.lock.lock()
        let onStop = Self.onStop
        Self.onStop = nil
        Self.lock.unlock()
        onStop?()
    }
}
