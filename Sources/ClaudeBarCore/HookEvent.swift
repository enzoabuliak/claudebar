import Foundation

/// A subset of a tool call's input, pulled out for display and for building
/// "always allow" rules. Claude Code's `tool_input` is an arbitrary object;
/// we only reach for the handful of keys that name what a tool is about to do.
public struct ToolInput: Equatable {
    public var command: String?
    public var description: String?
    public var filePath: String?
    public var path: String?
    public var url: String?
    public var pattern: String?

    public init(command: String? = nil, description: String? = nil,
                filePath: String? = nil, path: String? = nil,
                url: String? = nil, pattern: String? = nil) {
        self.command = command
        self.description = description
        self.filePath = filePath
        self.path = path
        self.url = url
        self.pattern = pattern
    }

    /// A short human label for what the tool is operating on, if any.
    /// Prefers the concrete target (command, file, url) over the description.
    public var target: String? {
        if let command, !command.isEmpty { return command }
        if let filePath, !filePath.isEmpty { return (filePath as NSString).lastPathComponent }
        if let path, !path.isEmpty { return (path as NSString).lastPathComponent }
        if let url, !url.isEmpty { return url }
        if let pattern, !pattern.isEmpty { return pattern }
        return description
    }
}

extension ToolInput: Decodable {
    private enum CodingKeys: String, CodingKey {
        case command, description, url, pattern
        case filePath = "file_path"
        case path
    }

    public init(from decoder: Decoder) throws {
        // Lenient: tool_input keys vary per tool; take what's there, ignore the rest.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        command = try? c.decodeIfPresent(String.self, forKey: .command)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        pattern = try? c.decodeIfPresent(String.self, forKey: .pattern)
        filePath = try? c.decodeIfPresent(String.self, forKey: .filePath)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
    }
}

/// One event forwarded from a Claude Code hook. Claude Code pipes JSON to hook
/// commands on stdin; our relay forwards that JSON to the daemon's unix socket
/// untouched, so the fields here mirror the official hook input.
/// See: https://code.claude.com/docs/en/hooks
public struct HookEvent: Decodable {
    public let hookEventName: String
    public let sessionId: String?
    public let transcriptPath: String?
    public let cwd: String?
    public let permissionMode: String?

    // PreToolUse / PostToolUse / PermissionRequest
    public let toolName: String?
    public let toolInput: ToolInput?
    public let toolUseId: String?

    // Notification
    public let message: String?
    public let notificationType: String?

    // SessionStart
    public let source: String?

    // Control messages from the `claudebar` helper (button taps). Not a Claude
    // Code event — our own out-of-band channel over the same socket.
    public let controlAction: String?

    enum CodingKeys: String, CodingKey {
        case hookEventName = "hook_event_name"
        case sessionId = "session_id"
        case transcriptPath = "transcript_path"
        case cwd
        case permissionMode = "permission_mode"
        case toolName = "tool_name"
        case toolInput = "tool_input"
        case toolUseId = "tool_use_id"
        case message
        case notificationType = "notification_type"
        case source
        case controlAction = "action"
    }

    /// Sent by the `claudebar` helper when a Touch Bar button is tapped.
    public static let controlEventName = "__claudebar_control"

    public var isControl: Bool { hookEventName == HookEvent.controlEventName }

    /// True when this Notification is specifically a permission prompt. We key
    /// off `notification_type`, which is language-independent, and fall back to
    /// the old substring match only if the type is missing (older CLIs).
    public var isPermissionRequest: Bool {
        if hookEventName == "PermissionRequest" { return true }
        guard hookEventName == "Notification" else { return false }
        if let notificationType { return notificationType == "permission_prompt" }
        return message?.range(of: "permission", options: .caseInsensitive) != nil
    }

    public init(
        hookEventName: String, sessionId: String? = nil, transcriptPath: String? = nil,
        cwd: String? = nil, permissionMode: String? = nil, toolName: String? = nil,
        toolInput: ToolInput? = nil, toolUseId: String? = nil, message: String? = nil,
        notificationType: String? = nil, source: String? = nil, controlAction: String? = nil
    ) {
        self.hookEventName = hookEventName
        self.sessionId = sessionId
        self.transcriptPath = transcriptPath
        self.cwd = cwd
        self.permissionMode = permissionMode
        self.toolName = toolName
        self.toolInput = toolInput
        self.toolUseId = toolUseId
        self.message = message
        self.notificationType = notificationType
        self.source = source
        self.controlAction = controlAction
    }
}
