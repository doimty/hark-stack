import Foundation

/// Port of HarkMsgState + frame application + approval extraction
/// (protocol_hark.rs apply_hark_frame_val_with_ctx / parse_hark_msg /
/// extract_hark_pending_approval).
struct HarkMsgState {
    var id: String
    var role: String
    var content: String
    var isStreaming: Bool
    var jobStatus: String
    var error: String?
    var artifacts: [Any] = []
    var attachments: [Any] = []
    var pendingApproval: ApprovalRequest?
}

enum FrameEngine {

    static func extractPendingApproval(_ val: Any, cid: String,
                                       ignoredRequestIds: Set<String>) -> ApprovalRequest? {
        extractInner(val, cid: cid, ignored: ignoredRequestIds, parentDispatchId: nil, depth: 0)
    }

    private static func extractInner(_ val: Any, cid: String, ignored: Set<String>,
                                     parentDispatchId: String?, depth: Int) -> ApprovalRequest? {
        if depth > 8 { return nil }
        if let map = val as? [String: Any] {
            let ownDispatch = JSONValue.trimmedString(map["dispatchId"])
                ?? JSONValue.trimmedString(map["dispatch_id"])
                ?? parentDispatchId
            let objStatus = (JSONValue.string(map["status"]) ?? "").lowercased()
            let terminal = ["completed", "cancelled", "failed", "resolved", "approved", "denied"]
                .contains(objStatus)
            let hasResolution = map["userInputResolution"] != nil
                && !(map["userInputResolution"] is NSNull)
            if !terminal && !hasResolution,
               let reqObj = JSONValue.dict(map["userInputRequest"]) {
                let requestId = JSONValue.trimmedString(reqObj["requestId"])
                    ?? JSONValue.trimmedString(reqObj["id"]) ?? ""
                if !requestId.isEmpty && !ignored.contains(requestId) {
                    let dispatchId = ownDispatch ?? JSONValue.trimmedString(reqObj["dispatchId"])
                    let displayHint = JSONValue.trimmedString(reqObj["displayHint"])
                    let summary = JSONValue.trimmedString(reqObj["prompt"])
                        ?? JSONValue.trimmedString(reqObj["title"])
                        ?? JSONValue.trimmedString(reqObj["description"])
                        ?? "Hark 请求授权确认"
                    var options: [ApprovalOption] = []
                    if let choices = JSONValue.array(reqObj["choices"]) {
                        for ch in choices {
                            if let s = JSONValue.trimmedString(ch) {
                                options.append(ApprovalOption(label: s, decision: s, destructive: false))
                            }
                        }
                    } else if let candArr = JSONValue.array(
                        JSONValue.dict(reqObj["cardFill"])?["candidates"]),
                              let firstId = JSONValue.trimmedString(
                                JSONValue.dict(candArr.first)?["secretId"]) {
                        options.append(ApprovalOption(
                            label: "允许填充",
                            decision: "{\"approved\":true,\"secretId\":\"\(firstId)\"}",
                            destructive: false))
                        options.append(ApprovalOption(
                            label: "拒绝", decision: "{\"approved\":false}", destructive: true))
                    }
                    if options.isEmpty {
                        options.append(ApprovalOption(label: "允许", decision: "approve", destructive: false))
                        options.append(ApprovalOption(label: "拒绝", decision: "deny", destructive: true))
                    }
                    var req = ApprovalRequest(provider: "hark", approvalId: requestId, summary: summary)
                    req.conversationId = cid.isEmpty ? nil : cid
                    req.dispatchId = dispatchId
                    req.displayHint = displayHint
                    req.options = options
                    return req
                }
            }
            for v in map.values {
                if let found = extractInner(v, cid: cid, ignored: ignored,
                                            parentDispatchId: ownDispatch, depth: depth + 1) {
                    return found
                }
            }
            return nil
        }
        if let arr = val as? [Any] {
            for item in arr {
                if let found = extractInner(item, cid: cid, ignored: ignored,
                                            parentDispatchId: parentDispatchId, depth: depth + 1) {
                    return found
                }
            }
        }
        return nil
    }

    private static func upsertApprovalState(_ messages: inout [String: HarkMsgState],
                                            req: ApprovalRequest) {
        let id = "hark-approval-\(req.approvalId)"
        messages[id] = HarkMsgState(id: id, role: "assistant", content: "",
                                    isStreaming: false, jobStatus: "requires_approval",
                                    error: nil, pendingApproval: req)
    }

    static func parseMsg(fallbackId: String?, _ m: [String: Any], cid: String,
                         ignored: Set<String>) -> HarkMsgState? {
        guard let id = JSONValue.string(m["id"]) ?? fallbackId else { return nil }
        return HarkMsgState(
            id: id,
            role: JSONValue.string(m["role"]) ?? "",
            content: JSONValue.string(m["content"]) ?? JSONValue.string(m["text"])
                ?? JSONValue.string(m["message"]) ?? "",
            isStreaming: JSONValue.bool(m["isStreaming"]) ?? false,
            jobStatus: JSONValue.string(m["jobStatus"]) ?? "",
            error: JSONValue.string(m["error"]),
            artifacts: JSONValue.array(m["artifacts"]) ?? [],
            attachments: JSONValue.array(m["attachments"]) ?? [],
            pendingApproval: extractPendingApproval(m, cid: cid, ignoredRequestIds: ignored))
    }

    private static func upsertMsg(fallbackId: String?, _ m: [String: Any], cid: String,
                                  ignored: Set<String>,
                                  messages: inout [String: HarkMsgState]) {
        if let state = parseMsg(fallbackId: fallbackId, m, cid: cid, ignored: ignored) {
            messages[state.id] = state
        }
    }

    static func applyFrame(_ parsed: [String: Any], cid: String, ignored: Set<String>,
                           messages: inout [String: HarkMsgState]) {
        let kind = JSONValue.string(parsed["type"]) ?? ""
        if kind == "snapshot" {
            let data = JSONValue.dict(parsed["data"]) ?? parsed
            if let arr = JSONValue.array(data["messages"]) {
                for m in arr {
                    if let md = JSONValue.dict(m) {
                        upsertMsg(fallbackId: nil, md, cid: cid, ignored: ignored, messages: &messages)
                    }
                }
            } else if let obj = JSONValue.dict(data["messages"]) {
                for (id, m) in obj {
                    if let md = JSONValue.dict(m) {
                        upsertMsg(fallbackId: id, md, cid: cid, ignored: ignored, messages: &messages)
                    }
                }
            }
            for extraKey in ["windows", "asks"] {
                if let extra = data[extraKey],
                   let req = extractPendingApproval(extra, cid: cid, ignoredRequestIds: ignored) {
                    upsertApprovalState(&messages, req: req)
                }
            }
        } else if kind == "patches" {
            let patches = JSONValue.array(parsed["data"]) ?? JSONValue.array(parsed["patches"])
            guard let arr = patches else { return }
            for pAny in arr {
                guard let p = JSONValue.dict(pAny) else { continue }
                let op = JSONValue.string(p["op"]) ?? ""
                switch op {
                case "entry_add", "message_add":
                    if let req = extractPendingApproval(p, cid: cid, ignoredRequestIds: ignored) {
                        upsertApprovalState(&messages, req: req)
                    }
                    let entryKind = JSONValue.string(p["entry"]) ?? "message"
                    if entryKind != "message" {
                        let kindLow = entryKind.lowercased()
                        let approvalLike = ["approval", "permission", "confirm", "consent", "authorize"]
                            .contains { kindLow.contains($0) }
                        if approvalLike && !messages.values.contains(where: { $0.pendingApproval != nil }) {
                            let id = JSONValue.string(p["id"]) ?? JSONValue.string(p["entryId"])
                                ?? "hark-approval-prompt"
                            messages[id] = HarkMsgState(
                                id: id, role: "assistant", content: "", isStreaming: false,
                                jobStatus: "requires_approval",
                                error: "Hark 当前操作需要授权或交互确认，请切回「网页端」处理",
                                pendingApproval: nil)
                        }
                        continue
                    }
                    let id = JSONValue.string(p["id"]) ?? JSONValue.string(p["messageId"])
                    if let m = JSONValue.dict(p["value"]) ?? JSONValue.dict(p["message"]) {
                        upsertMsg(fallbackId: id, m, cid: cid, ignored: ignored, messages: &messages)
                    }
                case "message_update":
                    let id = JSONValue.string(p["id"]) ?? JSONValue.string(p["messageId"]) ?? ""
                    let fields = JSONValue.dict(p["fields"]) ?? p
                    let extracted = extractPendingApproval(fields, cid: cid, ignoredRequestIds: ignored)
                    if var existing = messages[id] {
                        if let c = JSONValue.string(fields["content"])
                            ?? JSONValue.string(fields["text"])
                            ?? JSONValue.string(fields["message"]) {
                            existing.content = c
                        }
                        if let delta = JSONValue.string(fields["delta"]) {
                            existing.content += delta
                        }
                        if let s = JSONValue.bool(fields["isStreaming"]) { existing.isStreaming = s }
                        if let js = JSONValue.string(fields["jobStatus"]) { existing.jobStatus = js }
                        if let err = JSONValue.string(fields["error"]) { existing.error = err }
                        if let arts = JSONValue.array(fields["artifacts"]) { existing.artifacts = arts }
                        if let atts = JSONValue.array(fields["attachments"]) { existing.attachments = atts }
                        if let req = extracted { existing.pendingApproval = req }
                        messages[id] = existing
                    } else if let req = extracted {
                        upsertApprovalState(&messages, req: req)
                    }
                case "panel_add", "panel_update", "tool_use_add", "tool_use_update":
                    if let req = extractPendingApproval(p, cid: cid, ignoredRequestIds: ignored) {
                        upsertApprovalState(&messages, req: req)
                    } else {
                        let fields = JSONValue.dict(p["fields"])
                        let resolvedStatus = (JSONValue.string(fields?["status"])
                            ?? JSONValue.string(p["status"]) ?? "").lowercased()
                        let resVal = fields?["userInputResolution"] ?? p["userInputResolution"]
                        let hasRes = resVal != nil && !(resVal is NSNull)
                        if hasRes || ["resolved", "approved", "denied", "cancelled", "completed"]
                            .contains(resolvedStatus) {
                            let did = JSONValue.string(p["dispatchId"])
                                ?? JSONValue.string(fields?["dispatchId"])
                            let rid = JSONValue.string(p["requestId"])
                                ?? JSONValue.string(fields?["requestId"])
                            messages = messages.filter { _, m in
                                guard let pa = m.pendingApproval else { return true }
                                let matchReq = rid.map { pa.approvalId == $0 } ?? false
                                let matchDisp = did.map { pa.dispatchId == $0 } ?? false
                                return !(matchReq || matchDisp)
                            }
                        }
                    }
                default:
                    break
                }
            }
        }
    }

    static func applyRawFrame(_ raw: String, cid: String, ignored: Set<String>,
                              messages: inout [String: HarkMsgState]) {
        guard let data = raw.data(using: .utf8),
              let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return }
        applyFrame(parsed, cid: cid, ignored: ignored, messages: &messages)
    }
}
