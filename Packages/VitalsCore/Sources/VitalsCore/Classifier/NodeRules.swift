/// Recognizes Next.js builds and JavaScript dev servers from their command lines.
///
/// Next.js renames its processes (`process.title`), which rewrites the first argument:
/// `next build` becomes `next-build`, and the server behind `next dev` or `next start` becomes
/// `next-server (v…)`. Otherwise the tool is found from the script path:
/// `node …/node_modules/.bin/next dev` reads as the words `next dev`.
enum NodeRules {
    static let runtimes: Set<String> = ["node", "bun", "deno"]

    static func isNextBuild(_ process: ProcessSample) -> Bool {
        guard let arguments = process.arguments, let first = arguments.first else { return false }
        if first.hasPrefix("next-build") { return true }
        guard isRuntime(process) else { return false }
        return words(arguments).containsPair("next", ["build"])
    }

    static func devServer(_ process: ProcessSample) -> DevServerTool? {
        guard let arguments = process.arguments, let first = arguments.first else { return nil }
        if first.hasPrefix("next-server") || first.hasPrefix("next-dev") { return .next }
        guard isRuntime(process) else { return nil }
        let words = words(arguments)
        if words.containsPair("next", ["dev", "start"]) { return .next }
        if let index = words.firstIndex(of: "vite") {
            let subcommand = words[safe: index + 1]
            if subcommand != "build" && subcommand != "optimize" { return .vite }
        }
        if words.contains("webpack-dev-server") || words.containsPair("webpack", ["serve"])
            || words.containsPair("webpack-cli", ["serve"]) {
            return .webpack
        }
        return nil
    }

    /// Processes whose listening ports are worth reading on every scan.
    static func mayListen(_ process: ProcessSample) -> Bool {
        isRuntime(process)
    }

    private static func isRuntime(_ process: ProcessSample) -> Bool {
        runtimes.contains(process.name)
    }

    /// The first few non-option arguments after the runtime, reduced to file names without a
    /// script extension: `/x/node_modules/next/dist/bin/next.js` becomes `next`.
    /// Later arguments are file names or values, not the tool being run.
    static func words(_ arguments: [String]) -> [String] {
        arguments.dropFirst()
            .filter { !$0.hasPrefix("-") }
            .prefix(4)
            .map { argument in
                var word = argument.split(separator: "/").last.map(String.init) ?? argument
                for suffix in [".js", ".mjs", ".cjs"] where word.hasSuffix(suffix) {
                    word.removeLast(suffix.count)
                }
                return word
            }
    }
}

extension Array where Element == String {
    func containsPair(_ first: String, _ seconds: Set<String>) -> Bool {
        indices.dropLast().contains { self[$0] == first && seconds.contains(self[$0 + 1]) }
    }

    subscript(safe index: Int) -> String? {
        indices.contains(index) ? self[index] : nil
    }
}
