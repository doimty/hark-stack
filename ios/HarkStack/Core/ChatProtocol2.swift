import Foundation

extension ChatProtocol {

    static func pollQuery(cid: String, managerId: String) -> [(String, String)] {
        [("conversationId", cid), ("manager", managerId), ("v", "2"),
         ("mode", "in_tab"), ("dial", "initial"), ("first", "1")]
    }

    static func applyPollFrames(_ json: [String: Any], cid: String, ignored: Set<String>,
                                messages: inout [String: HarkMsgState]) {
        guard let frames = JSONValue.array(json["frames"]) else { return }
        for fr in frames {
            if let raw = fr as? String {
                FrameEngine.applyRawFrame(raw, cid: cid, ignored: ignored, messages: &messages)
            } else if let obj = fr as? [String: Any] {
                FrameEngine.applyFrame(obj, cid: cid, ignored: ignored, messages: &messages)
            }
        }
    }

    static func prePollSnapshot(api: HarkAPI, cookieHeader: String, cid: String,
                                managerId: String, ignored: Set<String>,
                                sink: HarkAPI.CookieSink?) async -> [String: HarkMsgState] {
        var messages: [String: HarkMsgState] = [:]
        if let resp = try? await api.request(
            method: "GET", url: HarkAPI.url("/sync/poll", query: pollQuery(cid: cid, managerId: managerId)),
            headers: HarkAPI.authHeaders(cookieHeader: cookieHeader), sink: sink),
           resp.isSuccess, let json = resp.json {
            applyPollFrames(json, cid: cid, ignored: ignored, messages: &messages)
        }
        return messages
    }

    static func pollReply(api: HarkAPI, cookieHeader: String, cid: String, managerId: String,
                          beforeIds: Set<String>, messages initial: [String: HarkMsgState],
                          ignored: Set<String>, preTexts: [String: String]?,
                          progress: ((String) -> Void)?,
                          sink: HarkAPI.CookieSink?, prompt: String?) async -> ProtocolOutcome<ProtocolReply> {
        var messages = initial
        var lastEmitted = ""
        var sawChange = preTexts == nil
        let startedAt = Date()
        let hardDeadline = startedAt.addingTimeInterval(240)
        var idleDeadline = startedAt.addingTimeInterval(90)
        var transientAttempt: UInt32 = 0
        var consecutiveClientErrors: UInt32 = 0

        while Date() < idleDeadline && Date() < hardDeadline {
            if Task.isCancelled { return .unavailable("已停止") }
            var sleepFor: TimeInterval?
            do {
                let resp = try await api.request(
                    method: "GET",
                    url: HarkAPI.url("/sync/poll", query: pollQuery(cid: cid, managerId: managerId)),
                    headers: HarkAPI.authHeaders(cookieHeader: cookieHeader), sink: sink)
                let nowSecs = Int64(Date().timeIntervalSince1970)
                switch classifyPollStatus(resp.status,
                                          retryAfter: resp.headers.value(forHTTPHeaderField: "Retry-After"),
                                          nowSecs: nowSecs) {
                case .needsAuth:
                    return .needsAuth("Hark 登录已过期")
                case .healthy:
                    transientAttempt = 0
                    consecutiveClientErrors = 0
                    if let json = resp.json {
                        applyPollFrames(json, cid: cid, ignored: ignored, messages: &messages)
                    }
                case .rateLimited(let secs):
                    sleepFor = rateLimitDelay(retryAfter: secs, attempt: transientAttempt,
                                              jitterMs: UInt64.random(in: 0...250))
                    transientAttempt += 1
                case .transient:
                    sleepFor = pollBackoff(attempt: transientAttempt,
                                           jitterMs: UInt64.random(in: 0...250))
                    transientAttempt += 1
                case .clientError:
                    consecutiveClientErrors += 1
                    if consecutiveClientErrors >= 3 {
                        return .unavailable("Hark 同步接口返回 HTTP \(resp.status)")
                    }
                    sleepFor = pollBackoff(attempt: transientAttempt,
                                           jitterMs: UInt64.random(in: 0...250))
                    transientAttempt += 1
                }
            } catch {
                if Task.isCancelled { return .unavailable("已停止") }
                sleepFor = pollBackoff(attempt: transientAttempt,
                                       jitterMs: UInt64.random(in: 0...250))
                transientAttempt += 1
            }

            let allowUnchanged = Date().timeIntervalSince(startedAt) >= 15
            if let decision = evaluatePollState(messages: messages, beforeIds: beforeIds,
                                                lastEmitted: &lastEmitted, progress: progress,
                                                idleDeadline: &idleDeadline,
                                                hardDeadline: hardDeadline,
                                                resumePreTexts: preTexts,
                                                sawChange: &sawChange,
                                                allowUnchanged: allowUnchanged) {
                switch decision {
                case .needsApproval(let partial, let approval, let serverId):
                    return .needsApproval(partialText: partial,
                                          threadUrl: "https://app.hark.com/chat/\(cid)",
                                          approval: approval, serverId: serverId,
                                          userServerId: findUserServerId(messages: messages,
                                                                         beforeIds: beforeIds,
                                                                         prompt: prompt),
                                          notice: nil)
                case .error(let msg):
                    return .unavailable(msg)
                case .complete(let text, let mediaItems, let serverId):
                    let media = await resolveMediaItems(api: api, cookieHeader: cookieHeader,
                                                        items: mediaItems, sink: sink)
                    return .ok(ProtocolReply(
                        text: text, media: media,
                        threadUrl: "https://app.hark.com/chat/\(cid)",
                        serverId: serverId,
                        userServerId: findUserServerId(messages: messages,
                                                       beforeIds: beforeIds, prompt: prompt),
                        notice: nil))
                }
            }

            let delay = sleepFor ?? (lastEmitted.isEmpty ? 0.45 : 0.30)
            let remaining = hardDeadline.timeIntervalSinceNow
            let nap = min(delay, max(0, remaining))
            try? await Task.sleep(nanoseconds: UInt64(nap * 1_000_000_000))
        }
        return .unavailable("Hark 协议拉取回复超时，请稍后查看")
    }

    // MARK: send

    static func sendAndPollReply(cookieHeader: String, timezone: String?, prompt: String,
                                 attachments: [UploadAttachment], boundThreadUrl: String?,
                                 progress: ((String) -> Void)?, idempotencyKey: String,
                                 sink: HarkAPI.CookieSink?) async -> ProtocolOutcome<ProtocolReply> {
        if cookieHeader.trimmingCharacters(in: .whitespaces).isEmpty {
            return .needsAuth("缺少 Hark 登录 Cookie")
        }
        let api = HarkAPI(timeout: 60)
        let tz = (timezone?.trimmingCharacters(in: .whitespaces).isEmpty == false)
            ? timezone! : "Asia/Shanghai"
        let boundCid = boundThreadUrl.flatMap { parseCid(fromThreadUrl: $0) }
        var notice: String?
        var cid: String
        if let boundCid {
            cid = boundCid
        } else {
            switch await fetchMainConversation(api: api, cookieHeader: cookieHeader, tz: tz, sink: sink) {
            case .ok(let c): cid = c
            case .needsAuth(let m): return .needsAuth(m)
            case .unavailable(let m), .failed(let m): return .failed(m)
            default: return .failed("Hark 主会话不可用")
            }
        }
        let ignored = Set<String>()
        let managerId = UUID().uuidString.lowercased()
        var messages = await prePollSnapshot(api: api, cookieHeader: cookieHeader, cid: cid,
                                             managerId: managerId, ignored: ignored, sink: sink)
        var beforeIds = Set(messages.keys)
        var usedBound = boundCid != nil
        var responseMessageId = UUID().uuidString.lowercased()

        for attempt in 0..<2 {
            if attempt > 0 {
                switch await fetchMainConversation(api: api, cookieHeader: cookieHeader, tz: tz, sink: sink) {
                case .ok(let c): cid = c
                case .needsAuth(let m): return .needsAuth(m)
                case .unavailable(let m), .failed(let m): return .failed(m)
                default: return .failed("Hark 主会话不可用")
                }
                usedBound = false
                responseMessageId = UUID().uuidString.lowercased()
                notice = "原对话已失效，已切换到主对话"
                messages = await prePollSnapshot(api: api, cookieHeader: cookieHeader, cid: cid,
                                                 managerId: managerId, ignored: ignored, sink: sink)
                beforeIds = Set(messages.keys)
            }

            var uploaded: [[String: Any]] = []
            if Task.isCancelled { return .unavailable("已停止") }
            if !attachments.isEmpty {
                do {
                    uploaded = try await uploadAttachments(api: api, cookieHeader: cookieHeader,
                                                           cid: cid, attachments: attachments, sink: sink)
                } catch let e as HarkError {
                    if e.message.hasPrefix("NEEDS_AUTH:") {
                        return .needsAuth(String(e.message.dropFirst("NEEDS_AUTH:".count)))
                    }
                    return .failed(e.message)
                } catch {
                    return .failed(HarkAPI.describe(error))
                }
            }

            var body: [String: Any] = [
                "timezone": tz,
                "conversationId": cid,
                "message": prompt,
                "idempotencyKey": idempotencyKey,
                "responseMessageId": responseMessageId,
            ]
            if !uploaded.isEmpty { body["attachments"] = uploaded }

            let sendResp: HarkAPI.Response
            if Task.isCancelled { return .unavailable("已停止") }
            do {
                sendResp = try await api.request(
                    method: "POST", url: HarkAPI.url("/messages/send", query: [("cid", cid)]),
                    headers: HarkAPI.authHeaders(cookieHeader: cookieHeader),
                    jsonBody: body, sink: sink)
            } catch {
                return .unavailable("Hark 发送请求失败：\(HarkAPI.describe(error))")
            }
            if sendResp.status == 401 || sendResp.status == 403 {
                return .needsAuth("Hark 登录已过期")
            }
            if sendResp.isSuccess { break }
            let snip = String(sendResp.text.prefix(180))
            let sendErr = snip.isEmpty ? "Hark 发送返回 HTTP \(sendResp.status)"
                : "Hark 发送返回 HTTP \(sendResp.status): \(snip)"
            if usedBound && sendResp.status == 404 && attempt == 0 { continue }
            if (400..<500).contains(sendResp.status) { return .failed(sendErr) }
            return .unavailable(sendErr)
        }

        let outcome = await pollReply(api: api, cookieHeader: cookieHeader, cid: cid,
                                      managerId: managerId, beforeIds: beforeIds,
                                      messages: messages, ignored: ignored, preTexts: nil,
                                      progress: progress, sink: sink, prompt: prompt)
        switch outcome {
        case .ok(var reply):
            reply.notice = notice
            return .ok(reply)
        case .needsApproval(let partial, let threadUrl, let approval, let serverId, let userServerId, _):
            return .needsApproval(partialText: partial, threadUrl: threadUrl, approval: approval,
                                  serverId: serverId, userServerId: userServerId, notice: notice)
        default:
            return outcome
        }
    }

    // MARK: approval resolve

    static func resolveApprovalAndResume(cookieHeader: String, conversationId: String,
                                         dispatchId: String, requestId: String,
                                         decisionValue: String,
                                         progress: ((String) -> Void)?,
                                         sink: HarkAPI.CookieSink?) async -> ProtocolOutcome<ProtocolReply> {
        if cookieHeader.trimmingCharacters(in: .whitespaces).isEmpty {
            return .needsAuth("缺少 Hark 登录 Cookie")
        }
        let cid = conversationId.trimmingCharacters(in: .whitespaces)
        if cid.isEmpty {
            return .unavailable("Hark 审批缺少会话 ID，请切回网页端处理")
        }
        let api = HarkAPI(timeout: 35)
        var ignored = Set<String>()
        if !requestId.trimmingCharacters(in: .whitespaces).isEmpty {
            ignored.insert(requestId.trimmingCharacters(in: .whitespaces))
        }
        var messages: [String: HarkMsgState] = [:]
        var beforeIds = Set<String>()
        var preTexts: [String: String] = [:]
        var latestAssistantId: String?
        let managerId = UUID().uuidString.lowercased()

        if let preResp = try? await api.request(
            method: "GET", url: HarkAPI.url("/sync/poll", query: pollQuery(cid: cid, managerId: managerId)),
            headers: HarkAPI.authHeaders(cookieHeader: cookieHeader), sink: sink),
           preResp.isSuccess, let preJson = preResp.json {
            applyPollFrames(preJson, cid: cid, ignored: ignored, messages: &messages)
            // Track latest assistant id from frame order (snapshot reversed /
            // patches forward), mirroring the reference.
            if let frames = JSONValue.array(preJson["frames"]) {
                for fr in frames {
                    let val: [String: Any]?
                    if let raw = fr as? String,
                       let data = raw.data(using: .utf8) {
                        val = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                    } else {
                        val = fr as? [String: Any]
                    }
                    guard let v = val else { continue }
                    let kind = JSONValue.string(v["type"]) ?? ""
                    if kind == "snapshot" {
                        let data = JSONValue.dict(v["data"]) ?? v
                        if let arr = JSONValue.array(data["messages"]) {
                            for item in arr.reversed() {
                                guard let item = JSONValue.dict(item) else { continue }
                                if JSONValue.string(item["role"]) == "assistant",
                                   let id = JSONValue.string(item["id"]) {
                                    latestAssistantId = id
                                    break
                                }
                            }
                        }
                    } else if kind == "patches" {
                        let patches = JSONValue.array(v["data"]) ?? JSONValue.array(v["patches"])
                        for pAny in patches ?? [] {
                            guard let p = JSONValue.dict(pAny) else { continue }
                            let mv = JSONValue.dict(p["value"]) ?? JSONValue.dict(p["message"])
                            if let mv, JSONValue.string(mv["role"]) == "assistant" {
                                if let id = JSONValue.string(p["id"])
                                    ?? JSONValue.string(p["messageId"])
                                    ?? JSONValue.string(mv["id"]) {
                                    latestAssistantId = id
                                }
                            }
                        }
                    }
                }
            }
            for (id, m) in messages {
                if m.role.lowercased() == "assistant" { preTexts[id] = m.content }
                let low = m.jobStatus.lowercased()
                let isActive = m.isStreaming || m.pendingApproval != nil
                    || ["running", "pending", "queued", "generating", "searching", "processing",
                        "waiting_approval", "requires_action", "pending_approval",
                        "awaiting_confirmation", "waiting_confirmation", "approval_required",
                        "needs_approval", "requires_approval"].contains(low)
                if !isActive && latestAssistantId != id {
                    beforeIds.insert(id)
                }
            }
        }

        let body: [String: Any] = [
            "conversationId": cid,
            "dispatchId": dispatchId,
            "requestId": requestId,
            "type": "user_input",
            "value": decisionValue,
        ]
        let resp: HarkAPI.Response
        do {
            resp = try await api.request(method: "POST", url: HarkAPI.url("/messages/tool-response"),
                                         headers: HarkAPI.authHeaders(cookieHeader: cookieHeader),
                                         jsonBody: body, sink: sink)
        } catch {
            return .unavailable("Hark 提交审批失败：\(HarkAPI.describe(error))")
        }
        if resp.status == 401 || resp.status == 403 { return .needsAuth("Hark 登录已过期") }
        if !resp.isSuccess {
            let snip = String(resp.text.prefix(160))
            let msg = snip.isEmpty ? "Hark 审批提交返回 HTTP \(resp.status)"
                : "Hark 审批提交返回 HTTP \(resp.status): \(snip)"
            if (400..<500).contains(resp.status) { return .staleApproval(msg) }
            return .unavailable(msg)
        }

        for id in Array(messages.keys) {
            let low = messages[id]!.jobStatus.lowercased()
            if ["waiting_approval", "requires_action", "pending_approval", "awaiting_confirmation",
                "waiting_confirmation", "approval_required", "needs_approval", "requires_approval"]
                .contains(low) {
                messages[id]?.jobStatus = ""
                messages[id]?.error = nil
            }
        }

        return await pollReply(api: api, cookieHeader: cookieHeader, cid: cid,
                               managerId: managerId, beforeIds: beforeIds, messages: messages,
                               ignored: ignored, preTexts: preTexts, progress: progress,
                               sink: sink, prompt: nil)
    }

    // MARK: snapshot

    enum SnapshotFetch {
        case frames([[String: Any]], hasCompleteMessageHistory: Bool)
        case needsAuth
        case notFound
        case unavailable(String)
    }

    static func fetchSnapshotFrames(api: HarkAPI, cookieHeader: String, cid: String,
                                    managerId: String,
                                    sink: HarkAPI.CookieSink?) async -> SnapshotFetch {
        let resp: HarkAPI.Response
        do {
            resp = try await api.request(
                method: "GET", url: HarkAPI.url("/sync/poll", query: pollQuery(cid: cid, managerId: managerId)),
                headers: HarkAPI.authHeaders(cookieHeader: cookieHeader), sink: sink)
        } catch {
            return .unavailable("Hark 同步请求失败：\(HarkAPI.describe(error))")
        }
        if resp.status == 401 || resp.status == 403 { return .needsAuth }
        if resp.status == 404 { return .notFound }
        if !resp.isSuccess { return .unavailable("Hark 同步接口返回 HTTP \(resp.status)") }
        guard let json = resp.json else { return .unavailable("Hark 同步响应无效") }
        var frames: [[String: Any]] = []
        let rawFrames = JSONValue.array(json["frames"])
        var fullyDecoded = rawFrames != nil
        for raw in rawFrames ?? [] {
            let frame: [String: Any]?
            if let encoded = raw as? String, let data = encoded.data(using: .utf8) {
                frame = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            } else {
                frame = raw as? [String: Any]
            }
            if let frame { frames.append(frame) }
            else { fullyDecoded = false }
        }
        let completeHistory = fullyDecoded && hasUsableMessageSnapshot(frames)
        return .frames(frames, hasCompleteMessageHistory: completeHistory)
    }

    /// A full history is the only negative evidence accepted before retrying an
    /// uncertain send. Heartbeats, empty patches and malformed/dropped records
    /// may still be useful to an ordinary sync, but cannot prove absence.
    static func hasUsableMessageSnapshot(_ frames: [[String: Any]]) -> Bool {
        var foundSnapshot = false
        for frame in frames {
            let kind = JSONValue.string(frame["type"]) ?? ""
            if kind == "snapshot" {
                let data: [String: Any]
                if let rawData = frame["data"] {
                    guard let object = rawData as? [String: Any] else { return false }
                    data = object
                } else {
                    data = frame
                }
                if let messages = data["messages"] as? [Any] {
                    for value in messages {
                        guard let message = value as? [String: Any],
                              usableSnapshotRecord(message, fallbackId: nil) else { return false }
                    }
                } else if let messages = data["messages"] as? [String: Any] {
                    for (id, value) in messages {
                        guard let message = value as? [String: Any],
                              usableSnapshotRecord(message, fallbackId: id) else { return false }
                    }
                } else {
                    return false
                }
                foundSnapshot = true
            } else if kind == "patches" {
                guard let patches = JSONValue.array(frame["data"])
                    ?? JSONValue.array(frame["patches"]) else { return false }
                for value in patches {
                    guard let patch = value as? [String: Any] else { return false }
                    let operation = JSONValue.string(patch["op"]) ?? ""
                    if operation == "entry_add" || operation == "message_add" {
                        if (JSONValue.string(patch["entry"]) ?? "message") != "message" { continue }
                        let fallbackId = JSONValue.trimmedString(patch["id"])
                            ?? JSONValue.trimmedString(patch["messageId"])
                        guard let message = JSONValue.dict(patch["value"])
                            ?? JSONValue.dict(patch["message"]),
                              usableSnapshotRecord(message, fallbackId: fallbackId) else { return false }
                    } else if operation == "message_update" {
                        guard JSONValue.trimmedString(patch["id"]) != nil
                            || JSONValue.trimmedString(patch["messageId"]) != nil else { return false }
                        if let fields = patch["fields"], !(fields is [String: Any]) { return false }
                    }
                }
            }
        }
        return foundSnapshot
    }

    private static func usableSnapshotRecord(_ record: [String: Any], fallbackId: String?) -> Bool {
        let id = JSONValue.trimmedString(record["id"]) ?? fallbackId?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id, !id.isEmpty, let role = JSONValue.string(record["role"]) else { return false }
        for field in ["content", "text", "message"] {
            if let value = record[field], !(value is String) { return false }
        }
        for field in ["artifacts", "attachments"] {
            if let value = record[field] {
                guard let items = value as? [Any], items.allSatisfy({ $0 is [String: Any] }) else { return false }
            }
        }
        if role.lowercased() == "user" {
            let content = JSONValue.string(record["content"])
                ?? JSONValue.string(record["text"])
                ?? JSONValue.string(record["message"])
                ?? ""
            // A blank user record could be an attachment-only interrupted send.
            // It cannot prove that this client's uncertain message is absent.
            guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        }
        return true
    }

    static func orderedSnapshotMessages(frames: [[String: Any]], cid: String) -> [HarkMsgState] {
        var ordered: [HarkMsgState] = []
        var index: [String: Int] = [:]
        func upsert(_ state: HarkMsgState) {
            if let i = index[state.id] { ordered[i] = state }
            else { index[state.id] = ordered.count; ordered.append(state) }
        }
        for frame in frames {
            let kind = JSONValue.string(frame["type"]) ?? ""
            if kind == "snapshot" {
                let data = JSONValue.dict(frame["data"]) ?? frame
                if let arr = JSONValue.array(data["messages"]) {
                    for m in arr {
                        if let md = JSONValue.dict(m),
                           let state = FrameEngine.parseMsg(fallbackId: nil, md, cid: cid, ignored: []) {
                            upsert(state)
                        }
                    }
                } else if let obj = JSONValue.dict(data["messages"]) {
                    for (id, m) in obj {
                        if let md = JSONValue.dict(m),
                           let state = FrameEngine.parseMsg(fallbackId: id, md, cid: cid, ignored: []) {
                            upsert(state)
                        }
                    }
                }
            } else if kind == "patches" {
                let patches = JSONValue.array(frame["data"]) ?? JSONValue.array(frame["patches"])
                for pAny in patches ?? [] {
                    guard let p = JSONValue.dict(pAny) else { continue }
                    let op = JSONValue.string(p["op"]) ?? ""
                    if op == "entry_add" || op == "message_add" {
                        if (JSONValue.string(p["entry"]) ?? "message") != "message" { continue }
                        let id = JSONValue.string(p["id"]) ?? JSONValue.string(p["messageId"])
                        if let m = JSONValue.dict(p["value"]) ?? JSONValue.dict(p["message"]),
                           let state = FrameEngine.parseMsg(fallbackId: id, m, cid: cid, ignored: []) {
                            upsert(state)
                        }
                    } else if op == "message_update" {
                        let id = JSONValue.string(p["id"]) ?? JSONValue.string(p["messageId"]) ?? ""
                        guard let i = index[id] else { continue }
                        let fields = JSONValue.dict(p["fields"]) ?? p
                        if let c = JSONValue.string(fields["content"])
                            ?? JSONValue.string(fields["text"])
                            ?? JSONValue.string(fields["message"]) {
                            ordered[i].content = c
                        }
                        if let delta = JSONValue.string(fields["delta"]) {
                            ordered[i].content += delta
                        }
                        if let s = JSONValue.bool(fields["isStreaming"]) { ordered[i].isStreaming = s }
                        if let js = JSONValue.string(fields["jobStatus"]) { ordered[i].jobStatus = js }
                        if let arts = JSONValue.array(fields["artifacts"]) { ordered[i].artifacts = arts }
                        if let atts = JSONValue.array(fields["attachments"]) { ordered[i].attachments = atts }
                    }
                }
            }
        }
        return ordered
    }

    static func snapshotMessageKeep(_ m: HarkMsgState) -> Bool {
        let low = m.jobStatus.lowercased()
        switch m.role.lowercased() {
        case "user":
            return !m.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case "assistant":
            return !m.isStreaming && m.pendingApproval == nil
                && !["running", "pending", "queued", "generating", "searching", "processing",
                     "waiting_approval", "requires_action", "pending_approval",
                     "awaiting_confirmation", "waiting_confirmation", "approval_required",
                     "needs_approval", "requires_approval", "failed", "error", "cancelled"]
                    .contains(low)
                && (!m.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || !m.artifacts.isEmpty || !m.attachments.isEmpty)
        default:
            return false
        }
    }

    static func fetchChatSnapshot(cookieHeader: String, boundThreadUrl: String?,
                                  timezone: String?, knownServerIds: Set<String>,
                                  sink: HarkAPI.CookieSink?) async -> ProtocolOutcome<ServerSnapshot> {
        await fetchChatSnapshot(api: HarkAPI(timeout: 35), cookieHeader: cookieHeader,
                                boundThreadUrl: boundThreadUrl, timezone: timezone,
                                knownServerIds: knownServerIds, sink: sink)
    }

    static func fetchChatSnapshot(api: HarkAPI, cookieHeader: String, boundThreadUrl: String?,
                                  timezone: String?, knownServerIds: Set<String>,
                                  sink: HarkAPI.CookieSink?) async -> ProtocolOutcome<ServerSnapshot> {
        if cookieHeader.trimmingCharacters(in: .whitespaces).isEmpty {
            return .needsAuth("缺少 Hark 登录 Cookie")
        }
        let tz = (timezone?.trimmingCharacters(in: .whitespaces).isEmpty == false)
            ? timezone! : "Asia/Shanghai"
        let managerId = UUID().uuidString.lowercased()
        let boundCid = boundThreadUrl.flatMap { parseCid(fromThreadUrl: $0) }
        var notice: String?
        var cid = ""
        var frames: [[String: Any]] = []
        var hasCompleteMessageHistory = false

        func mainFrames() async -> ProtocolOutcome<ServerSnapshot>? {
            switch await fetchMainConversation(api: api, cookieHeader: cookieHeader, tz: tz, sink: sink) {
            case .ok(let main):
                cid = main
                switch await fetchSnapshotFrames(api: api, cookieHeader: cookieHeader,
                                                 cid: main, managerId: managerId, sink: sink) {
                case .frames(let f, let complete):
                    frames = f; hasCompleteMessageHistory = complete; return nil
                case .needsAuth: return .needsAuth("Hark 登录已过期")
                case .notFound: return .unavailable("Hark 主会话不可用")
                case .unavailable(let m): return .unavailable(m)
                }
            case .needsAuth(let m): return .needsAuth(m)
            case .unavailable(let m), .failed(let m): return .unavailable(m)
            default: return .unavailable("Hark 主会话不可用")
            }
        }

        if let boundCid {
            switch await fetchSnapshotFrames(api: api, cookieHeader: cookieHeader,
                                             cid: boundCid, managerId: managerId, sink: sink) {
            case .frames(let f, let complete):
                cid = boundCid; frames = f; hasCompleteMessageHistory = complete
            case .needsAuth:
                return .needsAuth("Hark 登录已过期")
            case .unavailable(let m):
                return .unavailable(m)
            case .notFound:
                notice = "原对话已失效，已切换到主对话"
                if let failure = await mainFrames() { return failure }
            }
        } else {
            if let failure = await mainFrames() { return failure }
        }

        let ordered = orderedSnapshotMessages(frames: frames, cid: cid)
        let eligible = ordered.filter { snapshotMessageKeep($0) }
        // Distinguish "server really empty" (frames=0) from "parser
        // dropped everything" (parsed>0, kept=0) in device Console.
        NSLog("[hark-sync] cid=%@ frames=%d parsed=%d kept=%d",
              cid, frames.count, ordered.count, eligible.count)
        let resolveIndices = Set(eligible.enumerated().filter { _, m in
            m.role.lowercased() == "assistant"
                && (!m.artifacts.isEmpty || !m.attachments.isEmpty)
                && !knownServerIds.contains(m.id)
        }.map { $0.offset }.reversed().prefix(20))

        var messages: [ServerChatMessage] = []
        for (i, m) in eligible.enumerated() {
            var media: [MediaAttachment] = []
            if resolveIndices.contains(i) {
                media = await resolveMediaItems(api: api, cookieHeader: cookieHeader,
                                                items: m.artifacts + m.attachments, sink: sink)
            }
            messages.append(ServerChatMessage(serverId: m.id, role: m.role.lowercased(),
                                              content: m.content, media: media))
        }
        return .ok(ServerSnapshot(messages: messages,
                                  threadUrl: "https://app.hark.com/chat/\(cid)",
                                  notice: notice,
                                  hasCompleteMessageHistory: hasCompleteMessageHistory))
    }

    // MARK: media

    static func classifyMediaKind(mime: String?, nameOrUrl: String) -> String {
        let lower = nameOrUrl.lowercased()
        if let mime {
            let ml = mime.lowercased()
            if ml.hasPrefix("image/") { return "image" }
            if ml.hasPrefix("video/") { return "video" }
        }
        if [".png", ".jpg", ".jpeg", ".webp", ".gif"].contains(where: { lower.hasSuffix($0) }) {
            return "image"
        }
        if [".mp4", ".webm", ".mov"].contains(where: { lower.hasSuffix($0) }) {
            return "video"
        }
        return "file"
    }

    static func strField(_ item: [String: Any], _ keys: [String]) -> String? {
        for k in keys {
            if let s = JSONValue.trimmedString(item[k]) { return s }
        }
        return nil
    }

    static func presignImageKeys(api: HarkAPI, cookieHeader: String, keys: [String],
                                 sink: HarkAPI.CookieSink?) async -> [String: String] {
        var unique: [String] = []
        var seen = Set<String>()
        for k in keys {
            let t = k.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty && seen.insert(t).inserted { unique.append(t) }
        }
        if unique.isEmpty { return [:] }
        guard let resp = try? await api.request(
            method: "POST", url: HarkAPI.url("/images/presign"),
            headers: HarkAPI.authHeaders(cookieHeader: cookieHeader),
            jsonBody: ["keys": unique], sink: sink),
              resp.isSuccess, let json = resp.json,
              let urls = JSONValue.dict(json["urls"]) else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in urls {
            if let u = JSONValue.trimmedString(v) { out[k] = u }
        }
        return out
    }

    /// Deviation from reference: images keep their remote URL instead of
    /// being inlined as data URLs; the UI loads them with the session cookie
    /// when the host is app.hark.com (presigned URLs need no cookie).
    static func resolveMediaItems(api: HarkAPI, cookieHeader: String, items: [Any],
                                  sink: HarkAPI.CookieSink?) async -> [MediaAttachment] {
        if items.isEmpty { return [] }
        var presignKeys: [String] = []
        for itemAny in items {
            guard let item = JSONValue.dict(itemAny) else { continue }
            if strField(item, ["downloadUrl", "url"]) == nil,
               let k = strField(item, ["s3Key", "s3_key"]) {
                presignKeys.append(k)
            }
        }
        let presigned = await presignImageKeys(api: api, cookieHeader: cookieHeader,
                                               keys: presignKeys, sink: sink)
        var media: [MediaAttachment] = []
        var seenDedup = Set<String>()
        for itemAny in items {
            if media.count >= 12 { break }
            guard let item = JSONValue.dict(itemAny) else { continue }
            let s3Key = strField(item, ["s3Key", "s3_key"])
            let rawUrl = strField(item, ["downloadUrl", "url"])
                ?? s3Key.flatMap { presigned[$0] }
                ?? strField(item, ["previewUrl", "preview_url"]).flatMap {
                    ($0.hasPrefix("https://") || $0.hasPrefix("http://") || $0.hasPrefix("data:"))
                        ? $0 : nil
                }
            guard let rawUrl else { continue }
            let fullUrl: String
            if rawUrl.hasPrefix("https://") || rawUrl.hasPrefix("http://") || rawUrl.hasPrefix("data:") {
                fullUrl = rawUrl
            } else if rawUrl.hasPrefix("/") {
                fullUrl = "https://app.hark.com\(rawUrl)"
            } else {
                fullUrl = "https://app.hark.com/\(rawUrl)"
            }
            let dedupId = s3Key.map { "s3:\($0)" } ?? "url:\(fullUrl)"
            if !seenDedup.insert(dedupId).inserted { continue }

            let mime = strField(item, ["mediaType", "mimeType", "contentType", "mime_type"])
            let name = strField(item, ["name", "filename", "path"])
                ?? s3Key.flatMap { $0.split(separator: "/").last.map(String.init) }
                    .flatMap { $0.isEmpty ? nil : $0 }
            var kind = classifyMediaKind(mime: mime, nameOrUrl: name ?? s3Key ?? fullUrl)
            if kind == "file" && s3Key != nil {
                let hasNonImageMime = mime.map { !$0.lowercased().hasPrefix("image/") } ?? false
                let hint = (name ?? s3Key ?? "").lowercased()
                let hasKnownNonImageExt = [".pdf", ".txt", ".md", ".csv", ".json", ".zip",
                                           ".doc", ".docx", ".xls", ".xlsx", ".mp3", ".wav", ".ogg"]
                    .contains { hint.hasSuffix($0) }
                if !hasNonImageMime && !hasKnownNonImageExt { kind = "image" }
            }
            media.append(MediaAttachment(kind: kind, url: fullUrl, mimeType: mime, name: name,
                                         localPath: nil, textPreview: nil,
                                         sizeBytes: nil, syncBlobSha256: nil))
        }
        return media
    }
}
