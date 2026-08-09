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
    private var pendingRefreshUUIDs: Set<String> = []
    private var refreshScheduled = false
    private let debounce: TimeInterval = 0.12

    public init() {}

    /// Ask BTT to re-run the script for a widget (picks up the new widget.json).
    public func refreshWidget(uuid: String) {
        queue.async { [self] in
            pendingRefreshUUIDs.insert(uuid)
            guard !refreshScheduled else { return }
            refreshScheduled = true
            queue.asyncAfter(deadline: .now() + debounce) { [self] in
                let uuids = pendingRefreshUUIDs
                pendingRefreshUUIDs.removeAll()
                refreshScheduled = false
                for uuid in uuids {
                    run("tell application \"BetterTouchTool\" to refresh_widget \"\(uuid)\"")
                }
            }
        }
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
