import Foundation

/// Plan usage limits as Claude Code reports them (the numbers `/usage` shows):
/// how full the rolling 5-hour window and the weekly window are.
public struct UsageLimits: Equatable {
    public struct Window: Equatable {
        public var usedPercentage: Double
        public var resetsAt: Date?

        public init(usedPercentage: Double, resetsAt: Date? = nil) {
            self.usedPercentage = usedPercentage
            self.resetsAt = resetsAt
        }
    }

    public var fiveHour: Window?
    public var sevenDay: Window?

    public init(fiveHour: Window? = nil, sevenDay: Window? = nil) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
    }

    /// Parses the `rate_limits` object Claude Code passes to a status-line
    /// command: `{"five_hour": {"used_percentage": 64, "resets_at": 1795...}, "seven_day": {...}}`.
    /// Either window may be absent. Returns nil when neither is usable.
    public init?(json: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        let five = Self.window(root["five_hour"])
        let seven = Self.window(root["seven_day"])
        guard five != nil || seven != nil else { return nil }
        self.init(fiveHour: five, sevenDay: seven)
    }

    /// "5h 64% · wk 23%". A window whose reset time has passed has started over,
    /// so it reads 0%; a window we have no data for reads "–".
    public func label(now: Date = Date()) -> String {
        "5h \(Self.percent(fiveHour, now: now)) · wk \(Self.percent(sevenDay, now: now))"
    }

    private static func percent(_ window: Window?, now: Date) -> String {
        guard let window else { return "–" }
        if let reset = window.resetsAt, reset <= now { return "0%" }
        return "\(Int(min(max(window.usedPercentage, 0), 100).rounded()))%"
    }

    private static func window(_ raw: Any?) -> Window? {
        guard let dict = raw as? [String: Any],
              let used = (dict["used_percentage"] as? NSNumber)?.doubleValue else { return nil }
        return Window(usedPercentage: used, resetsAt: date(dict["resets_at"]))
    }

    /// `resets_at` is an epoch time; accept seconds, milliseconds, or ISO 8601.
    private static func date(_ raw: Any?) -> Date? {
        if let n = (raw as? NSNumber)?.doubleValue {
            return Date(timeIntervalSince1970: n > 100_000_000_000 ? n / 1000 : n)
        }
        if let s = raw as? String { return ISO8601DateFormatter().date(from: s) }
        return nil
    }
}

/// Reads `usage.json` (written by `bin/claudebar-statusline`) and re-parses it
/// only when the file actually changes, so polling it every tick is cheap.
public final class UsageLimitsReader {
    private let url: URL
    private var modified: Date?
    private var cached: UsageLimits?

    public init(url: URL) {
        self.url = url
    }

    public func current() -> UsageLimits? {
        let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if mtime != modified {
            modified = mtime
            cached = (try? Data(contentsOf: url)).flatMap { UsageLimits(json: $0) }
        }
        return cached
    }
}
