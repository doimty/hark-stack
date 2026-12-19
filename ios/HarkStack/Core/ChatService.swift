import Foundation

extension Account {
    var approvalTarget: ApprovalRequest? {
        guard var request = approval else { return nil }
        if request.conversationId == nil {
            request.conversationId = threadUrl.flatMap { ChatProtocol.parseCid(fromThreadUrl: $0) }
        }
        return request
    }

    fileprivate func validateApproval(_ expected: ApprovalRequest) throws {
        guard approvalTarget == expected else { throw HarkError("授权请求已更新，请重新确认") }
    }
}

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
        var resolveApproval = ChatProtocol.resolveApprovalAndResume
    }

    private let dependencies: Dependencies
    private let attachmentDirectory: URL

    init(store: AccountStore = .shared, dependencies: Dependencies = Dependencies(),
         attachmentDirectory: URL = FileManager.default.urls(for: .applicationSupportDirectory,
                                                              in: .userDomainMask)[0]
            .appendingPathComponent("ChatRetryAttachments", isDirectory: true)) {
        self.store = store
        self.dependencies = dependencies
        self.attachmentDirectory = attachmentDirectory
    }

    enum BusyAction: String {
        case send, approval, refresh, login, stop, edit
    }

    private let lock = NSLock()
    private var busy: [String: BusyAction] = [:]
    private var cancellations: [String: () -> Void] = [:]
    /// Only this service owner's current worker can keep a pending message
    /// visibly sending. A restored pending record has uncertain delivery.
    private var activeMessages: [String: String] = [:]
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
    func isSendingMessage(accountId: String, clientId: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return activeMessages[accountId] == clientId
    }

    private func ownPendingMessage(accountId: String, clientId: String) {
        lock.lock(); defer { lock.unlock() }
        activeMessages[accountId] = clientId
    }
    var anyBusy: Bool {
        lock.lock(); defer { lock.unlock() }
        return !busy.isEmpty
    }
    var loginInFlight: Bool {
        lock.lock(); defer { lock.unlock() }
        return busy.values.contains(.login)
    }

    /// A browser login outlives its presentation call. Keep its account slot
    /// until identity verification and credential persistence have settled.
    final class LoginLease {
        private let lock = NSLock()
        private var release: (() -> Void)?

        fileprivate init(_ release: @escaping () -> Void) { self.release = release }

        @discardableResult
        func finish() -> Bool {
            lock.lock()
            let release = self.release
            self.release = nil
            lock.unlock()
            guard let release else { return false }
            release()
            return true
        }

        deinit { finish() }
    }

    func beginLogin(existingId: String?) throws -> LoginLease {
        let id = existingId ?? "@new-login"
        lock.lock()
        guard !busy.values.contains(.login) else {
            lock.unlock()
            throw HarkError("请先完成当前登录")
        }
        guard busy[id] == nil else {
            lock.unlock()
            throw HarkError("请等待当前操作完成")
        }
        busy[id] = .login
        lock.unlock()
        // Revalidate after taking the slot; a previously removed account must
        // never open a browser and later recreate its credential packet.
        do {
            if let existingId { _ = try accountForOperation(existingId) }
        } catch {
            finish(id)
            throw error
        }
        notify(id)
        return LoginLease { self.finish(id) }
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
        if action == .login && busy.values.contains(.login) {
            throw HarkError("请先完成当前登录")
        }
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
        activeMessages[id] = nil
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

    private func checkStopped() throws {
        guard Task.isCancelled else { return }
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
            try checkStopped()
            throw HarkError("没有收到完整回复，请检查网络。消息可能已送达 Hark。")
        }
    }

    private func applyDecideOutcome(accountId: String, expected: ApprovalRequest,
                                    outcome: ProtocolOutcome<ProtocolReply>) throws -> String? {
        func updateApproval(_ update: (inout Account) -> Void) throws {
            try store.update(id: accountId) { account in
                try account.validateApproval(expected)
                update(&account)
            }
        }
        switch outcome {
        case .ok(let reply):
            try updateApproval { a in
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
            try updateApproval { a in
                if !partial.isEmpty {
                    a.messages.append(.assistant(content: partial, serverId: serverId))
                }
                if let url = threadUrl { a.threadUrl = url }
                a.approval = approval
            }
            return notice
        case .staleApproval:
            try updateApproval { a in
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
            try checkStopped()
            throw HarkError("没有收到完整回复，请检查网络。消息可能已送达 Hark。")
        }
    }

    private struct StoredAttachment: Codable {
        let name: String
        let mimeType: String
        let data: Data
    }

    private func attachmentFolder(accountId: String) -> URL? {
        guard let account = UUID(uuidString: accountId) else { return nil }
        return attachmentDirectory.appendingPathComponent(account.uuidString.lowercased(), isDirectory: true)
    }

    private func attachmentURL(accountId: String, clientId: String) -> URL? {
        guard let message = UUID(uuidString: clientId) else { return nil }
        return attachmentFolder(accountId: accountId)?.appendingPathComponent(message.uuidString.lowercased())
    }

    private func saveAttachments(_ files: [UploadAttachment], accountId: String, clientId: String) throws {
        guard let url = attachmentURL(accountId: accountId, clientId: clientId) else {
            throw HarkError("无法保存待发送附件")
        }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let attachments = files.map { StoredAttachment(name: $0.name, mimeType: $0.mimeType, data: $0.data) }
        try PropertyListEncoder().encode(attachments).write(to: url, options: [.atomic, .completeFileProtection])
    }

    private func removeAttachments(accountId: String, clientId: String) {
        if let url = attachmentURL(accountId: accountId, clientId: clientId) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func removeAttachments(accountId: String) {
        if let folder = attachmentFolder(accountId: accountId) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private static func messageLabel(_ text: String, files: [UploadAttachment]) -> String {
        text + files.map { "\n[附件：\($0.name)]" }.joined()
    }

    private static func validate(text: String, files: [UploadAttachment]) throws {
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
    }

    private func sendPending(accountId: String, clientId: String, text: String, files: [UploadAttachment],
                             threadUrl: String?, session: AuthService.Session, sink: HarkAPI.CookieSink,
                             stoppedState: MessageState) async throws -> String? {
        if Task.isCancelled {
            try store.update(id: accountId) { account in
                MessageMerge.setMessageState(&account.messages, clientId: clientId, state: stoppedState)
            }
            throw HarkError("已停止等待，本次发送尚未发出。")
        }
        let outcome = await dependencies.send(session.header, text, files, threadUrl, clientId, sink) {
            [weak self] partial in self?.setStreaming(accountId, partial)
        }
        dependencies.persistCookies(store, accountId, session, sink)
        let notice = try applySendOutcome(accountId: accountId, clientId: clientId, outcome: outcome)
        if !files.isEmpty { removeAttachments(accountId: accountId, clientId: clientId) }
        return notice
    }

    // MARK: operations

    @discardableResult
    func send(accountId: String, text: String, files: [UploadAttachment],
              onPending: @escaping @MainActor (String) -> Void) async throws -> String? {
        try Self.validate(text: text, files: files)
        let requestId = UUID().uuidString.lowercased()
        return try await run(accountId: accountId, action: .send) { [self] in
            let account = try accountForOperation(accountId)
            if account.approval != nil { throw HarkError("请先处理授权请求") }
            let session = try dependencies.loadSession(store, account)
            if Task.isCancelled { throw HarkError("已停止等待，本次发送尚未发出。") }
            if !files.isEmpty { try saveAttachments(files, accountId: accountId, clientId: requestId) }
            ownPendingMessage(accountId: accountId, clientId: requestId)
            do {
                let label = Self.messageLabel(text, files: files)
                try store.update(id: accountId) { account in
                    account.messages.append(.pendingUser(clientId: requestId, content: label, retryText: text))
                }
            } catch {
                if !files.isEmpty { removeAttachments(accountId: accountId, clientId: requestId) }
                throw error
            }
            await onPending(requestId)
            return try await sendPending(accountId: accountId, clientId: requestId, text: text, files: files,
                                         threadUrl: account.threadUrl, session: session, sink: HarkAPI.CookieSink(),
                                         stoppedState: .failed)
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

    func canRetry(accountId: String, message: ChatMessage) -> Bool {
        guard message.isUser, let clientId = message.clientId,
              !isSendingMessage(accountId: accountId, clientId: clientId),
              message.state == .failed || message.state == .unknown || message.state == .pending else { return false }
        if (try? Self.retryPrompt(message)) != nil { return true }
        guard message.media.isEmpty, message.retryText != nil,
              let url = attachmentURL(accountId: accountId, clientId: clientId) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    private func retryPayload(accountId: String, message: ChatMessage) throws -> (String, [UploadAttachment]) {
        if let text = try? Self.retryPrompt(message) { return (text, []) }
        guard let text = message.retryText, message.media.isEmpty, let clientId = message.clientId,
              let url = attachmentURL(accountId: accountId, clientId: clientId),
              let data = try? Data(contentsOf: url),
              let saved = try? PropertyListDecoder().decode([StoredAttachment].self, from: data),
              !saved.isEmpty else { throw HarkError("原附件未保留，请重新选择附件后发送") }
        let files = saved.map { UploadAttachment(name: $0.name, mimeType: $0.mimeType, data: $0.data) }
        try Self.validate(text: text, files: files)
        guard message.content == Self.messageLabel(text, files: files) else { throw HarkError("原附件不匹配") }
        return (text, files)
    }

    private func mergeSnapshot(_ snapshot: ServerSnapshot, accountId: String) throws -> Account {
        try store.update(id: accountId) { account in
            let appended = MessageMerge.mergeServerSnapshot(&account.messages, snapshot: snapshot.messages)
            if let url = snapshot.threadUrl { account.threadUrl = url }
            account.unreadMessageIds.formUnion(account.messages.suffix(appended).compactMap(\.serverId))
            account.unreadCount = account.unreadMessageIds.count
        }
    }

    func retry(accountId: String, clientId: String) async throws -> String? {
        return try await run(accountId: accountId, action: .send) { [self] in
            let account = try accountForOperation(accountId)
            if account.approval != nil { throw HarkError("请先处理授权请求") }
            let message = try MessageMerge.findRetryable(account.messages, clientId: clientId)
            let (text, files) = try retryPayload(accountId: accountId, message: message)
            let session = try dependencies.loadSession(store, account)
            try checkStopped()
            let sink = HarkAPI.CookieSink()
            if message.state == .unknown || message.state == .pending {
                // Check server snapshot first; only resend if no trace.
                let known = Set(account.messages.compactMap(\.serverId))
                let outcome = await dependencies.snapshot(session.header, account.threadUrl, known, sink)
                dependencies.persistCookies(store, accountId, session, sink)
                // A stopped preflight must not fall through to a new send.
                try checkStopped()
                switch outcome {
                case .ok(let snapshot):
                    // Positive evidence can confirm delivery even when the poll
                    // returned only patches. Absence requires a valid full history.
                    var preview = account.messages
                    MessageMerge.mergeServerSnapshot(&preview, snapshot: snapshot.messages)
                    let confirmedInSnapshot = preview.contains {
                        $0.clientId == clientId && $0.state == .synced
                    }
                    guard confirmedInSnapshot || snapshot.hasCompleteMessageHistory else {
                        throw HarkError("尚未取得可核对的完整对话记录，请稍后同步再试。本次没有重新发送。")
                    }
                    let merged = try mergeSnapshot(snapshot, accountId: accountId)
                    let synced = merged.messages.contains {
                        $0.clientId == clientId && $0.state == .synced
                    }
                    if synced {
                        if !files.isEmpty { removeAttachments(accountId: accountId, clientId: clientId) }
                        return snapshot.notice
                    }
                case .needsAuth:
                    try? store.update(id: accountId) { $0.expired = true }
                    throw HarkError("请重新登录 Hark")
                default:
                    // A local pending record can survive process termination or
                    // a failed final save after the request reached the server.
                    // No snapshot is not evidence that the message was absent.
                    throw HarkError("暂时无法确认这条消息是否已送达，请先同步或稍后重试。本次没有重新发送。")
                }
            }
            try checkStopped()
            ownPendingMessage(accountId: accountId, clientId: clientId)
            let fresh = try store.update(id: accountId) { account in
                if account.approval != nil { throw HarkError("请先处理授权请求") }
                let current = try MessageMerge.findRetryable(account.messages, clientId: clientId)
                guard current == message else { throw HarkError("消息已更新，请重新确认") }
                MessageMerge.setMessageState(&account.messages, clientId: clientId, state: .pending)
            }
            return try await sendPending(accountId: accountId, clientId: clientId, text: text, files: files,
                                         threadUrl: fresh.threadUrl, session: session, sink: sink,
                                         stoppedState: message.state == .failed ? .failed : .unknown)
        }
    }

    @discardableResult
    func decideApproval(accountId: String, expected: ApprovalRequest, index: Int) async throws -> String? {
        return try await run(accountId: accountId, action: .approval) { [self] in
            let account = try accountForOperation(accountId)
            try account.validateApproval(expected)
            guard !expected.approvalId.isEmpty, expected.options.indices.contains(index) else {
                throw HarkError("选项已过期")
            }
            guard let cid = expected.conversationId, !cid.isEmpty else {
                throw HarkError("未找到授权对应的对话")
            }
            let session = try dependencies.loadSession(store, account)
            try accountForOperation(accountId).validateApproval(expected)
            try checkStopped()
            let sink = HarkAPI.CookieSink()
            let outcome = await dependencies.resolveApproval(
                session.header, cid, expected.dispatchId ?? "", expected.approvalId,
                expected.options[index].decision,
                { [weak self] partial in self?.setStreaming(accountId, partial) }, sink)
            dependencies.persistCookies(store, accountId, session, sink)
            return try applyDecideOutcome(accountId: accountId, expected: expected, outcome: outcome)
        }
    }

    /// Local abandon only: no confirmed server abort endpoint exists.
    func abandonApproval(accountId: String, expected: ApprovalRequest? = nil) throws {
        try editAccount(accountId) {
            try store.update(id: accountId) { account in
                if let expected { try account.validateApproval(expected) }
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
            removeAttachments(accountId: accountId, clientId: clientId)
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
            removeAttachments(accountId: accountId)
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
                account.unreadMessageIds.removeAll()
                account.unreadCount = 0
            }
            removeAttachments(accountId: accountId)
        }
    }

    @discardableResult
    func sync(accountId: String) async throws -> String? {
        return try await run(accountId: accountId, action: .refresh) { [self] in
            let account = try accountForOperation(accountId)
            let session = try dependencies.loadSession(store, account)
            try checkStopped()
            let sink = HarkAPI.CookieSink()
            let known = Set(account.messages.compactMap(\.serverId))
            let outcome = await dependencies.snapshot(session.header, account.threadUrl, known, sink)
            dependencies.persistCookies(store, accountId, session, sink)
            try checkStopped()
            switch outcome {
            case .ok(let snapshot):
                _ = try mergeSnapshot(snapshot, accountId: accountId)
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
