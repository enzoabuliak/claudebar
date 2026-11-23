import XCTest
@testable import ClaudeBarCore

final class HookEventTests: XCTestCase {
    private func decode(_ json: String) throws -> HookEvent {
        try JSONDecoder().decode(HookEvent.self, from: Data(json.utf8))
    }

    func testDecodesPreToolUseWithToolInput() throws {
        let e = try decode(#"""
        {"hook_event_name":"PreToolUse","session_id":"s1","cwd":"/tmp/proj",
         "permission_mode":"default","tool_name":"Bash","tool_use_id":"t1",
         "tool_input":{"command":"npm test","description":"run tests"}}
        """#)
        XCTAssertEqual(e.hookEventName, "PreToolUse")
        XCTAssertEqual(e.toolName, "Bash")
        XCTAssertEqual(e.toolInput?.command, "npm test")
        XCTAssertEqual(e.toolInput?.target, "npm test")
    }

    func testToolInputTargetPrefersFileBasename() throws {
        let e = try decode(#"{"hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"/a/b/Usage.swift"}}"#)
        XCTAssertEqual(e.toolInput?.target, "Usage.swift")
    }

    func testPermissionRequestByType() throws {
        let e = try decode(#"{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"x"}"#)
        XCTAssertTrue(e.isPermissionRequest)
        let idle = try decode(#"{"hook_event_name":"Notification","notification_type":"idle_prompt","message":"x"}"#)
        XCTAssertFalse(idle.isPermissionRequest)
    }

    func testControlDetection() throws {
        let e = try decode(#"{"hook_event_name":"__claudebar_control","action":"allow","message":""}"#)
        XCTAssertTrue(e.isControl)
        XCTAssertEqual(e.controlAction, "allow")
    }
}

final class UsageParserTests: XCTestCase {
    private func writeTemp(_ text: String) -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
        try? text.data(using: .utf8)!.write(to: url)
        return url.path
    }

    private func append(_ path: String, _ text: String) {
        let h = try! FileHandle(forWritingTo: URL(fileURLWithPath: path))
        h.seekToEndOfFile(); h.write(text.data(using: .utf8)!); try? h.close()
    }

    func testContextIsLatestNotCumulative() {
        let line1 = #"{"type":"assistant","message":{"model":"claude-opus-5","usage":{"input_tokens":10,"cache_read_input_tokens":100,"cache_creation_input_tokens":0,"output_tokens":5}}}"#
        let line2 = #"{"type":"assistant","message":{"model":"claude-opus-5","usage":{"input_tokens":20,"cache_read_input_tokens":200,"cache_creation_input_tokens":0,"output_tokens":7}}}"#
        let path = writeTemp(line1 + "\n" + line2 + "\n")
        let p = UsageParser(); p.watch(path: path); p.poll()
        // Context = latest message input side (20+200), not the sum of both.
        XCTAssertEqual(p.usage.contextTokens, 220)
        // Cumulative output still sums.
        XCTAssertEqual(p.usage.outputTotal, 12)
        XCTAssertEqual(p.usage.model, "claude-opus-5")
    }

    func testMidLineWriteIsNotLost() {
        let full = #"{"type":"assistant","message":{"model":"m","usage":{"input_tokens":50,"output_tokens":3}}}"#
        let path = writeTemp("")
        // First poll sees only half a line (no trailing newline yet).
        append(path, String(full.prefix(full.count / 2)))
        let p = UsageParser(); p.watch(path: path)
        XCTAssertFalse(p.poll())
        XCTAssertEqual(p.usage.contextTokens, 0)
        // The rest arrives with a newline; the whole record is now counted once.
        append(path, String(full.suffix(full.count - full.count / 2)) + "\n")
        XCTAssertTrue(p.poll())
        XCTAssertEqual(p.usage.contextTokens, 50)
        XCTAssertEqual(p.usage.outputTotal, 3)
    }
}

final class PricingTests: XCTestCase {
    func testModelSubstringMatch() {
        XCTAssertEqual(Pricing.contextLimit(for: "claude-opus-5"), 200_000)
        XCTAssertNotNil(Pricing.pricing(for: "claude-sonnet-5"))
        XCTAssertNil(Pricing.pricing(for: "gpt-4"))
    }

    func testCost() {
        var u = Usage()
        u.model = "claude-opus-5"
        u.inputTotal = 1_000_000        // $15
        u.outputTotal = 1_000_000       // $75
        let cost = Pricing.cost(u)!
        XCTAssertEqual(cost, 90.0, accuracy: 0.001)
    }
}

final class SessionStoreTests: XCTestCase {
    func testWaitingSessionWinsActive() {
        let store = SessionStore()
        store.terminalFrontmost = true
        store.apply(HookEvent(hookEventName: "SessionStart", sessionId: "a"), now: Date(timeIntervalSince1970: 1))
        store.apply(HookEvent(hookEventName: "SessionStart", sessionId: "b"), now: Date(timeIntervalSince1970: 2))
        // b is most recent, but a is waiting on a permission → a wins.
        store.apply(HookEvent(hookEventName: "PermissionRequest", sessionId: "a", toolName: "Bash",
                              toolInput: ToolInput(command: "rm -rf x"), toolUseId: "t"),
                    now: Date(timeIntervalSince1970: 3))
        store.apply(HookEvent(hookEventName: "PreToolUse", sessionId: "b", toolName: "Read"),
                    now: Date(timeIntervalSince1970: 4))
        XCTAssertEqual(store.active?.id, "a")
    }

    func testActivityClearedByPost() {
        let store = SessionStore()
        store.apply(HookEvent(hookEventName: "PreToolUse", sessionId: "a", toolName: "Bash",
                              toolInput: ToolInput(command: "ls")))
        XCTAssertTrue(store.sessions["a"]!.isWorking)
        store.apply(HookEvent(hookEventName: "PostToolUse", sessionId: "a", toolName: "Bash"))
        XCTAssertFalse(store.sessions["a"]!.isWorking)
    }

    func testSessionEndRemoves() {
        let store = SessionStore()
        store.apply(HookEvent(hookEventName: "SessionStart", sessionId: "a"))
        store.apply(HookEvent(hookEventName: "SessionEnd", sessionId: "a"))
        XCTAssertTrue(store.isEmpty)
    }

    func testCycleSwitchesActive() {
        let store = SessionStore()
        store.terminalFrontmost = true
        store.apply(HookEvent(hookEventName: "SessionStart", sessionId: "a"), now: Date(timeIntervalSince1970: 1))
        store.apply(HookEvent(hookEventName: "SessionStart", sessionId: "b"), now: Date(timeIntervalSince1970: 2))
        let first = store.active?.id
        store.cycle()
        XCTAssertNotEqual(store.active?.id, first)
    }
}

final class RendererTests: XCTestCase {
    func testShowsLimitsWithNoSession() {
        let store = SessionStore()
        let limits = UsageLimits(fiveHour: .init(usedPercentage: 64), sevenDay: .init(usedPercentage: 23))
        XCTAssertEqual(Renderer.render(store: store, config: Config(), limits: limits).text, "5h 64% · wk 23%")
    }

    func testPlaceholderUntilALimitsReportArrives() {
        let p = Renderer.render(store: SessionStore(), config: Config(), limits: nil)
        XCTAssertEqual(p.text, "5h – · wk –")
        XCTAssertEqual(p.font_color, Renderer.dimText)
    }

    func testPermissionPromptRendered() {
        let store = SessionStore()
        store.terminalFrontmost = true
        store.apply(HookEvent(hookEventName: "PermissionRequest", sessionId: "a", toolName: "Bash",
                              toolInput: ToolInput(command: "npm test"), toolUseId: "t"))
        let p = Renderer.render(store: store, config: Config())
        XCTAssertTrue(p.text.contains("Bash"))
        XCTAssertTrue(p.text.contains("npm test"))
        XCTAssertEqual(p.background_color, Renderer.permissionBG)
    }

    func testWorkingSessionStillShowsOnlyLimits() {
        let store = SessionStore()
        store.terminalFrontmost = true
        store.apply(HookEvent(hookEventName: "PreToolUse", sessionId: "a", toolName: "Bash",
                              toolInput: ToolInput(command: "make")), now: Date())
        let limits = UsageLimits(fiveHour: .init(usedPercentage: 64), sevenDay: .init(usedPercentage: 23))
        let first = Renderer.render(store: store, config: Config(), limits: limits)
        XCTAssertEqual(first.text, "5h 64% · wk 23%")
        // Nothing time-dependent: rendering again later yields the identical widget.
        XCTAssertEqual(Renderer.render(store: store, config: Config(), limits: limits,
                                       now: Date().addingTimeInterval(30)), first)
    }

    func testStatusTextIsBoundedSoButtonsStayOnTheBar() {
        let store = SessionStore()
        store.terminalFrontmost = true
        let long = String(repeating: "x", count: 200)
        store.apply(HookEvent(hookEventName: "PermissionRequest", sessionId: "a", toolName: "Bash",
                              toolInput: ToolInput(command: long), toolUseId: "t"))
        XCTAssertLessThanOrEqual(Renderer.render(store: store, config: Config()).text.count,
                                 Renderer.maxStatusChars)
    }

    func testPushGateSkipsUnchangedPayloadsUntilHeartbeat() {
        var gate = WidgetPushGate(heartbeat: 60)
        let a = WidgetPayload(text: "✳", background_color: "1,1,1,255", font_color: "2,2,2,255")
        let b = WidgetPayload(text: "✳ Bash: ls", background_color: "1,1,1,255", font_color: "2,2,2,255")
        let t0 = Date()
        XCTAssertTrue(gate.shouldPush(a, now: t0))                              // first push always goes
        XCTAssertFalse(gate.shouldPush(a, now: t0.addingTimeInterval(2)))       // same, a poll tick later
        XCTAssertFalse(gate.shouldPush(a, now: t0.addingTimeInterval(30)))
        XCTAssertTrue(gate.shouldPush(b, now: t0.addingTimeInterval(31)))       // real change goes
        XCTAssertFalse(gate.shouldPush(b, now: t0.addingTimeInterval(40)))
        XCTAssertTrue(gate.shouldPush(b, now: t0.addingTimeInterval(95)))       // heartbeat re-sends
    }

}

final class UsageLimitsTests: XCTestCase {
    private func parse(_ s: String) -> UsageLimits? { UsageLimits(json: Data(s.utf8)) }

    func testParsesClaudeCodeRateLimits() throws {
        let l = try XCTUnwrap(parse(#"{"five_hour":{"used_percentage":64.4,"resets_at":1795000000},"seven_day":{"used_percentage":23,"resets_at":1795500000}}"#))
        XCTAssertEqual(l.fiveHour?.usedPercentage, 64.4)
        XCTAssertEqual(l.sevenDay?.resetsAt, Date(timeIntervalSince1970: 1795500000))
        XCTAssertEqual(l.label(now: Date(timeIntervalSince1970: 1794000000)), "5h 64% · wk 23%")
    }

    func testMissingWindowReadsDash() throws {
        let l = try XCTUnwrap(parse(#"{"five_hour":{"used_percentage":10,"resets_at":1795000000}}"#))
        XCTAssertEqual(l.label(now: Date(timeIntervalSince1970: 1794000000)), "5h 10% · wk –")
    }

    func testWindowPastItsResetStartedOver() throws {
        let l = try XCTUnwrap(parse(#"{"five_hour":{"used_percentage":97,"resets_at":1000},"seven_day":{"used_percentage":40,"resets_at":9999999999}}"#))
        XCTAssertEqual(l.label(now: Date(timeIntervalSince1970: 2000)), "5h 0% · wk 40%")
    }

    func testAcceptsMillisecondsAndISOResetTimes() throws {
        let ms = try XCTUnwrap(parse(#"{"five_hour":{"used_percentage":1,"resets_at":1795000000000}}"#))
        XCTAssertEqual(ms.fiveHour?.resetsAt, Date(timeIntervalSince1970: 1795000000))
        let iso = try XCTUnwrap(parse(#"{"five_hour":{"used_percentage":1,"resets_at":"2026-11-23T08:10:00Z"}}"#))
        XCTAssertNotNil(iso.fiveHour?.resetsAt)
    }

    func testRejectsPayloadsWithNoUsableWindow() {
        XCTAssertNil(parse("{}"))
        XCTAssertNil(parse("not json"))
        XCTAssertNil(parse(#"{"five_hour":{"resets_at":1}}"#))
    }

    func testReaderReparsesOnlyWhenTheFileChanges() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let reader = UsageLimitsReader(url: url)
        XCTAssertNil(reader.current())                                   // no file yet
        try Data(#"{"five_hour":{"used_percentage":5,"resets_at":9999999999}}"#.utf8).write(to: url)
        XCTAssertEqual(reader.current()?.fiveHour?.usedPercentage, 5)
        try Data(#"{"five_hour":{"used_percentage":6,"resets_at":9999999999}}"#.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        XCTAssertEqual(reader.current()?.fiveHour?.usedPercentage, 6)    // picked up the change
    }
}

final class PermissionDecisionTests: XCTestCase {
    func testAllowEncoding() {
        let json = PermissionDecision.allow.hookOutputJSON()
        let obj = try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        let hso = obj["hookSpecificOutput"] as! [String: Any]
        XCTAssertEqual(hso["hookEventName"] as? String, "PermissionRequest")
        let decision = hso["decision"] as! [String: Any]
        XCTAssertEqual(decision["behavior"] as? String, "allow")
        XCTAssertNil(decision["permissionRules"])
    }

    func testAlwaysEmitsRule() {
        let d = PermissionDecision.always(rule: "Bash(npm test)")
        let obj = try! JSONSerialization.jsonObject(with: Data(d.hookOutputJSON().utf8)) as! [String: Any]
        let decision = (obj["hookSpecificOutput"] as! [String: Any])["decision"] as! [String: Any]
        XCTAssertEqual(decision["behavior"] as? String, "allow")
        XCTAssertEqual((decision["permissionRules"] as? [String])?.first, "Bash(npm test)")
    }

    func testFromActionBuildsAlwaysRuleFromPending() {
        let pending = PendingPermission(toolName: "Bash", toolInput: ToolInput(command: "npm test"), toolUseId: "t")
        let d = PermissionDecision.from(action: "always", pending: pending)
        XCTAssertEqual(d, .always(rule: "Bash(npm test)"))
    }
}

final class ProjectCommandsTests: XCTestCase {
    func testReadsProjectCommands() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cmds = root.appendingPathComponent(".claude/commands")
        try FileManager.default.createDirectory(at: cmds, withIntermediateDirectories: true)
        try "x".write(to: cmds.appendingPathComponent("deploy.md"), atomically: true, encoding: .utf8)
        try "x".write(to: cmds.appendingPathComponent("test.md"), atomically: true, encoding: .utf8)
        let found = ProjectCommands.commands(cwd: root.path)
        XCTAssertTrue(found.contains("/deploy"))
        XCTAssertTrue(found.contains("/test"))
    }
}

final class ConfigTests: XCTestCase {
    func testSkillButtonAcceptsStringOrObject() throws {
        let json = #"{"skills":["/a",{"label":"Rev","command":"/code-review"}]}"#
        let cfg = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        XCTAssertEqual(cfg.skills[0], SkillButton(label: "/a", command: "/a"))
        XCTAssertEqual(cfg.skills[1], SkillButton(label: "Rev", command: "/code-review"))
    }

    func testDefaultsWhenKeysOmitted() throws {
        let cfg = try JSONDecoder().decode(Config.self, from: Data("{}".utf8))
        XCTAssertTrue(cfg.showUsage)
        XCTAssertFalse(cfg.terminalBundleIDs.isEmpty)
    }
}
