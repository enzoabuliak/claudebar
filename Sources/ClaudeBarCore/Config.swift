import Foundation

/// A one-tap shortcut button. Accepts either a bare string in config.json
/// (label == command) or a `{ "label": …, "command": … }` object so the button
/// text can differ from what gets typed.
public struct SkillButton: Equatable {
    public var label: String
    public var command: String

    public init(label: String, command: String) {
        self.label = label
        self.command = command
    }
}

extension SkillButton: Decodable {
    private enum CodingKeys: String, CodingKey { case label, command }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let s = try? single.decode(String.self) {
            self.init(label: s, command: s)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let command = try c.decode(String.self, forKey: .command)
        let label = try c.decodeIfPresent(String.self, forKey: .label) ?? command
        self.init(label: label, command: command)
    }
}

/// A pricing override entry in config.json, keyed by a model-id substring.
public struct PricingOverride: Decodable {
    public let inputPerM: Double
    public let outputPerM: Double
    public let cacheReadPerM: Double
    public let cacheWritePerM: Double
    public let contextLimit: Int

    private enum CodingKeys: String, CodingKey {
        case inputPerM = "input_per_m"
        case outputPerM = "output_per_m"
        case cacheReadPerM = "cache_read_per_m"
        case cacheWritePerM = "cache_write_per_m"
        case contextLimit = "context_limit"
    }
}

/// User-editable settings, loaded from ~/.claudebar/config.json. Everything has
/// a sensible default so the file is optional.
public struct Config: Decodable {
    /// Slash commands (or any text) exposed as one-tap shortcut buttons.
    public var skills: [SkillButton] = [
        SkillButton(label: "/review", command: "/code-review"),
        SkillButton(label: "/simplify", command: "/simplify"),
        SkillButton(label: "/init", command: "/init"),
    ]

    /// Apps that count as "a terminal running Claude Code". The bar only shows
    /// Claude content while one of these is frontmost.
    public var terminalBundleIDs: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "org.alacritty",
        "co.zeit.hyper",
        "com.anthropic.claudefordesktop",
        "com.anthropic.claude-code",
    ]

    public var showUsage: Bool = true
    public var offerSkipPermissions: Bool = true

    /// Pull `.claude/commands/*` from the active session's repo so the skill
    /// buttons change per project.
    public var readProjectCommands: Bool = true

    /// How often the daemon re-reads transcripts and refreshes the widget (s).
    public var pollInterval: Double = 2.0

    /// How long a permission prompt waits for a tap before falling back to
    /// Claude's own prompt (s).
    public var permissionTimeout: Double = 90.0

    /// BTT UUID of the status script widget the daemon refreshes on change.
    public var statusWidgetUUID: String = Config.defaultStatusWidgetUUID

    /// Pricing overrides keyed by model-id substring (e.g. "opus").
    public var pricingOverridesRaw: [String: PricingOverride] = [:]

    public var pricingOverrides: [String: ModelPricing] {
        pricingOverridesRaw.mapValues {
            ModelPricing(inputPerM: $0.inputPerM, outputPerM: $0.outputPerM,
                         cacheReadPerM: $0.cacheReadPerM, cacheWritePerM: $0.cacheWritePerM,
                         contextLimit: $0.contextLimit)
        }
    }

    // MARK: - Paths (shared with the relay + helper by convention)

    public static let defaultStatusWidgetUUID = "C1A0DEBA-1000-4000-A000-000000000001"

    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claudebar", isDirectory: true)
    }

    public static var socketPath: String { directory.appendingPathComponent("claudebar.sock").path }
    public static var widgetFile: URL { directory.appendingPathComponent("widget.json") }
    /// Plan usage limits, written by the Claude Code status-line command.
    public static var usageFile: URL { directory.appendingPathComponent("usage.json") }
    public static var configFile: URL { directory.appendingPathComponent("config.json") }

    public static func load() -> Config {
        guard let data = try? Data(contentsOf: configFile),
              let config = try? JSONDecoder().decode(Config.self, from: data)
        else {
            return Config()
        }
        return config
    }

    // Let people omit keys they don't care about.
    private enum CodingKeys: String, CodingKey {
        case skills, terminalBundleIDs, showUsage, offerSkipPermissions
        case readProjectCommands, pollInterval, permissionTimeout, statusWidgetUUID
        case pricingOverridesRaw = "pricing"
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        skills = try c.decodeIfPresent([SkillButton].self, forKey: .skills) ?? d.skills
        terminalBundleIDs = try c.decodeIfPresent([String].self, forKey: .terminalBundleIDs) ?? d.terminalBundleIDs
        showUsage = try c.decodeIfPresent(Bool.self, forKey: .showUsage) ?? d.showUsage
        offerSkipPermissions = try c.decodeIfPresent(Bool.self, forKey: .offerSkipPermissions) ?? d.offerSkipPermissions
        readProjectCommands = try c.decodeIfPresent(Bool.self, forKey: .readProjectCommands) ?? d.readProjectCommands
        pollInterval = try c.decodeIfPresent(Double.self, forKey: .pollInterval) ?? d.pollInterval
        permissionTimeout = try c.decodeIfPresent(Double.self, forKey: .permissionTimeout) ?? d.permissionTimeout
        statusWidgetUUID = try c.decodeIfPresent(String.self, forKey: .statusWidgetUUID) ?? d.statusWidgetUUID
        pricingOverridesRaw = try c.decodeIfPresent([String: PricingOverride].self, forKey: .pricingOverridesRaw) ?? d.pricingOverridesRaw
    }
}
