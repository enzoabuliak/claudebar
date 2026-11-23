import AppKit
import ClaudeBarCore

/// The daemon. It never draws the Touch Bar — BetterTouchTool does. This wires:
///  - hook events (over the unix socket) into a SessionStore
///  - the store's active session into widget.json, pushed to BTT for rendering
///  - button taps (control messages) into permission answers and keystrokes
///  - a menu bar item for status and quitting
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var config = Config.load()
    private let store = SessionStore()
    private let btt = BTTBridge()

    private var socketServer: HookSocketServer?
    private var statusItem: NSStatusItem?
    private var pollTimer: Timer?
    private var configMTime: Date?
    /// Last value pushed for the `claudebar_active` BTT variable, so we only set
    /// it when it actually changes (the conditional group re-evaluates on every
    /// change — spamming it would flicker the bar).
    private var lastActiveVar: String?
    /// Skips pushes that wouldn't change what the widget shows, so the bar
    /// doesn't redraw every poll tick.
    private var pushGate = WidgetPushGate()
    /// Plan usage limits (5-hour / weekly), written by the status-line command.
    private let limitsReader = UsageLimitsReader(url: Config.usageFile)

    /// Blocked PermissionRequest hooks, keyed by session id, each held open
    /// until the user answers or we time out.
    private struct PendingHook {
        let connection: HookConnection
        let request: PendingPermission
        let timeout: DispatchWorkItem
    }
    private var pendingHooks: [String: PendingHook] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBarItem()
        KeySender.ensureTrusted()

        try? FileManager.default.createDirectory(at: Config.directory, withIntermediateDirectories: true)
        recordConfigMTime()
        render()   // push initial content to the widget immediately

        let server = HookSocketServer(path: Config.socketPath) { [weak self] event, conn in
            DispatchQueue.main.async { self?.handle(event, conn) }
        }
        do { try server.start(); socketServer = server }
        catch { NSLog("ClaudeBar: could not open hook socket — \(error.localizedDescription)") }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(frontmostAppChanged(_:)),
                           name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if let front = NSWorkspace.shared.frontmostApplication {
            store.terminalFrontmost = isTerminal(front)
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: config.pollInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    // MARK: - Events

    private func handle(_ event: HookEvent, _ conn: HookConnection) {
        if event.isControl {
            handleControl(event, conn)
            return
        }

        let isBlockingPermission = event.hookEventName == "PermissionRequest"
        store.apply(event)

        if isBlockingPermission, let sid = event.sessionId, let session = store.sessions[sid],
           let pending = session.pending {
            holdPermission(sessionId: sid, request: pending, conn: conn)
        } else {
            conn.close()   // fire-and-forget
        }

        // A resolved turn (Notification-fallback path) may have cleared a prompt.
        if ["Stop", "UserPromptSubmit", "SessionEnd"].contains(event.hookEventName),
           let sid = event.sessionId {
            resolvePending(sessionId: sid, decision: nil)
        }

        render()
    }

    private func handleControl(_ event: HookEvent, _ conn: HookConnection) {
        defer { conn.close(); render() }
        guard let action = event.controlAction else { return }
        switch action {
        case "allow", "deny", "always":
            guard let session = store.active else { return }
            let decision = PermissionDecision.from(action: action, pending: session.pending)
            resolvePending(sessionId: session.id, decision: decision)
            store.clearPending(sessionId: session.id)
        case "interrupt":
            KeySender.tap(KeySender.escape)
        case "skip":
            KeySender.type("claude --dangerously-skip-permissions")   // not submitted, on purpose
        case "skill":
            if let text = event.message, !text.isEmpty { KeySender.type(text, pressReturn: true) }
        case "switch":
            store.cycle()
        default:
            break
        }
    }

    // MARK: - Permission holding

    private func holdPermission(sessionId: String, request: PendingPermission, conn: HookConnection) {
        // Replace any stale hold for this session.
        pendingHooks[sessionId]?.timeout.cancel()
        pendingHooks[sessionId]?.connection.close()

        let timeout = DispatchWorkItem { [weak self] in
            self?.resolvePending(sessionId: sessionId, decision: nil)  // fall back to Claude's own prompt
            self?.store.clearPending(sessionId: sessionId)
            self?.render()
        }
        pendingHooks[sessionId] = PendingHook(connection: conn, request: request, timeout: timeout)
        DispatchQueue.main.asyncAfter(deadline: .now() + config.permissionTimeout, execute: timeout)
    }

    /// Answer (or release) a held hook. `nil` decision → empty reply, so Claude
    /// falls back to its own prompt.
    private func resolvePending(sessionId: String, decision: PermissionDecision?) {
        guard let held = pendingHooks.removeValue(forKey: sessionId) else { return }
        held.timeout.cancel()
        if let decision {
            held.connection.reply(decision.hookOutputJSON())
        } else {
            held.connection.close()
        }
    }

    // MARK: - Rendering

    private func tick() {
        reloadConfigIfChanged()
        for session in store.sessions.values { session.parser.poll() }
        // Polling the transcript can change the meter, so re-render; the push
        // gate in render() drops the update unless the widget text really changed.
        render()
    }

    private func render() {
        let payload = Renderer.render(store: store, config: config, limits: limitsReader.current())
        if pushGate.shouldPush(payload) {
            // widget.json is a fallback for a cat-based widget; the push below
            // (see BTTBridge.pushWidget) is what actually drives the bar.
            try? payload.jsonString().data(using: .utf8)?.write(to: Config.widgetFile, options: .atomic)
            btt.pushWidget(uuid: config.statusWidgetUUID,
                           text: payload.text,
                           background: payload.background_color)
            writeSkills()
        }
        let active = (store.terminalFrontmost && !store.isEmpty) ? "1" : "0"
        if active != lastActiveVar {
            lastActiveVar = active
            btt.setVariable("claudebar_active", active)   // drives the conditional group
        }
    }

    /// Publish the active repo's slash commands for an optional advanced widget.
    private func writeSkills() {
        guard config.readProjectCommands else { return }
        let cmds = ProjectCommands.commands(cwd: store.active?.cwd)
        let url = Config.directory.appendingPathComponent("skills.json")
        try? JSONSerialization.data(withJSONObject: cmds).write(to: url, options: .atomic)
    }

    // MARK: - Frontmost tracking

    @objc private func frontmostAppChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        store.terminalFrontmost = isTerminal(app)
        render()
    }

    private func isTerminal(_ app: NSRunningApplication) -> Bool {
        guard let id = app.bundleIdentifier else { return false }
        return config.terminalBundleIDs.contains(id)
    }

    // MARK: - Config hot-reload

    private func recordConfigMTime() {
        configMTime = (try? FileManager.default.attributesOfItem(atPath: Config.configFile.path)[.modificationDate]) as? Date
    }

    private func reloadConfigIfChanged() {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: Config.configFile.path)[.modificationDate]) as? Date
        guard mtime != configMTime else { return }
        configMTime = mtime
        config = Config.load()
    }

    // MARK: - Menu bar

    private func setUpMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "✳"
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "ClaudeBar — bridging Claude Code into BetterTouchTool",
                                action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        let openConfig = NSMenuItem(title: "Open Config Folder", action: #selector(openConfigFolder), keyEquivalent: "")
        openConfig.target = self
        menu.addItem(openConfig)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit ClaudeBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func openConfigFolder() { NSWorkspace.shared.open(Config.directory) }
}
