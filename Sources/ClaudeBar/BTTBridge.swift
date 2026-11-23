import Foundation
import AppKit

/// Talks to BetterTouchTool over AppleScript — the one channel verified to work
/// on the target machine without a shared secret or the (often-disabled) HTTP
/// server. Used to nudge BTT to re-read our widget file and to publish a couple
/// of variables that BTT conditional groups can key on.
///
/// Refreshes are coalesced: many hook events can land in a burst, but the bar
/// only needs the latest state, so we debounce to avoid spawning an osascript
/// per event.
public final class BTTBridge {
    private let queue = DispatchQueue(label: "claudebar.btt")
    private var pendingPush: (uuid: String, text: String, bg: String)?
    private var pushScheduled = false
    private let debounce: TimeInterval = 0.12

    public init() {}

    /// Push the status widget's content straight to BTT by UUID. This is how
    /// robust presets drive a shell-script widget: the widget itself is an empty
    /// container (no self-running script that could error or fight us), and we
    /// set its text/background here. Coalesced — only the latest state matters.
    public func pushWidget(uuid: String, text: String, background: String) {
        queue.async { [self] in
            pendingPush = (uuid, text, background)
            guard !pushScheduled else { return }
            pushScheduled = true
            queue.asyncAfter(deadline: .now() + debounce) { [self] in
                let push = pendingPush
                pendingPush = nil
                pushScheduled = false
                guard let push else { return }
                let t = Self.escape(push.text)
                run("tell application \"BetterTouchTool\" to update_touch_bar_widget \"\(push.uuid)\" text \"\(t)\" background_color \"\(push.bg)\"")
            }
        }
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Publish a BTT string variable (e.g. claudebar_active) for conditional
    /// activation groups. Fire-and-forget.
    public func setVariable(_ name: String, _ value: String) {
        queue.async { [self] in
            let escaped = value.replacingOccurrences(of: "\"", with: "\\\"")
            run("tell application \"BetterTouchTool\" to set_persistent_string_variable \"\(name)\" to \"\(escaped)\"")
        }
    }

    /// Whether BTT is even running; the daemon degrades quietly if not.
    public var bttRunning: Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier?.contains("BetterTouchTool") == true
        }
    }

    private func run(_ script: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit() }
        catch { /* BTT not reachable — the self-refreshing widget still updates */ }
    }
}
