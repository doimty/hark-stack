import Foundation

/// Port of commands.rs turn logic: send / retry / decide / abandon / sync,
/// with per-account busy state, streaming progress, and cancellation.
final class ChatService {
    static let shared = ChatService()
    private let store: AccountStore

    struct Dependencies {
        var loadSession: (AccountStore, Account) throws -> AuthService.Session = {
            try AuthService.loadSession(store: $0, account: $1)
        }
        var persistCookies: (AccountStore, String, AuthService.Session, HarkAPI.CookieSink) -> Void = {
            AuthService.persistCookies(store: $0, accountId: $1, session: $2, sink: $3)
        }
        var snapshot: (String, String?, Set<String>, HarkAPI.CookieSink) async -> ProtocolOutcome<ServerSnapshot> = {
            await ChatProtocol.fetchChatSnapshot(cookieHeader: $0, boundThreadUrl: $1,
                                                  timezone: TimeZone.current.identifier,
                                                  knownServerIds: $2, sink: $3)
        }
        var send: (String, String, [UploadAttachment], String?, String, HarkAPI.CookieSink,
                   @escaping (String) -> Void) async -> ProtocolOutcome<ProtocolReply> = {
            await ChatProtocol.sendAndPollReply(cookieHeader: $0, timezone: TimeZone.current.identifier,
                                                prompt: $1, attachments: $2, boundThreadUrl: $3,
                                                progress: $6, idempotencyKey: $4, sink: $5)
        }
    }

    private let dependencies: Dependencies

    init(store: AccountStore = .shared, dependencies: Dependencies = Dependencies()) {
        self.store = store
        self.dependencies = dependencies
    }

    enum BusyAction: String {
        case send, approval, refresh, login, stop, edit
    }

    private let lock = NSLock()
    private var busy: [String: BusyAction] = [:]
    private var cancellations: [String: () -> Void] = [:]
    /// Streaming partial text per account (typing bubble content).
    private var partials: [String: String] = [:]
    var streamingText: [String: String] {
        lock.lock(); defer { lock.unlock() }
        return partials
    }

    static let busyChangedNotification = Notification.Name("HarkBusyChanged")

    func busyAction(accountId: String) -> BusyAction? {
        lock.lock(); defer { lock.unlock() }
        return busy[accountId]
    }
    var anyBusy: Bool {
        lock.lock(); defer { lock.unlock() }
        return !busy.isEmpty
    }
    var loginInFlight: Bool {
        lock.lock(); defer { lock.unlock() }
        return busy.values.contains(.login)
    }

    private func notify(_ accountId: String) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.busyChangedNotification, object: self,
                                            userInfo: ["accountId": accountId])
        }
    }

    private func setStreaming(_ accountId: String, _ text: String) {
        lock.lock()
        partials[accountId] = text
        lock.unlock()
        notify(accountId)
    }

    func cancel(accountId: String) {
        lock.lock()
        let cancelWork = cancellations[accountId]
        lock.unlock()
        cancelWork?()
    }

    // Publish the busy state and the actual worker's cancellation together.
    private func start<T>(_ id: String, _ action: BusyAction,
                          _ work: @escaping () async throws -> T) throws -> Task<T, Error> {
        lock.lock(); defer { lock.unlock() }
        guard busy[id] == nil else { throw HarkError("请等待当前操作完成") }
        let worker = Task<T, Error> {
            try Task.checkCancellation()
            return try await work()
        }
        busy[id] = action
        cancellations[id] = { worker.cancel() }
        return worker
    }

    /// Reserve the same account slot used by async workers. A separate
    /// busy check followed by a store write can race with a new worker.
    private func editAccount(_ id: String, _ work: () throws -> Void) throws {
        lock.lock()
        guard busy[id] == nil else {
            lock.unlock()
            throw HarkError("请等待当前操作完成")
        }
        busy[id] = .edit
        lock.unlock()
        defer { finish(id) }
        notify(id)
        return try work()
    }

    private func finish(_ id: String) {
        lock.lock()
        busy[id] = nil
        cancellations[id] = nil
        partials[id] = nil
        lock.unlock()
        notify(id)
    }

    func run<T>(accountId: String, action: BusyAction,
                _ work: @escaping () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        let worker = try start(accountId, action, work)
        defer { finish(accountId) }
        notify(accountId)
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private func accountForOperation(_ id: String) throws -> Account {
        guard let account = store.account(id: id) else {
            throw HarkError("账号不存在或为只读记录")
        }
        return account
    }

    private func checkStopped(accountId: String, clientId: String? = nil) throws {
        guard Task.isCancelled else { return }
        if let clientId {
            _ = try? store.update(id: accountId) { account in
                MessageMerge.setMessageState(&account.messages, clientId: clientId, state: .unknown)
            }
        }
        throw HarkError("已停止等待。消息可能已送达 Hark，请勿重复发送。")
    }

    private func markUserServerId(_ messages: inout [ChatMessage], clientId: String,
                                  serverId: String?) {
        guard let serverId else { return }
        for i in messages.indices where messages[i].clientId == clientId {
            messages[i].serverId = serverId
        }
    }

    private func applySendOutcome(accountId: String, clientId: String,
                                  outcome: ProtocolOutcome<ProtocolReply>) throws -> String? {
        switch outcome {
        case .ok(let reply):
            try store.update(id: accountId) { a in
                MessageMerge.setMessageState(&a.messages, clientId: clientId, state: .synced)
                markUserServerId(&a.messages, clientId: clientId, serverId: reply.userServerId)
                if !reply.text.isEmpty || !reply.media.isEmpty {
                    a.messages.append(.assistant(content: reply.text, media: reply.media,
                                                 serverId: reply.serverId))
                }
                if let url = reply.threadUrl { a.threadUrl = url }
                a.approval = nil
            }
            return reply.notice
        case .needsApproval(let partial, let threadUrl, let approval, let serverId, let userServerId, let notice):
            try store.update(id: accountId) { a in
                MessageMerge.setMessageState(&a.messages, clientId: clientId, state: .sent)
                markUserServerId(&a.messages, clientId: clientId, serverId: userServerId)
                if !partial.isEmpty {
                    a.messages.append(.assistant(content: partial, serverId: serverId))
                }
                if let url = threadUrl { a.threadUrl = url }
                a.approval = approval
            }
            return notice
        case .needsAuth:
            try? store.update(id: accountId) { a in
                a.expired = true
                MessageMerge.setMessageState(&a.messages, clientId: clientId, state: .failed)
            }
            throw HarkError("请重新登录 Hark")
        case .failed(let msg):
            try? store.update(id: accountId) { a in
                MessageMerge.setMessageState(&a.messages, clientId: clientId, state: .failed)
            }
            throw HarkError(msg)
        case .staleApproval, .unavailable:
            try? store.update(id: accountId) { a in
                MessageMerge.setMessageState(&a.messages, clientId: clientId, state: .unknown)
            }
            throw HarkError("没有收到完整回复，请检查网络。消息可能已送达 Hark。")
        }
    }

    private func applyDecideOutcome(accountId: String,
                                    outcome: ProtocolOutcome<ProtocolReply>) throws -> String? {
        switch outcome {
        case .ok(let reply):
            try store.update(id: accountId) { a in
                if !reply.text.isEmpty || !reply.media.isEmpty {
                    a.messages.append(.assistant(content: reply.text, media: reply.media,
                                                 serverId: reply.serverId))
                }
                MessageMerge.transitionUserState(&a.messages, from: .sent, to: .synced)
                if let url = reply.threadUrl { a.threadUrl = url }
                a.approval = nil
            }
            return reply.notice
        case .needsApproval(let partial, let threadUrl, let approval, let serverId, _, let notice):
            try store.update(id: accountId) { a in
                if !partial.isEmpty {
                    a.messages.append(.assistant(content: partial, serverId: serverId))
                }
                if let url = threadUrl { a.threadUrl = url }
                a.approval = approval
            }
            return notice
        case .staleApproval:
            try? store.update(id: accountId) { a in
                a.approval = nil
                MessageMerge.transitionUserState(&a.messages, from: .sent, to: .unknown)
            }
            throw HarkError("授权已过期或已在其他设备处理，请同步或重新发送")
        case .needsAuth:
            try? store.update(id: accountId) { $0.expired = true }
            throw HarkError("请重新登录 Hark")
        case .failed(let msg):
            throw HarkError(msg)
        case .unavailable:
            throw HarkError("没有收到完整回复，请检查网络。消息可能已送达 Hark。")
        }
    }

    // MARK: operations

    @discardableResult
    func send(accountId: String, text: String, files: [UploadAttachment],
              onPending: @escaping @MainActor (String) -> Void) async throws -> String? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty {
            throw HarkError("消息不能为空")
        }
        if text.utf8.count > 256 * 1024 || files.count > 3 {
            throw HarkError("消息过长或附件超过 3 个")
        }
        let totalBytes = files.reduce(0) { $0 + $1.data.count }
        if totalBytes > 20 * 1024 * 1024 || files.contains(where: { $0.data.isEmpty }) {
            throw HarkError("附件无效或总量超过 20 MB")
        }
        let requestId = UUID().uuidString.lowercased()
        return try await run(accountId: accountId, action: .send) { [self] in
            let account = try accountForOperation(accountId)
            if account.approval != nil { throw HarkError("请先处理授权请求") }
            let session = try dependencies.loadSession(store, account)
            try checkStopped(accountId: accountId)
            var label = text
            for file in files { label += "\n[附件：\(file.name)]" }
            try store.update(id: accountId) { a in
                a.messages.append(.pendingUser(clientId: requestId, content: label, retryText: text))
            }
            await onPending(requestId)
            try checkStopped(accountId: accountId, clientId: requestId)
            let sink = HarkAPI.CookieSink()
            let outcome = await dependencies.send(session.header, text, files, account.threadUrl, requestId, sink) {
                [weak self] partial in self?.setStreaming(accountId, partial)
            }
            dependencies.persistCookies(store, accountId, session, sink)
            try checkStopped(accountId: accountId, clientId: requestId)
            return try applySendOutcome(accountId: accountId, clientId: requestId, outcome: outcome)
        }
    }

    @discardableResult
    static func retryPrompt(_ message: ChatMessage) throws -> String {
        let text = message.retryText ?? MessageMerge.stripAttachmentLabels(message.content)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              message.media.isEmpty, message.content == text else {
            throw HarkError("原附件未保留，请重新选择附件后发送")
        }
        return text
    }

    func retry(accountId: String, clientId: String) async throws -> String? {
        return try await run(accountId: accountId, action: .send) { [self] in
            let account = try accountForOperation(accountId)
            if account.approval != nil { throw HarkError("请先处理授权请求") }
            let message = try MessageMerge.findRetryable(account.messages, clientId: clientId)
            _ = try Self.retryPrompt(message)
            let session = try dependencies.loadSession(store, account)
            try checkStopped(accountId: accountId)
            let sink = HarkAPI.CookieSink()
            if message.state == .unknown {
                // Check server snapshot first; only resend if no trace.
                let known = Set(account.messages.compactMap(\.serverId))
                let outcome = await dependencies.snapshot(session.header, account.threadUrl, known, sink)
                dependencies.persistCookies(store, accountId, session, sink)
                // A stopped preflight must not fall through to a new send.
                try checkStopped(accountId: accountId)
                switch outcome {
                case .ok(let snapshot):
                    try store.update(id: accountId) { a in
                        MessageMerge.mergeServerSnapshot(&a.messages, snapshot: snapshot.messages)
                        if let url = snapshot.threadUrl { a.threadUrl = url }
                    }
                    let synced = store.account(id: accountId)?.messages.contains {
                        $0.clientId == clientId && $0.state == .synced
                    } ?? false
                    if synced { return snapshot.notice }
                case .needsAuth:
                    try? store.update(id: accountId) { $0.expired = true }
                    throw HarkError("请重新登录 Hark")
                default:
                    break // Reuse the key; server-side deduplication is still an assumption.
                }
            }
            try checkStopped(accountId: accountId)
            var text = ""
            let fresh = try store.update(id: accountId) { account in
                if account.approval != nil { throw HarkError("请先处理授权请求") }
                let current = try MessageMerge.findRetryable(account.messages, clientId: clientId)
                text = try Self.retryPrompt(current)
                MessageMerge.setMessageState(&account.messages, clientId: clientId, state: .pending)
            }
            try checkStopped(accountId: accountId, clientId: clientId)
            let outcome = await dependencies.send(session.header, text, [], fresh.threadUrl, clientId, sink) {
                [weak self] partial in self?.setStreaming(accountId, partial)
            }
            dependencies.persistCookies(store, accountId, session, sink)
            try checkStopped(accountId: accountId, clientId: clientId)
            return try applySendOutcome(accountId: accountId, clientId: clientId, outcome: outcome)
        }
    }

    @discardableResult
    func decideApproval(accountId: String, index: Int) async throws -> String? {
        return try await run(accountId: accountId, action: .approval) { [self] in
            let account = try accountForOperation(accountId)
            guard let approval = account.approval else { throw HarkError("没有待确认的授权") }
            guard approval.options.indices.contains(index) else { throw HarkError("选项已过期") }
            let decision = approval.options[index].decision
            guard let cid = approval.conversationId
                ?? account.threadUrl.flatMap({ ChatProtocol.parseCid(fromThreadUrl: $0) }) else {
                throw HarkError("未找到授权对应的对话")
            }
            let session = try dependencies.loadSession(store, account)
            try checkStopped(accountId: accountId)
            let sink = HarkAPI.CookieSink()
            let outcome = await ChatProtocol.resolveApprovalAndResume(
                cookieHeader: session.header, conversationId: cid,
                dispatchId: approval.dispatchId ?? "", requestId: approval.approvalId,
                decisionValue: decision,
                progress: { [weak self] partial in self?.setStreaming(accountId, partial) },
                sink: sink)
            dependencies.persistCookies(store, accountId, session, sink)
            try checkStopped(accountId: accountId)
            return try applyDecideOutcome(accountId: accountId, outcome: outcome)
        }
    }

    /// Local abandon only: no confirmed server abort endpoint exists.
    func abandonApproval(accountId: String) throws {
        try editAccount(accountId) {
            try store.update(id: accountId) { account in
                guard account.approval != nil else { throw HarkError("没有待确认的授权") }
                account.approval = nil
                MessageMerge.transitionUserState(&account.messages, from: .sent, to: .unknown)
            }
        }
    }

    func discardMessage(accountId: String, clientId: String) throws {
        try editAccount(accountId) {
            try store.update(id: accountId) { account in
                try MessageMerge.discardMessage(&account.messages, clientId: clientId)
            }
        }
    }

    func renameAccount(accountId: String, alias: String) throws {
        let name = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...48).contains(name.count) else { throw HarkError("请输入 1 至 48 个字符") }
        try editAccount(accountId) {
            try store.update(id: accountId) { $0.alias = name }
        }
    }

    enum RemovalResult: Equatable {
        case removed, cleanupPending
    }

    /// Retire durably before touching credentials. Once retired, cleanup
    /// failures leave the deletion marker for the existing launch retry.
    func removeAccount(accountId: String, cleanup: (String) throws -> Void) throws -> RemovalResult {
        var result = RemovalResult.removed
        try editAccount(accountId) {
            try store.retire(id: accountId)
            do {
                try cleanup(accountId)
                try store.forget(id: accountId)
            } catch {
                result = .cleanupPending
            }
        }
        return result
    }

    func clearChat(accountId: String) throws {
        try editAccount(accountId) {
            try store.update(id: accountId) { account in
                account.messages = []
                account.approval = nil
                account.threadUrl = nil
                account.unreadCount = 0
            }
        }
    }

    @discardableResult
    func sync(accountId: String) async throws -> String? {
        return try await run(accountId: accountId, action: .refresh) { [self] in
            let account = try accountForOperation(accountId)
            let session = try dependencies.loadSession(store, account)
            try checkStopped(accountId: accountId)
            let sink = HarkAPI.CookieSink()
            let known = Set(account.messages.compactMap(\.serverId))
            let outcome = await dependencies.snapshot(session.header, account.threadUrl, known, sink)
            dependencies.persistCookies(store, accountId, session, sink)
            try checkStopped(accountId: accountId)
            switch outcome {
            case .ok(let snapshot):
                var appended = 0
                try store.update(id: accountId) { a in
                    appended = MessageMerge.mergeServerSnapshot(&a.messages, snapshot: snapshot.messages)
                    if let url = snapshot.threadUrl { a.threadUrl = url }
                    if appended > 0 { a.unreadCount += appended }
                }
                return snapshot.notice
            case .needsAuth:
                try? store.update(id: accountId) { $0.expired = true }
                throw HarkError("请重新登录 Hark")
            case .unavailable(let m), .failed(let m), .staleApproval(let m):
                throw HarkError(m)
            case .needsApproval:
                throw HarkError("同步失败，请稍后重试")
            }
        }
    }

    @discardableResult
    func refreshQuota(accountId: String) async throws -> Account {
        return try await run(accountId: accountId, action: .refresh) { [self] in
            try await AuthService.refreshQuota(store: store, accountId: accountId)
        }
    }
}
