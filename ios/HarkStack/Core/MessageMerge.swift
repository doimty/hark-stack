import Foundation

/// Port of storage.rs message-state helpers + snapshot merge.
enum MessageMerge {

    private static func sameText(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines)
            == b.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Merge a server snapshot into local history. Returns appended count.
    /// Assistant messages match by serverId, falling back to adopting an
    /// unmatched local copy with identical content; user messages are never
    /// appended, only marked synced when the snapshot proves the server has
    /// them. One-to-one in order; a `failed` user message is consumed by a
    /// content match but never resurrected to synced.
    @discardableResult
    static func mergeServerSnapshot(_ messages: inout [ChatMessage],
                                    snapshot: [ServerChatMessage]) -> Int {
        var matched = Set<Int>()
        var appended = 0
        for server in snapshot {
            if server.role == "user" {
                var idx = messages.indices.first {
                    !matched.contains($0) && messages[$0].role == "user"
                        && (messages[$0].serverId == server.serverId
                            || messages[$0].clientId == server.serverId)
                }
                if idx == nil {
                    idx = messages.indices.first {
                        !matched.contains($0) && messages[$0].role == "user"
                            && (sameText(messages[$0].content, server.content)
                                || (messages[$0].retryText.map { sameText($0, server.content) } ?? false))
                    }
                }
                if let i = idx {
                    matched.insert(i)
                    if messages[i].isUser, let s = messages[i].state,
                       [.pending, .unknown, .sent].contains(s) {
                        messages[i].state = .synced
                    }
                    if messages[i].serverId == nil { messages[i].serverId = server.serverId }
                }
            } else if server.role == "assistant" {
                var idx = messages.indices.first {
                    !matched.contains($0) && messages[$0].role == "assistant"
                        && messages[$0].serverId == server.serverId
                }
                if idx == nil {
                    idx = messages.indices.first {
                        !matched.contains($0) && messages[$0].role == "assistant"
                            && messages[$0].serverId == nil
                            && !server.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && sameText(messages[$0].content, server.content)
                    }
                }
                if let i = idx {
                    matched.insert(i)
                    messages[i].state = .synced
                    if messages[i].serverId == nil { messages[i].serverId = server.serverId }
                } else {
                    if server.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && server.media.isEmpty { continue }
                    var message = ChatMessage.assistant(content: server.content, media: server.media)
                    message.serverId = server.serverId
                    messages.append(message)
                    matched.insert(messages.count - 1)
                    appended += 1
                }
            }
        }
        return appended
    }

    static func setMessageState(_ messages: inout [ChatMessage], clientId: String, state: MessageState) {
        for i in messages.indices where messages[i].clientId == clientId {
            messages[i].state = state
        }
    }

    static func transitionUserState(_ messages: inout [ChatMessage], from: MessageState, to: MessageState) {
        for i in messages.indices where messages[i].isUser && messages[i].state == from {
            messages[i].state = to
        }
    }

    static func findRetryable(_ messages: [ChatMessage], clientId: String) throws -> ChatMessage {
        guard let message = messages.first(where: { $0.clientId == clientId }) else {
            throw AccountStore.StoreError(message: "消息不存在")
        }
        guard message.isUser, let s = message.state, [.failed, .unknown, .pending].contains(s) else {
            throw AccountStore.StoreError(message: "这条消息不能重试")
        }
        return message
    }

    static func discardMessage(_ messages: inout [ChatMessage], clientId: String) throws {
        guard let idx = messages.firstIndex(where: { $0.clientId == clientId }) else {
            throw AccountStore.StoreError(message: "消息不存在")
        }
        // `sent` means an approval is (or was) in flight server-side.
        guard messages[idx].isUser, let s = messages[idx].state,
              [.pending, .failed, .unknown].contains(s) else {
            throw AccountStore.StoreError(message: "这条消息不能删除")
        }
        messages.remove(at: idx)
    }

    /// Remove trailing "[附件：name]" display label lines.
    static func stripAttachmentLabels(_ content: String) -> String {
        var text = content
        while true {
            let head: String
            let tail: String
            if let pos = text.lastIndex(of: "\n") {
                head = String(text[..<pos])
                tail = String(text[text.index(after: pos)...])
            } else {
                head = ""
                tail = text
            }
            if tail.hasPrefix("[附件：") && tail.hasSuffix("]") {
                text = head
            } else {
                break
            }
        }
        while text.hasSuffix("\n") { text.removeLast() }
        return text
    }
}
