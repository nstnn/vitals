/// Recognizes Claude Code sessions. This is the most fragile rule: it depends on how Claude
/// Code is installed and launched, so it lives alone here. When it stops matching, a session
/// falls through to the app or shell that started it; it never disappears.
///
/// Shapes seen on macOS 26 (Claude Code 2.1):
/// - Claude app: `Claude.app/Contents/MacOS/Claude` → `Claude.app/Contents/Helpers/disclaimer`
///   → `…/Application Support/Claude/claude-code…/claude.app/Contents/MacOS/claude`
///   → MCP servers (`node …`), shells, and the commands they run.
/// - Native installer, in a terminal: `~/.local/bin/claude` links to
///   `~/.local/share/claude/versions/<version>`, so the executable is named after the version.
/// - npm: `node …/@anthropic-ai/claude-code/cli.js`.
///
/// `claude --chrome-native-host` (started by a browser for Claude in Chrome) and
/// `claude mcp serve` run the same executable but are not sessions.
enum ClaudeCodeRule {
    static func isSession(_ process: ProcessSample) -> Bool {
        guard isClaudeCode(process) else { return false }
        guard let arguments = process.arguments else { return true }
        if arguments.contains("--chrome-native-host") { return false }
        if let index = arguments.firstIndex(of: "mcp"), arguments.dropFirst(index + 1).first == "serve" {
            return false
        }
        return true
    }

    /// The `disclaimer` wrapper the Claude app starts each session through. It belongs to the
    /// session it wraps rather than to the app.
    static func isSessionWrapper(_ process: ProcessSample) -> Bool {
        process.name == "disclaimer" && process.appBundlePath?.hasSuffix("/Claude.app") == true
    }

    /// Whether the classifier needs this process's command line to decide.
    static func needsCommandLine(_ process: ProcessSample) -> Bool {
        isClaudeCode(process) || ["node", "bun"].contains(process.name)
    }

    private static func isClaudeCode(_ process: ProcessSample) -> Bool {
        if process.name == "claude" { return true }
        if let path = process.executablePath, path.firstIndex(ofASCII: "/.local/share/claude/versions/") != nil { return true }
        if ["node", "bun"].contains(process.name), let script = process.arguments?.dropFirst().first {
            return script.contains("/@anthropic-ai/claude-code/")
        }
        return false
    }
}
