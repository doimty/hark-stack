#if DEBUG && targetEnvironment(simulator)
import Foundation
import UIKit

/// Deterministic service boundaries for XCUITest, never compiled into a device
/// build. The actual controllers, WebKit form, browser and chat service run.
enum UIAutomation {
    static let enabled = ProcessInfo.processInfo.arguments.contains("--uitesting")
    private static let lock = NSLock()
    private static var packets: [String: String] = [:]
    private static var sent: [[String: Any]] = []
    private static var requestCounts: [String: Int] = [:]
    private static var statusToken = "ui-test-only"
    private static var requestsWhileDragging = 0
    private static var dragging = false
    private static var observedPath = ""
    private static var gestureStartRequests = 0
    private static var heldSamples = 0
    private static var baselineInset: CGFloat = 0
    private static var releasedDistance: CGFloat = 0
    private static weak var refreshScroll: UIScrollView?
    private static var refreshTimer: Timer?

    /// Records real URLProtocol requests during the physical XCUITest drag.
    /// The timer proves the finger stayed beyond the threshold before release.
    static func beginRefreshGesture(in scroll: UIScrollView) {
        lock.lock()
        dragging = true
        requestsWhileDragging = 0
        observedPath = scroll.accessibilityIdentifier == "accounts.list" ? "/api/billing/summary" : "/api/sync/poll"
        gestureStartRequests = requestCounts[observedPath, default: 0]
        lock.unlock()
        heldSamples = 0
        baselineInset = scroll.adjustedContentInset.top
        releasedDistance = 0
        refreshScroll = scroll
        refreshTimer?.invalidate()
        refreshTimer = Timer(timeInterval: 0.05, repeats: true) { _ in
            if scroll.isDragging && -scroll.contentOffset.y - baselineInset >= Theme.Layout.Refresh.releaseDistance {
                heldSamples += 1
            }
            publishRefreshObservation()
        }
        RunLoop.main.add(refreshTimer!, forMode: .common)
        publishRefreshObservation()
    }

    static func endRefreshGesture() {
        if let scroll = refreshScroll { releasedDistance = max(0, -scroll.contentOffset.y - baselineInset) }
        refreshTimer?.invalidate()
        refreshTimer = nil
        lock.lock(); dragging = false; lock.unlock()
        publishRefreshObservation()
    }

    static func recordRequest(_ request: URLRequest) {
        let path = request.url?.path ?? ""
        lock.lock()
        requestCounts[path, default: 0] += 1
        if dragging && path == observedPath { requestsWhileDragging += 1 }
        lock.unlock()
        DispatchQueue.main.async { publishRefreshObservation(); publishPendingRecovery() }
    }

    private static func publishRefreshObservation() {
        guard let scroll = refreshScroll else { return }
        lock.lock()
        let value: [String: Any] = ["requests": requestCounts[observedPath, default: 0],
                                  "before": gestureStartRequests, "whileHeld": requestsWhileDragging,
                                  "dragging": dragging, "thresholdSamples": heldSamples,
                                  "releaseDistance": Double(releasedDistance)]
        lock.unlock()
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        scroll.accessibilityValue = String(data: data, encoding: .utf8)
    }
    static let cookie = HTTPCookie(properties: [
        .name: "session_token", .value: "ui-test-only", .domain: "app.hark.com",
        .path: "/", .secure: "TRUE", .expires: Date().addingTimeInterval(3600),
    ])!
    static let rawCookies = """
    [{"name":"session_token","value":"ui-test-only","domain":"app.hark.com","path":"/","secure":true,"httpOnly":true}]
    """
    static let holdsGeneration = ProcessInfo.processInfo.arguments.contains("--fixture-generation")
    static let failsSync = ProcessInfo.processInfo.arguments.contains("--fixture-sync-failure")
    static let recoversSessionStatus = ProcessInfo.processInfo.arguments.contains("--fixture-session-response-recovery")
    static let rotatesSessionStatus = ProcessInfo.processInfo.arguments.contains("--fixture-status-cookie-renewal")
    static let timesOutOAuthBrowser = ProcessInfo.processInfo.arguments.contains("--fixture-oauth-browser-timeout")
    static let reauthenticatesWithoutQuota = ProcessInfo.processInfo.arguments.contains("--fixture-reauth-quota-unavailable")
    static let recoversPending = ProcessInfo.processInfo.arguments.contains("--fixture-pending-recovery")
    static let pendingIsOffline = ProcessInfo.processInfo.arguments.contains("--fixture-pending-offline")
    static let pendingHasNoUpdates = ProcessInfo.processInfo.arguments.contains("--fixture-pending-no-updates")
    static let pendingHasMalformedHistory = ProcessInfo.processInfo.arguments.contains("--fixture-pending-malformed-history")
    static let pendingWasDelivered = ProcessInfo.processInfo.arguments.contains("--fixture-pending-delivered")
    static let holdsPendingSend = ProcessInfo.processInfo.arguments.contains("--fixture-pending-hold-send")
    private static var recoveredPending: ChatMessage?
    private static var recoveredKeys: [String] = []
    private static weak var pendingTranscript: UITableView?
    private static var pendingSyncing = false
    private static var pendingBusy = ""

    static func observePendingRecovery(in transcript: UITableView, busy: String, syncing: Bool) {
        guard recoversPending else { return }
        pendingTranscript = transcript
        pendingSyncing = syncing
        pendingBusy = busy
        publishPendingRecovery()
    }

    private static func publishPendingRecovery() {
        guard let transcript = pendingTranscript else { return }
        lock.lock()
        let value: [String: Any] = ["sendRequests": requestCounts["/api/messages/send", default: 0],
                                  "snapshotRequests": requestCounts["/api/sync/poll", default: 0],
                                  "originalKey": recoveredPending?.clientId ?? "",
                                  "postedKeys": recoveredKeys,
                                  "syncing": pendingSyncing, "busy": pendingBusy]
        lock.unlock()
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        transcript.accessibilityValue = String(data: data, encoding: .utf8)
    }

    static func shouldFailSnapshot(_ request: URLRequest) -> Bool {
        guard request.url?.path == "/api/sync/poll" else { return false }
        lock.lock(); defer { lock.unlock() }
        // A delivered fixture's first automatic sync is temporarily offline,
        // then the explicit recovery preflight sees the server record.
        return failsSync || pendingIsOffline || (pendingWasDelivered && requestCounts["/api/sync/poll", default: 0] == 1)
    }
    private static let today = UInt64(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000)
        + UInt64((9 * 3600 + 41 * 60) * 1000)
    static let initialMessages: [ChatMessage] = {
        let recent = [
            ChatMessage(role: "user", content: "Hello Hark", createdAtMs: today - 86_400_000,
                        media: [], clientId: "fixture-user", state: .synced, serverId: "fixture-user", retryText: "Hello Hark"),
            ChatMessage(role: "assistant", content: "欢迎使用 Hark Stack。",
                        createdAtMs: today - 86_399_000, media: [], clientId: nil, state: .synced,
                        serverId: "fixture-welcome", retryText: nil),
            ChatMessage(role: "user", content: "帮我整理今天的计划，先处理重要的事。", createdAtMs: today,
                        media: [], clientId: "fixture-plan", state: .synced, serverId: "fixture-plan", retryText: nil),
            ChatMessage(role: "assistant", content: "可以。先选出今天最重要的三件事，再安排时间。\n每完成一项，就留一点空隙休息。\nKeep it simple, one step at a time.",
                        createdAtMs: today + 1_000, media: [], clientId: nil, state: .synced,
                        serverId: "fixture-assistant", retryText: nil),
        ]
        guard ProcessInfo.processInfo.arguments.contains("--fixture-long-history") else { return recent }
        let history = (0..<24).map { index in
            ChatMessage(role: index.isMultiple(of: 2) ? "user" : "assistant",
                        content: "Earlier message \(index + 1). Keep enough conversation history to fill the transcript.",
                        createdAtMs: today - 86_400_000 - UInt64((24 - index) * 60_000),
                        media: [], clientId: nil, state: .synced,
                        serverId: "fixture-history-\(index)", retryText: nil)
        }
        return history + recent
    }()

    static func makeStore() -> AccountStore {
        // The pending-recovery test terminates the real application between
        // send and completion. Reopen the same real files, never reseed them.
        let fixtureID = recoversPending
            ? ProcessInfo.processInfo.environment["UI_TEST_STORE_ID"].flatMap(UUID.init(uuidString:))?.uuidString
            : nil
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HarkUITests-" + (fixtureID ?? UUID().uuidString), isDirectory: true)
        let store = AccountStore(directory: directory)
        if recoversPending, !store.accounts.isEmpty {
            for account in store.accounts {
                savePacket(id: account.id, packet: AuthService.packetJSON(subject: account.subject, data: rawCookies))
                recoveredPending = account.messages.first { $0.isUser && $0.state == .pending }
            }
            return store
        }
        if ProcessInfo.processInfo.arguments.contains("--fixture-accounts") {
            for index in 0..<((recoversSessionStatus || rotatesSessionStatus || reauthenticatesWithoutQuota || recoversPending) ? 1 : 20) {
                let id = String(format: "00000000-0000-4000-8000-%012d", index)
                var messages = initialMessages
                for i in messages.indices { messages[i].createdAtMs -= UInt64(index * 60_000) }
                var quota = QuotaDetail()
                quota.planLabel = "每日上限"
                quota.planValue = "已使用 25%"
                quota.planUsedPercent = 25
                let title = index == 0 && ProcessInfo.processInfo.arguments.contains("--fixture-long-title")
                    ? "A long account title that must truncate inside the glass"
                    : String(format: "UI 会话 %02d", index + 1)
                var account = Account(id: id, alias: title,
                                      email: "fixture\(index)@example.invalid", subject: "id:ui-fixture-\(index)",
                                      expired: ProcessInfo.processInfo.arguments.contains("--fixture-expired"), quota: quota, messages: messages,
                                      threadUrl: "https://app.hark.com/chat/ui-fixture", approval: nil)
                // Include ordinary, muted and wide unread badges in list evidence.
                if index < 3 {
                    account.unreadCount = [1, 12, 128][index]
                    account.unreadMessageIds = ["fixture-assistant"]
                    account.muted = index == 1
                }
                do {
                    try store.insert(account)
                    savePacket(id: id, packet: AuthService.packetJSON(subject: account.subject, data: rawCookies))
                } catch { preconditionFailure("Cannot create UI fixture: \(error)") }
            }
        }
        return store
    }

    static func savePacket(id: String, packet: String?) {
        lock.lock(); defer { lock.unlock() }
        packets[id] = packet
    }

    static func loadPacket(id: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return packets[id]
    }

    static func browserURL(provider: String, nonce: String) -> URL {
        var components = URLComponents(string: "https://127.0.0.1:8765/oauth/\(provider)")!
        components.queryItems = [URLQueryItem(name: "nonce", value: nonce)]
        return components.url!
    }

    static var holdsEmailSessionProbe: Bool {
        ProcessInfo.processInfo.arguments.contains("--fixture-email-probe-timeout")
    }

    /// Keep the production form and its submit handler. Replace only fetch;
    /// neither credentials nor CAPTCHA requests leave the simulator.
    static let loginScript = """
    (function () {
      var signedIn = false;
      var controlledEmail = \(ProcessInfo.processInfo.arguments.contains("--fixture-email-single-submit") ? "true" : "false");
      var holdSessionProbe = \(holdsEmailSessionProbe ? "true" : "false");
      var originalFetch = window.fetch.bind(window);
      window.fetch = function (input) {
        var path = new URL(String(input), 'https://app.hark.com').pathname;
        var body = null;
        if (path === '/api/auth/sign-in/email') {
          if (controlledEmail) {
            // Only an empty POST reaches the loopback fixture. It holds the
            // response until XCUITest releases it; no entered values leave
            // this WebKit page and no production endpoint is contacted.
            return originalFetch('https://127.0.0.1:8765/email/sign-in', {
              method:'POST', credentials:'omit'
            }).then(function (response) {
              if (response.status === 200) signedIn = true;
              return response;
            });
          }
          signedIn = true; body = {ok:true};
        }
        else if (path === '/api/auth/get-session') {
          if (holdSessionProbe) {
            if (!document.getElementById('ui.email.probe.pending')) {
              var marker = document.createElement('p');
              marker.id = 'ui.email.probe.pending'; marker.textContent = 'Session probe held';
              document.getElementById('msg').appendChild(marker);
            }
            return new Promise(function () {});
          }
          body = signedIn ? {user:{id:'ui-fixture'}} : null;
        }
        else if (path === '/login') { body = ''; }
        else { return Promise.reject(new Error('Unexpected UI fixture request: ' + path)); }
        return Promise.resolve({status:200, text:function () {
          return Promise.resolve(typeof body === 'string' ? body : JSON.stringify(body));
        }});
      };
    })();
    """

    static func response(for request: URLRequest) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        if rotatesSessionStatus {
            guard request.value(forHTTPHeaderField: "Cookie") == "session_token=\(statusToken)" else {
                throw HarkError("UI fixture received a stale status Cookie")
            }
        }
        let value: Any
        switch request.url?.path {
        case "/api/auth/sign-in/social":
            value = ["url": "https://identity.example.invalid/authorize"]
        case "/api/auth/desktop-sign-in/redeem":
            value = ["cookies": try JSONSerialization.jsonObject(with: Data(rawCookies.utf8))]
        case "/api/auth/get-session":
            if recoversSessionStatus, requestCounts["/api/auth/get-session", default: 0] == 1 {
                return Data("<html>Temporary session response</html>".utf8)
            }
            if rotatesSessionStatus {
                statusToken = "ui-renewed-\(requestCounts["/api/auth/get-session", default: 0])"
            }
            let subject = ProcessInfo.processInfo.arguments.contains("--fixture-expired") || recoversSessionStatus || rotatesSessionStatus
                ? "ui-fixture-0" : "ui-fixture"
            value = ["user": ["id": subject, "email": "ui@example.invalid", "name": "UI 测试账号"]]
        case "/api/billing/summary":
            let used: Int
            if rotatesSessionStatus { used = requestCounts["/api/auth/get-session", default: 0] == 1 ? 40 : 60 }
            else if reauthenticatesWithoutQuota { used = 60 }
            else { used = recoversSessionStatus ? 40 : 25 }
            value = ["meters": ["dailyLimit": 100, "dailyUsed": used]]
        case "/api/conversations/main":
            value = ["conversationId": "ui-fixture"]
        case "/api/messages/send":
            var body = request.httpBody
            if body == nil, let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var bytes = Data(), buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    guard count > 0 else { break }
                    bytes.append(contentsOf: buffer.prefix(count))
                }
                body = bytes
            }
            let json = try JSONSerialization.jsonObject(with: body ?? Data()) as? [String: Any]
            guard let text = json?["message"] as? String,
                  let id = json?["responseMessageId"] as? String else { throw URLError(.badServerResponse) }
            if recoversPending {
                // After relaunch, an explicit retry must reuse the exact disk
                // key and payload rather than creating a new outgoing message.
                guard let original = recoveredPending, let key = json?["idempotencyKey"] as? String,
                      key == original.clientId,
                      text == original.retryText else {
                    throw HarkError("UI pending recovery changed original message")
                }
                recoveredKeys.append(key)
                DispatchQueue.main.async { publishPendingRecovery() }
            }
            sent.append(["id": "user-" + id, "role": "user", "content": text])
            sent.append(["id": id, "role": "assistant",
                         "content": holdsGeneration ? "正在整理你的计划…" : "UI reply: " + text,
                         "isStreaming": holdsGeneration, "jobStatus": holdsGeneration ? "running" : "completed"])
            value = ["ok": true]
        case "/api/sync/poll":
            if pendingHasNoUpdates {
                value = ["frames": [["type": "heartbeat"], ["type": "patches", "data": []]]]
                break
            }
            if pendingHasMalformedHistory {
                // HTTP 200 must not turn a dropped history record into proof
                // that an uncertain outgoing message was never delivered.
                value = ["frames": [["type": "snapshot", "data": ["messages": [7]]]]]
                break
            }
            let initial = initialMessages.map {
                ["id": $0.serverId!, "role": $0.role, "content": $0.content,
                 "isStreaming": false, "jobStatus": "completed"] as [String: Any]
            }
            let delivered: [[String: Any]]
            if pendingWasDelivered, let message = recoveredPending {
                delivered = [
                    ["id": "recovered-original-user", "role": "user", "content": message.content],
                    ["id": "recovered-original-reply", "role": "assistant", "content": "UI original already delivered"],
                ]
            } else { delivered = [] }
            value = ["frames": [["type": "snapshot", "data": ["messages": initial + delivered + sent]]]]
        default:
            throw URLError(.unsupportedURL)
        }
        return try JSONSerialization.data(withJSONObject: value)
    }

    static func responseHeaders(for request: URLRequest) -> [String: String] {
        var fields = ["Content-Type": "application/json"]
        if rotatesSessionStatus, request.url?.path == "/api/auth/get-session" {
            lock.lock(); defer { lock.unlock() }
            fields["Set-Cookie"] = "session_token=\(statusToken); Path=/; Secure; HttpOnly"
        }
        return fields
    }

    static func responseStatus(for request: URLRequest) -> Int {
        lock.lock(); defer { lock.unlock() }
        // Identity is valid during reauthentication. The first optional
        // billing request fails; a later explicit refresh returns a new value.
        if reauthenticatesWithoutQuota, request.url?.path == "/api/billing/summary",
           requestCounts["/api/billing/summary", default: 0] == 1 { return 503 }
        return 200
    }
}

final class UIAutomationProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        UIAutomation.recordRequest(request)
        do {
            if UIAutomation.recoversPending, UIAutomation.holdsPendingSend,
               request.url?.path == "/api/messages/send" {
                // Leave the actual ChatService worker waiting until XCUITest
                // terminates the app; the pending record is already on disk.
                return
            }
            if UIAutomation.shouldFailSnapshot(request) {
                let response = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: "HTTP/1.1",
                                               headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("{}".utf8))
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            let data = try UIAutomation.response(for: request)
            let response = HTTPURLResponse(url: request.url!, statusCode: UIAutomation.responseStatus(for: request), httpVersion: "HTTP/1.1",
                                           headerFields: UIAutomation.responseHeaders(for: request))!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
#endif
