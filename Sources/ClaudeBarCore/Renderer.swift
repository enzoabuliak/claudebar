import Foundation

/// The payload a BTT script widget reads: BTT parses this JSON to set the
/// widget's text, background and font colour. Written to `widget.json`; the
/// widget's shell script is just `cat widget.json`.
public struct WidgetPayload: Equatable, Encodable {
    public var text: String
    public var background_color: String
    public var font_color: String

    enum CodingKeys: String, CodingKey {
        case text, background_color, font_color
    }

    public func jsonString() -> String {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(self),
              let s = String(data: data, encoding: .utf8) else {
            return "{\"text\":\"✳\"}"
        }
        return s
    }
}

/// Decides whether a payload needs to be sent to BetterTouchTool. Every update
/// makes BTT redraw the widget, so an unchanged payload is skipped. A slow
/// heartbeat re-sends it anyway, so a BTT restart (which forgets pushed text)
/// recovers on its own.
public struct WidgetPushGate {
    public let heartbeat: TimeInterval
    private var last: WidgetPayload?
    private var lastSent: Date?

    public init(heartbeat: TimeInterval = 60) {
        self.heartbeat = heartbeat
    }

    public mutating func shouldPush(_ payload: WidgetPayload, now: Date = Date()) -> Bool {
        if let last, let lastSent, last == payload, now.timeIntervalSince(lastSent) < heartbeat {
            return false
        }
        last = payload
        lastSent = now
        return true
    }
}

/// Turns the active session's state into a widget payload. Pure: same inputs,
/// same JSON, so it's unit-tested without a Touch Bar in sight.
public enum Renderer {
    // Colours as BTT "R,G,B,A" strings.
    static let neutralBG = "40,40,42,255"
    static let permissionBG = "150,95,20,255"   // amber
    static let dimText = "150,150,152,255"
    static let brightText = "255,255,255,255"
    static let coral = "217,119,87,255"

    /// The status widget is fixed-width on the bar, so its text is capped to fit.
    /// A long string would otherwise push ClaudeBar's buttons off the Touch Bar.
    public static let maxStatusChars = 24

    /// The widget shows the plan usage limits ("5h 64% · wk 23%") and nothing
    /// else, so it only changes when those numbers do. The one exception is a
    /// pending permission request: Allow / Deny would be blind taps without
    /// seeing what is being asked, so that takes over until it is answered.
    public static func render(store: SessionStore, config: Config,
                              limits: UsageLimits? = nil, now: Date = Date()) -> WidgetPayload {
        if store.terminalFrontmost, let pending = store.active?.pending {
            return WidgetPayload(text: truncate("⚠ \(permissionPrompt(pending))", maxStatusChars),
                                 background_color: permissionBG,
                                 font_color: brightText)
        }
        guard config.showUsage else {
            return WidgetPayload(text: "✳", background_color: neutralBG, font_color: dimText)
        }
        guard let limits else {
            // No session has reported limits yet.
            return WidgetPayload(text: UsageLimits().label(), background_color: neutralBG, font_color: dimText)
        }
        return WidgetPayload(text: limits.label(now: now), background_color: neutralBG, font_color: brightText)
    }

    // MARK: - Pieces

    public static func permissionPrompt(_ p: PendingPermission) -> String {
        if let target = p.toolInput?.target, !target.isEmpty {
            return "\(p.toolName): \(firstLine(target))"
        }
        return p.toolName
    }

    static func firstLine(_ s: String) -> String {
        s.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? s
    }

    static func truncate(_ s: String, _ max: Int) -> String {
        s.count <= max ? s : String(s.prefix(max - 1)) + "…"
    }
}
