import Foundation

// Ported from src-tauri/src/storage.rs (schema v2, camelCase JSON).

struct QuotaDetail: Codable, Equatable {
    var planLabel: String = ""
    var planValue: String = ""
    var planSubtext: String?
    var planUsedPercent: Int?
    var extraLabel: String?
    var extraValue: String?
    var extraSubtext: String?
    var extraUsedPercent: Int?

    enum CodingKeys: String, CodingKey {
        case planLabel, planValue, planSubtext, planUsedPercent
        case extraLabel, extraValue, extraSubtext, extraUsedPercent
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        planLabel = try c.decodeIfPresent(String.self, forKey: .planLabel) ?? ""
        planValue = try c.decodeIfPresent(String.self, forKey: .planValue) ?? ""
        planSubtext = try c.decodeIfPresent(String.self, forKey: .planSubtext)
        planUsedPercent = try c.decodeIfPresent(Int.self, forKey: .planUsedPercent)
        extraLabel = try c.decodeIfPresent(String.self, forKey: .extraLabel)
        extraValue = try c.decodeIfPresent(String.self, forKey: .extraValue)
        extraSubtext = try c.decodeIfPresent(String.self, forKey: .extraSubtext)
        extraUsedPercent = try c.decodeIfPresent(Int.self, forKey: .extraUsedPercent)
    }
}

struct MediaAttachment: Codable, Equatable {
    var kind: String
    var url: String
    var mimeType: String?
    var name: String?
    var localPath: String?
    var textPreview: String?
    var sizeBytes: UInt64?
    var syncBlobSha256: String?
}

struct ApprovalOption: Codable, Equatable {
    var label: String
    var decision: String
    var destructive: Bool = false

    enum CodingKeys: String, CodingKey { case label, decision, destructive }
    init(label: String, decision: String, destructive: Bool) {
        self.label = label; self.decision = decision; self.destructive = destructive
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        decision = try c.decode(String.self, forKey: .decision)
        destructive = try c.decodeIfPresent(Bool.self, forKey: .destructive) ?? false
    }
}

struct ApprovalRequest: Codable, Equatable {
    var provider: String
    var approvalId: String
    var conversationId: String?
    var dispatchId: String?
    var displayHint: String?
    var messageRevision: Int64?
    var allowAlwaysScope: String?
    var inputMode: String?
    var inputPlaceholder: String?
    var summary: String
    var options: [ApprovalOption] = []

    enum CodingKeys: String, CodingKey {
        case provider, approvalId, conversationId, dispatchId, displayHint
        case messageRevision, allowAlwaysScope, inputMode, inputPlaceholder, summary, options
    }
    init(provider: String, approvalId: String, summary: String) {
        self.provider = provider; self.approvalId = approvalId; self.summary = summary
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decode(String.self, forKey: .provider)
        approvalId = try c.decode(String.self, forKey: .approvalId)
        conversationId = try c.decodeIfPresent(String.self, forKey: .conversationId)
        dispatchId = try c.decodeIfPresent(String.self, forKey: .dispatchId)
        displayHint = try c.decodeIfPresent(String.self, forKey: .displayHint)
        messageRevision = try c.decodeIfPresent(Int64.self, forKey: .messageRevision)
        allowAlwaysScope = try c.decodeIfPresent(String.self, forKey: .allowAlwaysScope)
        inputMode = try c.decodeIfPresent(String.self, forKey: .inputMode)
        inputPlaceholder = try c.decodeIfPresent(String.self, forKey: .inputPlaceholder)
        summary = try c.decode(String.self, forKey: .summary)
        options = try c.decodeIfPresent([ApprovalOption].self, forKey: .options) ?? []
    }
}

enum MessageState: String, Codable {
    case pending, sent, synced, failed, unknown
}

struct ChatMessage: Codable, Equatable {
    var role: String            // "user" | "assistant"
    var content: String
    var createdAtMs: UInt64
    var media: [MediaAttachment] = []
    var clientId: String?       // also the send idempotency key
    var state: MessageState?
    var serverId: String?
    var retryText: String?      // storage-only clean user text

    var isUser: Bool { role == "user" }
    var effectiveState: MessageState? {
        state ?? (role == "assistant" ? .synced : nil)
    }

    static func nowMs() -> UInt64 { UInt64(Date().timeIntervalSince1970 * 1000) }

    static func assistant(content: String, media: [MediaAttachment] = [], serverId: String? = nil) -> ChatMessage {
        ChatMessage(role: "assistant", content: content, createdAtMs: nowMs(),
                    media: media, clientId: nil, state: .synced, serverId: serverId, retryText: nil)
    }

    /// A user message persisted before the network send starts.
    static func pendingUser(clientId: String, content: String, retryText: String) -> ChatMessage {
        ChatMessage(role: "user", content: content, createdAtMs: nowMs(),
                    media: [], clientId: clientId, state: .pending, serverId: nil, retryText: retryText)
    }

    enum CodingKeys: String, CodingKey {
        case role, content, createdAtMs, media, clientId, state, serverId, retryText
    }
    init(role: String, content: String, createdAtMs: UInt64, media: [MediaAttachment],
         clientId: String?, state: MessageState?, serverId: String?, retryText: String?) {
        self.role = role; self.content = content; self.createdAtMs = createdAtMs
        self.media = media; self.clientId = clientId; self.state = state
        self.serverId = serverId; self.retryText = retryText
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(String.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        createdAtMs = try c.decodeIfPresent(UInt64.self, forKey: .createdAtMs) ?? 0
        media = try c.decodeIfPresent([MediaAttachment].self, forKey: .media) ?? []
        clientId = try c.decodeIfPresent(String.self, forKey: .clientId)
        state = try c.decodeIfPresent(MessageState.self, forKey: .state)
        serverId = try c.decodeIfPresent(String.self, forKey: .serverId)
        retryText = try c.decodeIfPresent(String.self, forKey: .retryText)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(role, forKey: .role)
        try c.encode(content, forKey: .content)
        try c.encode(createdAtMs, forKey: .createdAtMs)
        if !media.isEmpty { try c.encode(media, forKey: .media) }
        try c.encodeIfPresent(clientId, forKey: .clientId)
        try c.encodeIfPresent(state, forKey: .state)
        try c.encodeIfPresent(serverId, forKey: .serverId)
        try c.encodeIfPresent(retryText, forKey: .retryText)
    }
}

struct ServerChatMessage {
    var serverId: String
    var role: String
    var content: String
    var media: [MediaAttachment]
}

struct Account: Codable, Equatable {
    var id: String
    var alias: String
    var email: String
    var subject: String
    var expired: Bool
    var quota: QuotaDetail?
    var messages: [ChatMessage]
    var threadUrl: String?
    var approval: ApprovalRequest?
    // UIKit rewrite additions (TG list states); absent in old records.
    var pinned: Bool = false
    var muted: Bool = false
    var unreadCount: Int = 0
    var lastReadMs: UInt64 = 0
    var unreadMessageIds: Set<String> = []

    enum CodingKeys: String, CodingKey {
        case id, alias, email, subject, expired, quota, messages, threadUrl, approval
        case pinned, muted, unreadCount, lastReadMs, unreadMessageIds
    }
    init(id: String, alias: String, email: String, subject: String, expired: Bool,
         quota: QuotaDetail?, messages: [ChatMessage], threadUrl: String?, approval: ApprovalRequest?) {
        self.id = id; self.alias = alias; self.email = email; self.subject = subject
        self.expired = expired; self.quota = quota; self.messages = messages
        self.threadUrl = threadUrl; self.approval = approval
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        alias = try c.decode(String.self, forKey: .alias)
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        subject = try c.decode(String.self, forKey: .subject)
        expired = try c.decodeIfPresent(Bool.self, forKey: .expired) ?? false
        quota = try c.decodeIfPresent(QuotaDetail.self, forKey: .quota)
        messages = try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? []
        threadUrl = try c.decodeIfPresent(String.self, forKey: .threadUrl)
        approval = try c.decodeIfPresent(ApprovalRequest.self, forKey: .approval)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        unreadCount = try c.decodeIfPresent(Int.self, forKey: .unreadCount) ?? 0
        lastReadMs = try c.decodeIfPresent(UInt64.self, forKey: .lastReadMs) ?? 0
        if let ids = try c.decodeIfPresent(Set<String>.self, forKey: .unreadMessageIds) {
            unreadMessageIds = ids
        } else if unreadCount > 0 {
            unreadMessageIds = Set(messages.lazy.reversed().filter { $0.role == "assistant" }
                .compactMap(\.serverId).prefix(unreadCount))
        }
    }
}
