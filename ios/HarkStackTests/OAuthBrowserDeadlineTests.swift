import XCTest
@testable import HarkStack

/// Real browser coordinator + login lease and on-disk account. Browser and
/// monotonic scheduling are controlled; no Hark account or real credential.
final class OAuthBrowserDeadlineTests: XCTestCase {
    private final class Clock {
        var value: TimeInterval = 1_000
        var actions: [() -> Void] = []
        var delays: [TimeInterval] = []
        var cancelled: [Int] = []

        func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) -> (() -> Void) {
            let id = actions.count
            actions.append(action)
            delays.append(delay)
            return { self.cancelled.append(id) }
        }

        // Deliberately permit already cancelled work to execute. The real
        // coordinator must remain safe even when a callback was already queued.
        func fire(_ index: Int = 0) { actions[index]() }
    }

    private final class Browser: OAuthBrowser {
        let callback: (URL?, Error?) -> Void
        var acceptsStart = true
        var onStart: (() -> Void)?
        var onCancel: (() -> Void)?
        private(set) var starts = 0
        private(set) var cancels = 0

        init(callback: @escaping (URL?, Error?) -> Void) { self.callback = callback }
        func start() -> Bool { starts += 1; onStart?(); return acceptsStart }
        func cancel() { cancels += 1; onCancel?() }
    }

    private let callback = URL(string: "hark-desktop://sign-in?code=synthetic")!

    @MainActor func testNoCallbackExpiresAt600AndLateOldWorkCannotReleaseRetry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountStore(directory: directory)
        let account = Account(id: UUID().uuidString.lowercased(), alias: "Keep OAuth account", email: "",
                              subject: "id:browser-timeout", expired: true, quota: nil,
                              messages: [.assistant(content: "Keep history")], threadUrl: nil, approval: nil)
        try store.insert(account)
        let file = directory.appendingPathComponent("hark-v1.json")
        let original = try Data(contentsOf: file)
        let service = ChatService(store: store)
        let lease = try service.beginLogin(existingId: account.id)
        defer { lease.finish() }
        let clock = Clock()
        var browser: Browser!
        var results: [OAuthBrowserAttempt.BrowserResult] = []
        let attempt = OAuthBrowserAttempt(now: { clock.value }, schedule: clock.schedule) { callback in
            browser = Browser(callback: callback)
            // ASWebAuthenticationSession.cancel may deliver its completion.
            browser.onCancel = { callback(nil, HarkError("cancel after timeout")) }
            return browser
        }
        attempt.start {
            XCTAssertTrue(lease.finish())
            results.append($0)
        }
        XCTAssertEqual(browser.starts, 1)
        XCTAssertEqual(clock.delays, [600])
        XCTAssertTrue(service.loginInFlight)
        XCTAssertThrowsError(try service.beginLogin(existingId: nil))
        clock.value = 1_599.999
        clock.fire()
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(browser.cancels, 0)
        XCTAssertEqual(clock.delays.count, 2)
        XCTAssertEqual(clock.delays[1], 0.001, accuracy: 0.000001)
        clock.value = 1_600
        clock.fire(1)
        XCTAssertEqual(results.count, 1)
        guard case .failure(let error) = try XCTUnwrap(results.first) else { return XCTFail("Expected timeout") }
        XCTAssertEqual((error as? HarkError)?.message, "授权已超时，请重试")
        XCTAssertEqual(browser.cancels, 1)
        XCTAssertFalse(service.loginInFlight)
        XCTAssertFalse(service.anyBusy)
        XCTAssertEqual(store.account(id: account.id), account)
        XCTAssertEqual(try Data(contentsOf: file), original)

        let retryLease = try service.beginLogin(existingId: account.id)
        defer { retryLease.finish() }
        let retryClock = Clock()
        var retryBrowser: Browser!
        var retryResults: [OAuthBrowserAttempt.BrowserResult] = []
        let retryAttempt = OAuthBrowserAttempt(now: { retryClock.value }, schedule: retryClock.schedule) { callback in
            retryBrowser = Browser(callback: callback)
            return retryBrowser
        }
        retryAttempt.start { retryResults.append($0) }
        browser.callback(callback, nil)
        browser.callback(nil, HarkError("late cancellation"))
        clock.fire()
        clock.fire(1)
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(retryResults.isEmpty)
        XCTAssertTrue(service.loginInFlight)
        XCTAssertEqual(retryBrowser.cancels, 0)
        retryBrowser.callback(callback, nil)
        XCTAssertEqual(try retryResults.first?.get(), callback)
        // Browser success does not release the lease during identity checks
        // and final persistence. This is still the login() caller's job.
        XCTAssertTrue(service.loginInFlight)
        XCTAssertTrue(retryLease.finish())
    }

    @MainActor func testCallbackBeforeDeadlineSucceedsOnceAndCancelsTimer() throws {
        let clock = Clock()
        var browser: Browser!
        var results: [OAuthBrowserAttempt.BrowserResult] = []
        let attempt = OAuthBrowserAttempt(now: { clock.value }, schedule: clock.schedule) { callback in
            browser = Browser(callback: callback)
            return browser
        }
        attempt.start { results.append($0) }
        clock.value = 1_599.999
        browser.callback(callback, nil)
        XCTAssertEqual(try results.first?.get(), callback)
        XCTAssertEqual(clock.cancelled, [0])
        XCTAssertEqual(browser.cancels, 0)
        clock.value = 2_000
        clock.fire()
        browser.callback(nil, HarkError("late error"))
        attempt.start { _ in XCTFail("Attempt restarted") }
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(browser.starts, 1)
    }

    @MainActor func testCallbackAtOrAfterDeadlineExpiresEvenBeforeTimerRuns() throws {
        for time in [1_600.0, 1_601.0] {
            let clock = Clock()
            var browser: Browser!
            var results: [OAuthBrowserAttempt.BrowserResult] = []
            let attempt = OAuthBrowserAttempt(now: { clock.value }, schedule: clock.schedule) { callback in
                browser = Browser(callback: callback)
                return browser
            }
            attempt.start { results.append($0) }
            clock.value = time
            browser.callback(callback, nil)
            XCTAssertEqual(results.count, 1)
            guard case .failure(let error) = try XCTUnwrap(results.first) else { return XCTFail("Accepted late URL") }
            XCTAssertEqual((error as? HarkError)?.message, "授权已超时，请重试")
            XCTAssertEqual(browser.cancels, 1)
            XCTAssertEqual(clock.cancelled, [0])
            clock.fire()
            XCTAssertEqual(results.count, 1)
        }
    }

    @MainActor func testStartRejectionCancelsOnceAndCannotCompleteAgain() throws {
        let clock = Clock()
        var browser: Browser!
        var results: [OAuthBrowserAttempt.BrowserResult] = []
        let attempt = OAuthBrowserAttempt(now: { clock.value }, schedule: clock.schedule) { callback in
            browser = Browser(callback: callback)
            browser.acceptsStart = false
            browser.onCancel = { callback(nil, HarkError("synchronous cancel")) }
            return browser
        }
        attempt.start { results.append($0) }
        guard case .failure(let error) = try XCTUnwrap(results.first) else { return XCTFail("Expected start failure") }
        XCTAssertEqual((error as? HarkError)?.message, "无法拉起 iOS 系统登录窗")
        XCTAssertEqual(browser.cancels, 1)
        XCTAssertEqual(clock.cancelled, [0])
        browser.callback(callback, nil)
        clock.value = 2_000
        clock.fire()
        XCTAssertEqual(results.count, 1)
    }

    @MainActor func testSynchronousSuccessCannotBeOverwrittenByFalseStartReturn() throws {
        let clock = Clock()
        var browser: Browser!
        var results: [OAuthBrowserAttempt.BrowserResult] = []
        let url = callback
        let attempt = OAuthBrowserAttempt(now: { clock.value }, schedule: clock.schedule) { callback in
            browser = Browser(callback: callback)
            browser.acceptsStart = false
            browser.onStart = { callback(url, nil) }
            return browser
        }
        attempt.start { results.append($0) }
        XCTAssertEqual(try results.first?.get(), callback)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(clock.cancelled, [0])
        XCTAssertEqual(browser.cancels, 0)
        clock.fire()
        XCTAssertEqual(results.count, 1)
    }

    @MainActor func testCancellationAndMissingCallbackInvalidateDeadline() throws {
        for error in [HarkError("已取消系统浏览器登录") as Error?, nil] {
            let clock = Clock()
            var browser: Browser!
            var results: [OAuthBrowserAttempt.BrowserResult] = []
            let attempt = OAuthBrowserAttempt(now: { clock.value }, schedule: clock.schedule) { callback in
                browser = Browser(callback: callback)
                return browser
            }
            attempt.start { results.append($0) }
            browser.callback(nil, error)
            guard case .failure(let received) = try XCTUnwrap(results.first) else { return XCTFail("Expected failure") }
            XCTAssertEqual((received as? HarkError)?.message,
                           error == nil ? "系统浏览器登录失败：未收到授权回调" : "已取消系统浏览器登录")
            XCTAssertEqual(clock.cancelled, [0])
            XCTAssertEqual(browser.cancels, 0)
            clock.value = 2_000
            clock.fire()
            XCTAssertEqual(results.count, 1)
        }
    }

    @MainActor func testCallbackFromBackgroundIsDeliveredOnceOnMainThread() async throws {
        let clock = Clock()
        var browser: Browser!
        let completed = expectation(description: "main-thread completion")
        completed.assertForOverFulfill = true
        let url = callback
        let attempt = OAuthBrowserAttempt(now: { clock.value }, schedule: clock.schedule) { callback in
            browser = Browser(callback: callback)
            return browser
        }
        attempt.start { result in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(try? result.get(), url)
            completed.fulfill()
        }
        let deliver = try XCTUnwrap(browser).callback
        DispatchQueue.global().async { deliver(url, nil) }
        await fulfillment(of: [completed], timeout: 3)
        clock.value = 2_000
        clock.fire()
        XCTAssertEqual(clock.cancelled, [0])
        withExtendedLifetime(attempt) {}
    }

    @MainActor func testRealScheduledDeadlineExpiresWithoutAnyBrowserCallback() async throws {
        let completed = expectation(description: "active scheduled timeout")
        completed.assertForOverFulfill = true
        var browser: Browser!
        let attempt = OAuthBrowserAttempt(timeout: 0.02) { callback in
            browser = Browser(callback: callback)
            return browser
        }
        attempt.start { result in
            XCTAssertTrue(Thread.isMainThread)
            guard case .failure(let error) = result else { return XCTFail("Expected active timeout") }
            XCTAssertEqual((error as? HarkError)?.message, "授权已超时，请重试")
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 3)
        XCTAssertEqual(browser.cancels, 1)
        withExtendedLifetime(attempt) {}
    }
}
