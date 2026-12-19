import Foundation

struct ProtocolReply {
    var text: String
    var media: [MediaAttachment]
    var threadUrl: String?
    var serverId: String?
    var userServerId: String?
    var notice: String?
}

struct UploadAttachment {
    var name: String
    var mimeType: String
    var data: Data
}

struct ServerSnapshot {
    var messages: [ServerChatMessage]
    var threadUrl: String?
    var notice: String?
    /// True only when the response contained a structurally complete history.
    /// Poll heartbeats and no-update frames cannot prove that a message is absent.
    var hasCompleteMessageHistory: Bool = false
}

/// Port of protocol_hark.rs chat operations: main conversation, upload,
/// send+poll, approval resolve+resume, snapshot fetch.
enum ChatProtocol {

    static func parseCid(fromThreadUrl raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        if let comps = URLComponents(string: trimmed), comps.scheme != nil {
            if let cid = comps.queryItems?.first(where: { $0.name == "cid" || $0.name == "conversationId" })?.value?
                .trimmingCharacters(in: .whitespaces), !cid.isEmpty {
                return cid
            }
            let segs = comps.path.split(separator: "/").map(String.init)
            for (i, seg) in segs.enumerated() where ["chat", "c", "conversations"].contains(seg) {
                if i + 1 < segs.count {
                    let id = segs[i + 1].trimmingCharacters(in: .whitespaces)
                    if !id.isEmpty && id != "main" && id != "new" { return id }
                }
            }
            return nil
        }
        if !trimmed.contains("/") && !trimmed.contains(" ") { return trimmed }
        return nil
    }

    // MARK: main conversation

    static func fetchMainConversation(api: HarkAPI, cookieHeader: String, tz: String,
                                      sink: HarkAPI.CookieSink?) async -> ProtocolOutcome<String> {
        let resp: HarkAPI.Response
        do {
            resp = try await api.request(method: "GET",
                                         url: HarkAPI.url("/conversations/main", query: [("timezone", tz)]),
                                         headers: HarkAPI.authHeaders(cookieHeader: cookieHeader),
                                         sink: sink)
        } catch {
            return .unavailable("Hark 获取主会话失败：\(HarkAPI.describe(error))")
        }
        if resp.status == 401 || resp.status == 403 { return .needsAuth("Hark 登录已过期") }
        if !resp.isSuccess { return .unavailable("Hark 主会话返回 HTTP \(resp.status)") }
        guard let json = resp.json else { return .unavailable("Hark 主会话 JSON 解析失败") }
        guard let cid = JSONValue.trimmedString(json["conversationId"])
            ?? JSONValue.trimmedString(json["id"]) else {
            return .unavailable("Hark 主会话缺少 conversationId")
        }
        return .ok(cid)
    }

    // MARK: upload

    static func uploadAttachments(api: HarkAPI, cookieHeader: String, cid: String,
                                  attachments: [UploadAttachment],
                                  sink: HarkAPI.CookieSink?) async throws -> [[String: Any]] {
        var out: [[String: Any]] = []
        for att in attachments {
            let mime = att.mimeType.trimmingCharacters(in: .whitespaces).isEmpty
                ? "application/octet-stream" : att.mimeType.trimmingCharacters(in: .whitespaces)
            let presign: HarkAPI.Response
            do {
                presign = try await api.request(
                    method: "POST",
                    url: HarkAPI.url("/files/upload/\(cid)/presign"),
                    headers: HarkAPI.authHeaders(cookieHeader: cookieHeader),
                    jsonBody: ["filename": att.name, "content_type": mime, "size": att.data.count],
                    sink: sink)
            } catch {
                throw HarkError("Hark 申请上传签名失败: \(HarkAPI.describe(error))")
            }
            if presign.status == 401 || presign.status == 403 {
                throw HarkError("NEEDS_AUTH:Hark 登录已过期")
            }
            if !presign.isSuccess { throw HarkError("Hark 上传签名返回 HTTP \(presign.status)") }
            guard let pj = presign.json else { throw HarkError("Hark 上传签名 JSON 无效") }
            guard let uploadUrl = JSONValue.trimmedString(pj["upload_url"]) else {
                throw HarkError("Hark 预签名缺少 upload_url")
            }
            guard isSafePublicURL(uploadUrl) else { throw HarkError("附件上传地址无效") }
            guard let attachmentId = JSONValue.trimmedString(pj["attachment_id"]) else {
                throw HarkError("Hark 预签名缺少 attachment_id")
            }
            guard let s3Key = JSONValue.trimmedString(pj["s3_key"]) else {
                throw HarkError("Hark 预签名缺少 s3_key")
            }
            let path = JSONValue.string(pj["path"]) ?? ""
            let putCt = JSONValue.trimmedString(pj["content_type"]) ?? mime

            let put: HarkAPI.Response
            do {
                put = try await api.request(method: "PUT", url: URL(string: uploadUrl)!,
                                            headers: ["Content-Type": putCt],
                                            rawBody: att.data)
            } catch {
                throw HarkError("Hark S3 文件直传失败: \(HarkAPI.describe(error))")
            }
            if !put.isSuccess { throw HarkError("Hark S3 上传返回 HTTP \(put.status)") }

            let fin: HarkAPI.Response
            do {
                fin = try await api.request(
                    method: "POST",
                    url: HarkAPI.url("/files/\(cid)/\(attachmentId)/finalize"),
                    headers: HarkAPI.authHeaders(cookieHeader: cookieHeader),
                    jsonBody: ["s3_key": s3Key, "path": path],
                    sink: sink)
            } catch {
                throw HarkError("Hark 上传确认失败: \(HarkAPI.describe(error))")
            }
            if fin.status == 401 || fin.status == 403 {
                throw HarkError("NEEDS_AUTH:Hark 登录已过期")
            }
            if !fin.isSuccess { throw HarkError("Hark 上传确认返回 HTTP \(fin.status)") }
            let fj = fin.json ?? [:]
            out.append([
                "attachment_id": JSONValue.string(fj["attachment_id"]) ?? attachmentId,
                "name": JSONValue.string(fj["name"]) ?? att.name,
                "media_type": JSONValue.string(fj["media_type"]) ?? putCt,
                "size": (fj["size"] as? NSNumber)?.intValue ?? att.data.count,
                "path": JSONValue.string(fj["path"]) ?? path,
                "s3_key": JSONValue.string(fj["s3_key"]) ?? s3Key,
                "kind": "file",
            ])
        }
        return out
    }

    static func isSafePublicURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw), url.scheme == "https", let host = url.host else { return false }
        let lower = host.lowercased()
        if lower == "localhost" || lower.hasSuffix(".local") { return false }
        // Reject obvious private/loopback IPv4 literals.
        let parts = lower.split(separator: ".")
        if parts.count == 4, let a = Int(parts[0]), let b = Int(parts[1]) {
            if a == 10 || a == 127 || a == 0 { return false }
            if a == 172 && (16...31).contains(b) { return false }
            if a == 192 && b == 168 { return false }
            if a == 169 && b == 254 { return false }
        }
        return true
    }

    // MARK: poll classification

    enum PollClass {
        case healthy, needsAuth, rateLimited(UInt64?), transient, clientError
    }

    static func parseRetryAfter(_ raw: String?, nowSecs: Int64) -> UInt64? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces) else { return nil }
        if let secs = UInt64(raw) { return secs }
        guard let at = CookieJar.parseHTTPDateSecs(raw) else { return nil }
        return UInt64(max(0, at - nowSecs))
    }

    static func classifyPollStatus(_ status: Int, retryAfter: String?, nowSecs: Int64) -> PollClass {
        switch status {
        case 200...299: return .healthy
        case 401, 403: return .needsAuth
        case 429: return .rateLimited(parseRetryAfter(retryAfter, nowSecs: nowSecs))
        case 500...599: return .transient
        default: return .clientError
        }
    }

    static func pollBackoff(attempt: UInt32, jitterMs: UInt64) -> TimeInterval {
        let baseMs = UInt64(1000) << min(attempt, 3)
        return Double(min(baseMs + jitterMs, 8000)) / 1000
    }

    static func rateLimitDelay(retryAfter: UInt64?, attempt: UInt32, jitterMs: UInt64) -> TimeInterval {
        if let secs = retryAfter {
            return max(Double(min(secs, 30)), 0.5)
        }
        return pollBackoff(attempt: attempt, jitterMs: jitterMs)
    }

    static func findUserServerId(messages: [String: HarkMsgState],
                                 beforeIds: Set<String>, prompt: String?) -> String? {
        let candidates = messages.values.filter {
            $0.role.lowercased() == "user" && !beforeIds.contains($0.id)
        }
        if candidates.count == 1 { return candidates[0].id }
        guard let prompt else { return nil }
        let matching = candidates.filter {
            $0.content.trimmingCharacters(in: .whitespacesAndNewlines)
                == prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return matching.count == 1 ? matching[0].id : nil
    }

    // MARK: poll evaluation

    enum PollDecision {
        case needsApproval(partial: String, approval: ApprovalRequest, serverId: String?)
        case error(String)
        case complete(text: String, mediaItems: [Any], serverId: String?)
    }

    static func evaluatePollState(messages: [String: HarkMsgState], beforeIds: Set<String>,
                                  lastEmitted: inout String,
                                  progress: ((String) -> Void)?,
                                  idleDeadline: inout Date, hardDeadline: Date,
                                  resumePreTexts: [String: String]?,
                                  sawChange: inout Bool,
                                  allowUnchanged: Bool) -> PollDecision? {
        let rawCandidates = messages.values.filter {
            $0.role.lowercased() == "assistant" && !beforeIds.contains($0.id)
        }
        if rawCandidates.isEmpty { return nil }

        var newAssistant = rawCandidates
        if let preTexts = resumePreTexts {
            let brandNew = rawCandidates.filter { preTexts[$0.id] == nil }
            if !brandNew.isEmpty { newAssistant = brandNew }
        }

        let bestPayload = newAssistant
            .filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !$0.artifacts.isEmpty || !$0.attachments.isEmpty }
            .max { ($0.content.count, $0.artifacts.count + $0.attachments.count)
                < ($1.content.count, $1.artifacts.count + $1.attachments.count) }

        let anyActive = newAssistant.contains {
            $0.isStreaming || ["running", "pending", "queued", "generating", "searching", "processing"]
                .contains($0.jobStatus.lowercased())
        }

        var deferOldStatus = false
        if let preTexts = resumePreTexts {
            if anyActive || newAssistant.contains(where: {
                preTexts[$0.id] == nil || preTexts[$0.id] != $0.content
            }) {
                sawChange = true
            }
            deferOldStatus = !sawChange && !allowUnchanged
        }

        for m in newAssistant {
            if let req = m.pendingApproval {
                return .needsApproval(partial: bestPayload?.content ?? "",
                                      approval: req, serverId: bestPayload?.id)
            }
            let low = m.jobStatus.lowercased()
            if ["waiting_approval", "requires_action", "pending_approval", "awaiting_confirmation",
                "waiting_confirmation", "approval_required", "needs_approval", "requires_approval"]
                .contains(low) {
                if deferOldStatus, resumePreTexts?[m.id] != nil { continue }
                return .error(m.error ?? "Hark 当前操作需要授权或交互确认，请切回「网页端」处理")
            }
            if ["failed", "error", "cancelled"].contains(low) || m.error != nil {
                return .error(m.error ?? "Hark 任务状态异常: \(m.jobStatus)")
            }
        }

        if !anyActive && deferOldStatus { return nil }

        if let best = bestPayload {
            if !best.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && best.content != lastEmitted {
                lastEmitted = best.content
                progress?(best.content)
                idleDeadline = min(Date().addingTimeInterval(75), hardDeadline)
            } else if anyActive {
                idleDeadline = min(Date().addingTimeInterval(60), hardDeadline)
            }
            if !anyActive {
                var allMedia: [Any] = []
                for m in newAssistant {
                    allMedia.append(contentsOf: m.artifacts)
                    allMedia.append(contentsOf: m.attachments)
                }
                return .complete(text: best.content, mediaItems: allMedia, serverId: best.id)
            }
        } else if anyActive {
            idleDeadline = min(Date().addingTimeInterval(60), hardDeadline)
        }
        return nil
    }
}
