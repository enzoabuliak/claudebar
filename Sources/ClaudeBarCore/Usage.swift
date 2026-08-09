import Foundation

/// Token usage for one session, parsed from the transcript JSONL that Claude
/// Code writes. Two very different numbers live here and must not be confused:
///
///   - `contextTokens`: the size of the *current* context window — the latest
///     assistant message's input side (fresh + cache read + cache creation).
///     This is what a "context used" meter should show. It goes up and down.
///   - the cumulative `*Total` buckets: every token ever billed on this session,
///     used only to estimate cost. These only ever grow.
///
/// 0.1.0 summed the per-message input tokens and showed that as "usage", which
/// conflated the two and inflated fast. We keep them separate.
public struct Usage: Equatable {
    /// Current context-window occupancy (latest assistant message, input side).
    public var contextTokens: Int = 0
    /// The model id from the latest assistant message, for pricing + limits.
    public var model: String?

    // Cumulative, for cost.
    public var inputTotal: Int = 0
    public var outputTotal: Int = 0
    public var cacheReadTotal: Int = 0
    public var cacheWriteTotal: Int = 0

    public init() {}

    /// Fold one parsed assistant `usage` object into the totals and set the
    /// current context size from it (callers feed messages in file order, so
    /// the last one wins for `contextTokens`).
    public mutating func apply(usage: [String: Any], model: String?) {
        let input = usage["input_tokens"] as? Int ?? 0
        let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
        let cacheWrite = usage["cache_creation_input_tokens"] as? Int ?? 0
        let output = usage["output_tokens"] as? Int ?? 0

        contextTokens = input + cacheRead + cacheWrite
        if let model { self.model = model }

        inputTotal += input
        outputTotal += output
        cacheReadTotal += cacheRead
        cacheWriteTotal += cacheWrite
    }
}

/// Tails a transcript file, advancing only over whole lines so a poll that
/// lands mid-write never drops a record. Pure and synchronous — the daemon
/// drives it on a timer; tests drive it directly.
public final class UsageParser {
    public private(set) var usage = Usage()
    private var readOffset: UInt64 = 0
    private var carry = Data()   // bytes after the last newline, re-read next time
    private var url: URL?

    public init() {}

    /// Point at a transcript. A different path resets all state.
    public func watch(path: String) {
        let newURL = URL(fileURLWithPath: path)
        if newURL != url {
            url = newURL
            readOffset = 0
            carry = Data()
            usage = Usage()
        }
    }

    /// Read whatever has been appended since last time and update `usage`.
    /// Returns true if anything changed. Safe to call repeatedly.
    @discardableResult
    public func poll() -> Bool {
        guard let url, let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }

        try? handle.seek(toOffset: readOffset)
        let fresh = (try? handle.readToEnd()) ?? Data()
        guard !fresh.isEmpty else { return false }
        readOffset += UInt64(fresh.count)

        var buffer = carry
        buffer.append(fresh)

        // Only consume up to the last newline; keep the tail for next poll so a
        // half-written final line isn't parsed and then lost.
        guard let lastNL = buffer.lastIndex(of: 0x0A) else {
            carry = buffer
            return false
        }
        let complete = buffer[..<lastNL]
        carry = Data(buffer[buffer.index(after: lastNL)...])

        var changed = false
        for line in complete.split(separator: 0x0A) where !line.isEmpty {
            if applyLine(Data(line)) { changed = true }
        }
        return changed
    }

    /// Parse one JSONL record; fold it in if it's an assistant message with usage.
    @discardableResult
    func applyLine(_ line: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              obj["type"] as? String == "assistant",
              let message = obj["message"] as? [String: Any],
              let usageObj = message["usage"] as? [String: Any] else { return false }
        usage.apply(usage: usageObj, model: message["model"] as? String)
        return true
    }
}

public enum TokenFormat {
    /// Compact token count, e.g. 41000 -> "41k", 2_300_000 -> "2.3M".
    public static func compact(_ n: Int) -> String {
        switch n {
        case ..<1_000: return "\(n)"
        case ..<1_000_000: return String(format: "%.1fk", Double(n) / 1_000)
        default: return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }
}
