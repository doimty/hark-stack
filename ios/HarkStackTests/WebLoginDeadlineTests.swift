import XCTest
import UIKit
@_weakLinked import WebKit
@testable import HarkStack

/// The real controller and login lease, with a monotonic clock and a WebView
/// that holds callbacks without loading a page or contacting Hark.
final class WebLoginDeadlineTests: XCTestCase {
    @MainActor private final class Clock {
        var value: TimeInterval = 1_000
    }

    @MainActor private func fixture(_ clock: Clock,
                                    completion: @escaping (Result<String, HarkError>) -> Void)
        -> (WebLoginViewController, StalledLoginWebView) {
        var page: StalledLoginWebView!
        let controller = WebLoginViewController(now: { clock.value }, makeWebView: { configuration in
            let web = StalledLoginWebView(frame: .zero, configuration: configuration)
            page = web
            return web
        }, completion: completion)
        controller.loadViewIfNeeded()
        return (controller, page)
    }

    @MainActor func testPendingSessionProbeTimesOutOnceAndReleasesLoginForRetry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Keep account", email: "",
                              subject: "id:timeout", expired: true, quota: nil,
                              messages: [.assistant(content: "Keep history")], threadUrl: nil, approval: nil)
        try store.insert(account)
        let file = directory.appendingPathComponent("hark-v1.json")
        let original = try Data(contentsOf: file)
        let service = ChatService(store: store)
        let lease = try service.beginLogin(existingId: account.id)
        defer { lease.finish() }
        let clock = Clock()
        var results: [Result<String, HarkError>] = []
        let (controller, page) = fixture(clock) {
            XCTAssertTrue(lease.finish())
            results.append($0)
        }
        controller.poll()
        XCTAssertEqual(page.scripts.count, 1)
        XCTAssertTrue(page.scripts[0].contains("harkSessionCheck"))
        XCTAssertFalse(page.configuration.websiteDataStore.isPersistent)
        XCTAssertTrue(service.loginInFlight)
        clock.value = 1_599.999
        controller.poll()
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(page.scripts.count, 1)
        XCTAssertEqual(page.stops, 0)
        clock.value = 1_600
        controller.poll()
        XCTAssertEqual(results.count, 1)
        guard let result = results.first, case .failure(let error) = result else { return XCTFail("Expected login timeout") }
        XCTAssertEqual(error.message, "登录超时，未检测到登录会话，请重试")
        XCTAssertEqual(page.stops, 1)
        XCTAssertFalse(service.loginInFlight)
        XCTAssertFalse(service.anyBusy)
        XCTAssertEqual(store.account(id: account.id), account)
        XCTAssertEqual(try Data(contentsOf: file), original)
        let retry = try service.beginLogin(existingId: account.id)
        defer { retry.finish() }
        // A late evaluation error or timer tick must not release a new lease.
        page.completeNext(error: URLError(.cancelled))
        clock.value = 2_000
        controller.poll()
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(page.stops, 1)
        XCTAssertEqual(page.scripts.count, 1)
        XCTAssertTrue(service.loginInFlight)
        XCTAssertTrue(retry.finish())
    }

    @MainActor func testContinuouslyLoadingPageStillReachesDeadline() {
        let clock = Clock()
        var results: [Result<String, HarkError>] = []
        let (controller, page) = fixture(clock) { results.append($0) }
        page.heldLoading = true
        clock.value = 1_599.999
        controller.poll()
        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(page.scripts.isEmpty)
        clock.value = 1_600
        controller.poll()
        controller.poll()
        XCTAssertEqual(results.count, 1)
        guard let result = results.first, case .failure(let error) = result else { return XCTFail("Expected login timeout") }
        XCTAssertTrue(error.message.contains("登录超时"))
        XCTAssertTrue(page.scripts.isEmpty)
        XCTAssertEqual(page.stops, 1)
    }

    @MainActor func testProbeErrorCanRetryAndCancelIgnoresLateProbeResult() throws {
        let clock = Clock()
        var results: [Result<String, HarkError>] = []
        let (controller, page) = fixture(clock) { results.append($0) }
        controller.poll()
        page.completeNext(error: URLError(.timedOut))
        controller.poll()
        XCTAssertEqual(page.scripts.count, 2, "A failed probe must permit another check before the deadline")
        XCTAssertTrue(results.isEmpty)
        let cancel = try XCTUnwrap(controller.navigationItem.leftBarButtonItem)
        let action = try XCTUnwrap(cancel.action)
        XCTAssertTrue(UIApplication.shared.sendAction(action, to: cancel.target, from: cancel, for: nil))
        XCTAssertEqual(results.count, 1)
        guard let result = results.first, case .failure(let error) = result else { return XCTFail("Expected cancellation") }
        XCTAssertEqual(error.message, "已取消登录")
        XCTAssertEqual(page.stops, 1)
        page.completeNext(error: URLError(.cancelled))
        clock.value = 2_000
        controller.poll()
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(page.stops, 1)
        XCTAssertEqual(page.scripts.count, 2)
    }
}

@MainActor private final class StalledLoginWebView: WKWebView {
    var heldLoading = false
    private(set) var scripts: [String] = []
    private var completions: [((Any?, Error?) -> Void)?] = []
    private(set) var stops = 0

    override var isLoading: Bool { heldLoading }

    override func loadHTMLString(_ string: String, baseURL: URL?) -> WKNavigation? { nil }

    override func evaluateJavaScript(_ javaScriptString: String,
                                     completionHandler: ((Any?, Error?) -> Void)? = nil) {
        scripts.append(javaScriptString)
        completions.append(completionHandler)
    }

    override func stopLoading() { stops += 1 }

    func completeNext(error: Error?) {
        guard !completions.isEmpty else { return XCTFail("No pending JavaScript evaluation") }
        completions.removeFirst()?(nil, error)
    }
}
