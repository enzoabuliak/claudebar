import Foundation

/// A permission prompt currently waiting on the user, tied to the exact tool
/// call so the answer routes back to the right blocked hook.
public struct PendingPermission: Equatable {
    public let toolName: String
    public let toolInput: ToolInput?
    public let toolUseId: String?

    public init(toolName: String, toolInput: ToolInput?, toolUseId: String?) {
        self.toolName = toolName
        self.toolInput = toolInput
        self.toolUseId = toolUseId
    }

    /// The exact-match permission rule to persist when the user taps "Always".
    /// Best-effort: worst case it only matches this exact invocation again.
    public var alwaysRule: String {
        if let t = toolInput?.target, !t.isEmpty { return "\(toolName)(\(t))" }
        return toolName
    }
}

/// What a tool is doing right now, for the activity line.
public struct Activity: Equatable {
    public let toolName: String
    public let target: String?
    public let startedAt: Date

    public init(toolName: String, target: String?, startedAt: Date = Date()) {
        self.toolName = toolName
        self.target = target
        self.startedAt = startedAt
    }
}

/// Everything the daemon knows about one live Claude Code session.
public final class Session {
    public let id: String
    public var cwd: String?
    public var transcriptPath: String?
    public var permissionMode: String?
    public var activity: Activity?
    public var pending: PendingPermission?
    public var lastActive: Date
    public let parser = UsageParser()

    public init(id: String, now: Date = Date()) {
        self.id = id
        self.lastActive = now
    }

    public var usage: Usage { parser.usage }
    public var isWorking: Bool { activity != nil }
    public var isWaiting: Bool { pending != nil }

    /// Short name for the session, from its working directory.
    public var name: String {
        guard let cwd, !cwd.isEmpty else { return String(id.prefix(6)) }
        return (cwd as NSString).lastPathComponent
    }
}
