import Foundation

/// 运行时环境变量与 `~/.env` / `./.env` 密钥读取器（绝不将密钥写入源码或仓库）。
public enum EnvCredentialLoader {
    public static func load(
        currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        processEnv: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var merged: [String: String] = [:]

        // 优先级：进程环境变量 > ./.env > ~/.env
        let homeEnv = parseDotEnv(at: homeDirectory.appendingPathComponent(".env"))
        let localEnv = parseDotEnv(at: currentDirectory.appendingPathComponent(".env"))

        for (k, v) in homeEnv { merged[k] = v }
        for (k, v) in localEnv { merged[k] = v }
        for (k, v) in processEnv { merged[k] = v }

        return merged
    }

    public static func parseDotEnv(at url: URL) -> [String: String] {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return [:]
        }
        return parseDotEnv(content: content)
    }

    public static func parseDotEnv(content: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in content.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }
            if line.hasPrefix("export ") {
                line = String(line.dropFirst("export ".count)).trimmingCharacters(in: .whitespaces)
            }
            guard let eqIndex = line.firstIndex(of: "=") else {
                continue
            }
            let key = String(line[..<eqIndex]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2) ||
               (value.hasPrefix("'") && value.hasSuffix("'") && value.count >= 2) {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty {
                result[key] = value
            }
        }
        return result
    }
}
