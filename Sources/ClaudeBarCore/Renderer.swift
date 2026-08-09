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

/// Turns the active session's state into a widget payload. Pure: same inputs,
/// same JSON, so it's unit-tested without a Touch Bar in sight.
public enum Renderer {
    // Colours as BTT "R,G,B,A" strings.
    static let neutralBG = "40,40,42,255"
    static let workingBG = "58,58,60,255"
    static let permissionBG = "150,95,20,255"   // amber
    static let dimText = "150,150,152,255"
    static let brightText = "255,255,255,255"
    static let coral = "217,119,87,255"

    public static func render(store: SessionStore, config: Config, now: Date = Date()) -> WidgetPayload {
        guard store.terminalFrontmost, let session = store.active else {
            // Not in Claude mode: a faint starburst, nothing shouting.
            return WidgetPayload(text: "✳", background_color: neutralBG, font_color: dimText)
        }

        let badge = store.count > 1 ? "✳\(store.count)" : "✳"

        if let pending = session.pending {
            let prompt = permissionPrompt(pending)
            return WidgetPayload(text: truncate("⚠ \(prompt)", 46),
                                 background_color: permissionBG,
                                 font_color: brightText)
        }

        var pieces: [String] = [badge]
        if let activity = session.activity {
            pieces.append(activityLabel(activity, now: now))
        } else {
            pieces.append("idle")
        }
        if config.showUsage, let meter = meterLabel(session, config: config) {
            pieces.append("· " + meter)
        }
        if let mode = modeLabel(session.permissionMode) {
            pieces.append("[\(mode)]")
        }

        let text = truncate(pieces.joined(separator: " "), 52)
        let bg = session.isWorking ? workingBG : neutralBG
        return WidgetPayload(text: text, background_color: bg, font_color: brightText)
    }

    // MARK: - Pieces

    public static func permissionPrompt(_ p: PendingPermission) -> String {
        if let target = p.toolInput?.target, !target.isEmpty {
            return "\(p.toolName): \(firstLine(target))"
        }
        return p.toolName
    }

    static func activityLabel(_ a: Activity, now: Date) -> String {
        let elapsed = elapsedLabel(since: a.startedAt, now: now)
        if let target = a.target, !target.isEmpty {
            return "\(a.toolName): \(firstLine(target)) · \(elapsed)"
        }
        return "\(a.toolName) · \(elapsed)"
    }

    /// Context-window percentage + estimated cost, e.g. "34% $0.12".
    public static func meterLabel(_ session: Session, config: Config) -> String? {
        let usage = session.usage
        guard usage.contextTokens > 0 else { return nil }
        let limit = Pricing.contextLimit(for: usage.model, overrides: config.pricingOverrides)
        let pct = Int((Double(usage.contextTokens) / Double(limit) * 100).rounded())
        var label = "\(pct)%"
        if let cost = Pricing.cost(usage, overrides: config.pricingOverrides), cost >= 0.005 {
            label += String(format: " $%.2f", cost)
        }
        return label
    }

    public static func modeLabel(_ mode: String?) -> String? {
        switch mode {
        case "plan": return "plan"
        case "acceptEdits", "auto": return "auto-edit"
        case "bypassPermissions", "dontAsk": return "yolo"
        default: return nil
        }
    }

    static func elapsedLabel(since start: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        if s < 60 { return "\(s)s" }
        return String(format: "%dm%02ds", s / 60, s % 60)
    }

    static func firstLine(_ s: String) -> String {
        s.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? s
    }

    static func truncate(_ s: String, _ max: Int) -> String {
        s.count <= max ? s : String(s.prefix(max - 1)) + "…"
    }
}
