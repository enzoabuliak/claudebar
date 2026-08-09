import Foundation

/// Holds every live session and folds hook events into them. This replaces the
/// three globals in 0.1.0 (`activeSessions` set, one pending message, one usage
/// tracker) so multiple concurrent Claude sessions each keep their own state.
///
/// Not thread-safe by itself; the daemon funnels all events onto one queue.
public final class SessionStore {
    public private(set) var sessions: [String: Session] = [:]

    /// Set when the frontmost app is one of the configured terminals. The bar
    /// only shows Claude content while a terminal is up front.
    public var terminalFrontmost = false

    /// Explicit override from the session switcher; cleared when that session
    /// ends or a newer one starts demanding attention.
    private var pinnedSessionId: String?

    public init() {}

    public var isEmpty: Bool { sessions.isEmpty }
    public var count: Int { sessions.count }

    // MARK: - Applying events

    /// Fold one hook event into the store. Returns the session it touched, if any.
    @discardableResult
    public func apply(_ event: HookEvent, now: Date = Date()) -> Session? {
        guard let id = event.sessionId else { return nil }

        if event.hookEventName == "SessionEnd" {
            sessions[id]?.pending = nil
            sessions.removeValue(forKey: id)
            if pinnedSessionId == id { pinnedSessionId = nil }
            return nil
        }

        let session = sessions[id] ?? {
            let s = Session(id: id, now: now)
            sessions[id] = s
            return s
        }()

        session.lastActive = now
        if let cwd = event.cwd { session.cwd = cwd }
        if let mode = event.permissionMode { session.permissionMode = mode }
        if let transcript = event.transcriptPath {
            session.transcriptPath = transcript
            session.parser.watch(path: transcript)
        }

        switch event.hookEventName {
        case "SessionStart":
            session.activity = nil
            session.pending = nil

        case "PreToolUse":
            if let tool = event.toolName {
                session.activity = Activity(toolName: tool, target: event.toolInput?.target, startedAt: now)
            }

        case "PostToolUse", "PostToolUseFailure", "PostToolBatch":
            session.activity = nil

        case "PermissionRequest":
            if let tool = event.toolName {
                session.pending = PendingPermission(toolName: tool,
                                                    toolInput: event.toolInput,
                                                    toolUseId: event.toolUseId)
            }

        case "Notification" where event.isPermissionRequest:
            // Older CLIs only emit Notification; we can't answer those through a
            // decision channel, but we can still surface the prompt text.
            if session.pending == nil {
                session.pending = PendingPermission(toolName: event.message ?? "permission",
                                                    toolInput: nil, toolUseId: nil)
            }

        case "Stop", "UserPromptSubmit":
            session.activity = nil
            session.pending = nil

        default:
            break
        }

        return session
    }

    /// A session ended its pending permission (answered elsewhere). Clear it.
    public func clearPending(sessionId: String) {
        sessions[sessionId]?.pending = nil
    }

    // MARK: - Which session the bar shows

    public func pin(_ id: String) {
        if sessions[id] != nil { pinnedSessionId = id }
    }

    /// The session whose state the Touch Bar should display right now:
    ///   1. an explicit pin, if still valid;
    ///   2. otherwise any session waiting on the user (most recent wins);
    ///   3. otherwise the most-recently-active session.
    /// We can't know which terminal tab is frontmost, so "waiting first, then
    /// most-recent" is the honest heuristic — and answering is routed by
    /// tool_use_id regardless, so a wrong guess here never misroutes a decision.
    public var active: Session? {
        if let pinnedSessionId, let s = sessions[pinnedSessionId] { return s }
        let waiting = sessions.values.filter { $0.isWaiting }
        if let mostRecentWaiting = waiting.max(by: { $0.lastActive < $1.lastActive }) {
            return mostRecentWaiting
        }
        return sessions.values.max(by: { $0.lastActive < $1.lastActive })
    }

    /// Sessions ordered for the switcher: waiting first, then by recency.
    public var ordered: [Session] {
        sessions.values.sorted { a, b in
            if a.isWaiting != b.isWaiting { return a.isWaiting }
            return a.lastActive > b.lastActive
        }
    }

    /// Advance the active session to the next one (for the switcher button).
    public func cycle() {
        let list = ordered
        guard list.count > 1 else { return }
        let currentId = active?.id
        let idx = list.firstIndex { $0.id == currentId } ?? 0
        pinnedSessionId = list[(idx + 1) % list.count].id
    }
}
