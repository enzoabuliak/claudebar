import Foundation

/// Discovers a repo's slash commands so the skill buttons can change per
/// project. Claude Code reads `.claude/commands/*.md` (and `*.md` in
/// subfolders, namespaced) from the working directory; we mirror that, plus the
/// user-level `~/.claude/commands`.
public enum ProjectCommands {
    /// Slash-command names available in `cwd`, e.g. ["/deploy", "/test"].
    /// Project commands first, then user-level ones not already shadowed.
    public static func commands(cwd: String?, fileManager: FileManager = .default) -> [String] {
        var seen = Set<String>()
        var result: [String] = []

        func collect(_ base: URL) {
            let dir = base.appendingPathComponent(".claude/commands", isDirectory: true)
            guard let items = try? fileManager.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil) else { return }
            for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where url.pathExtension == "md" {
                let name = "/" + url.deletingPathExtension().lastPathComponent
                if seen.insert(name).inserted { result.append(name) }
            }
        }

        if let cwd, !cwd.isEmpty { collect(URL(fileURLWithPath: cwd)) }
        collect(fileManager.homeDirectoryForCurrentUser)
        return result
    }
}
