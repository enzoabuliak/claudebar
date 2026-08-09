import Foundation

/// A decision the user made on the Touch Bar, encoded as the JSON that a Claude
/// Code `PermissionRequest` hook writes to stdout to answer the prompt.
/// See: https://code.claude.com/docs/en/hooks
public enum PermissionDecision: Equatable {
    case allow
    case deny
    /// Allow this call and persist a rule so the same call isn't asked again.
    case always(rule: String)

    public var behavior: String {
        switch self {
        case .allow, .always: return "allow"
        case .deny: return "deny"
        }
    }

    /// The exact stdout payload for a PermissionRequest hook.
    public func hookOutputJSON() -> String {
        var decision: [String: Any] = ["behavior": behavior]
        if case let .always(rule) = self {
            decision["permissionRules"] = [rule]
        }
        let payload: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": decision,
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let s = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return s
    }

    /// Build a decision from a control verb sent by the `claudebar` helper.
    public static func from(action: String, pending: PendingPermission?) -> PermissionDecision? {
        switch action {
        case "allow": return .allow
        case "deny": return .deny
        case "always": return .always(rule: pending?.alwaysRule ?? (pending?.toolName ?? "*"))
        default: return nil
        }
    }
}
