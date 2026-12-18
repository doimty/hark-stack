import Foundation

/// One browser wait, including the no-callback path. All state transitions run
/// on the main thread; the browser may deliver its completion from any queue.
protocol OAuthBrowser: AnyObject {
    func start() -> Bool
    func cancel()
}

final class OAuthBrowserAttempt {
    typealias BrowserResult = Result<URL, Error>
    typealias Schedule = (TimeInterval, @escaping () -> Void) -> (() -> Void)

    private let timeout: TimeInterval
    private let now: () -> TimeInterval
    private let schedule: Schedule
    private let makeBrowser: (@escaping (URL?, Error?) -> Void) -> OAuthBrowser
    private var browser: OAuthBrowser?
    private var cancelDeadline: (() -> Void)?
    private var completion: ((BrowserResult) -> Void)?
    private var startedAt: TimeInterval?
    private var finished = false

    init(timeout: TimeInterval = 600,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedule: @escaping Schedule = { delay, action in
             let work = DispatchWorkItem(block: action)
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
             return { work.cancel() }
         },
         makeBrowser: @escaping (@escaping (URL?, Error?) -> Void) -> OAuthBrowser) {
        self.timeout = timeout
        self.now = now
        self.schedule = schedule
        self.makeBrowser = makeBrowser
    }

    func start(completion: @escaping (BrowserResult) -> Void) {
        precondition(Thread.isMainThread)
        guard startedAt == nil else { return }
        startedAt = now()
        self.completion = completion
        let browser = makeBrowser { [weak self] url, error in
            let receive: () -> Void = { self?.receive(url: url, error: error) }
            if Thread.isMainThread { receive() }
            else { DispatchQueue.main.async { receive() } }
        }
        self.browser = browser
        armDeadline()
        // A synchronous callback during start(), including a false return
        // afterwards, must not finish the checked continuation twice.
        if !browser.start() {
            finish(.failure(HarkError("无法拉起 iOS 系统登录窗")), cancelBrowser: true)
        }
    }

    private func armDeadline() {
        guard !finished, let startedAt else { return }
        let remaining = timeout - (now() - startedAt)
        guard remaining > 0 else { return expire() }
        cancelDeadline = schedule(remaining) { [weak self] in
            guard let self, !self.finished else { return }
            self.cancelDeadline = nil
            // Check monotonic elapsed time as well as scheduling a deadline.
            // This also makes a delayed timer / resumed app reject late URLs.
            self.armDeadline()
        }
    }

    private func receive(url: URL?, error: Error?) {
        precondition(Thread.isMainThread)
        guard !finished, let startedAt else { return }
        guard now() - startedAt < timeout else { return expire() }
        if let url { finish(.success(url), cancelBrowser: false) }
        else { finish(.failure(error ?? HarkError("系统浏览器登录失败：未收到授权回调")), cancelBrowser: false) }
    }

    private func expire() {
        finish(.failure(HarkError("授权已超时，请重试")), cancelBrowser: true)
    }

    private func finish(_ result: BrowserResult, cancelBrowser: Bool) {
        precondition(Thread.isMainThread)
        guard !finished else { return }
        finished = true
        cancelDeadline?()
        cancelDeadline = nil
        let oldBrowser = browser
        browser = nil
        let deliver = completion
        completion = nil
        // Invalidate first: cancel() is allowed to call back synchronously.
        if cancelBrowser { oldBrowser?.cancel() }
        deliver?(result)
    }
}
