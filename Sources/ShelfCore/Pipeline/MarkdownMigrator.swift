import Foundation

public enum MarkdownImageKind: String, Sendable, Codable, Equatable, Hashable {
    case localFile
    case remoteExternal
    case alreadyOnOSS
    case missingLocalFile

    public var displayName: String {
        switch self {
        case .localFile: "本地图片"
        case .remoteExternal: "第三方外链"
        case .alreadyOnOSS: "已在当前 OSS"
        case .missingLocalFile: "本地文件缺失"
        }
    }
}

public enum MarkdownSyntaxKind: String, Sendable, Codable, Equatable, Hashable {
    case markdown
    case htmlImg
}

/// Markdown 文件中扫描到的单处图片引用。
public struct MarkdownImageReference: Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public let markdownFileURL: URL
    public let lineNumber: Int
    public let rawTarget: String
    public let altText: String
    public let syntax: MarkdownSyntaxKind
    public let kind: MarkdownImageKind
    public let resolvedLocalURL: URL?
    public let resolvedRemoteURL: URL?

    public init(
        id: UUID = UUID(),
        markdownFileURL: URL,
        lineNumber: Int,
        rawTarget: String,
        altText: String,
        syntax: MarkdownSyntaxKind,
        kind: MarkdownImageKind,
        resolvedLocalURL: URL? = nil,
        resolvedRemoteURL: URL? = nil
    ) {
        self.id = id
        self.markdownFileURL = markdownFileURL
        self.lineNumber = lineNumber
        self.rawTarget = rawTarget
        self.altText = altText
        self.syntax = syntax
        self.kind = kind
        self.resolvedLocalURL = resolvedLocalURL
        self.resolvedRemoteURL = resolvedRemoteURL
    }
}

public struct MarkdownRollbackEntry: Sendable, Codable, Equatable {
    public let filePath: String
    public let originalContent: String
}

public struct MarkdownMigrationReport: Sendable, Equatable {
    public let scannedFiles: Int
    public let modifiedFiles: Int
    public let uploadedAssets: [UploadAsset]
    public let replacedCount: Int
    public let skippedCount: Int
    public let failures: [String]
    public let rollbackEntries: [MarkdownRollbackEntry]
}

/// Markdown 图床迁移引擎：扫描 `.md`/`.mdx`（自动跳过围栏代码块与行内代码）、批量上传阿里云 OSS、原子替换并支持一键回滚。
public enum MarkdownMigrator {
    private static let ignoredDirectories: Set<String> = [
        ".git", "node_modules", ".build", "dist", ".next", ".nuxt", ".vitepress/cache", "DerivedData",
    ]

    public static func collectMarkdownFiles(at urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                if isMarkdownFile(url) {
                    results.append(url)
                }
            } else if let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for case let item as URL in enumerator {
                    let name = item.lastPathComponent
                    if ignoredDirectories.contains(name) {
                        enumerator.skipDescendants()
                        continue
                    }
                    if isMarkdownFile(item) {
                        results.append(item)
                    }
                }
            }
        }

        return Array(Set(results)).sorted { $0.path < $1.path }
    }

    public static func scan(
        files: [URL],
        profile: OSSProfile
    ) -> [MarkdownImageReference] {
        var all: [MarkdownImageReference] = []
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            all.append(contentsOf: scan(markdownText: text, fileURL: file, profile: profile))
        }
        return all
    }

    public static func scan(
        markdownText: String,
        fileURL: URL,
        profile: OSSProfile
    ) -> [MarkdownImageReference] {
        var references: [MarkdownImageReference] = []
        let lines = markdownText.components(separatedBy: "\n")
        var inFence = false
        var fenceMarker = ""

        // Markdown: ![alt](target "optional title")
        let mdRegex = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\(\s*(<[^>]+>|[^)\s]+)(?:\s+["'][^"']*["'])?\s*\)"#)
        // HTML: <img ... src="target" ...>
        let htmlRegex = try? NSRegularExpression(pattern: #"<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["'][^>]*>"#, options: [.caseInsensitive])
        let altAttrRegex = try? NSRegularExpression(pattern: #"\balt\s*=\s*["']([^"']*)["']"#, options: [.caseInsensitive])

        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = String(trimmed.prefix(3))
                if !inFence {
                    inFence = true
                    fenceMarker = marker
                } else if marker == fenceMarker {
                    inFence = false
                    fenceMarker = ""
                }
                continue
            }
            if inFence { continue }

            // 剔除行内反引号代码块，避免误匹配示例语法
            let sanitizedLine = maskInlineCodeSpans(in: line)
            let nsLine = sanitizedLine as NSString
            let fullRange = NSRange(location: 0, length: nsLine.length)

            if let mdRegex {
                for match in mdRegex.matches(in: sanitizedLine, range: fullRange) {
                    let alt = nsLine.substring(with: match.range(at: 1))
                    var target = nsLine.substring(with: match.range(at: 2))
                    if target.hasPrefix("<") && target.hasSuffix(">") {
                        target = String(target.dropFirst().dropLast())
                    }
                    if let ref = classify(
                        rawTarget: target,
                        alt: alt,
                        syntax: .markdown,
                        lineNumber: index + 1,
                        markdownFileURL: fileURL,
                        profile: profile
                    ) {
                        references.append(ref)
                    }
                }
            }

            if let htmlRegex {
                for match in htmlRegex.matches(in: sanitizedLine, range: fullRange) {
                    let fullTag = nsLine.substring(with: match.range(at: 0))
                    let target = nsLine.substring(with: match.range(at: 1))
                    var alt = ""
                    if let altAttrRegex,
                       let altMatch = altAttrRegex.firstMatch(in: fullTag, range: NSRange(location: 0, length: (fullTag as NSString).length))
                    {
                        alt = (fullTag as NSString).substring(with: altMatch.range(at: 1))
                    }
                    if let ref = classify(
                        rawTarget: target,
                        alt: alt,
                        syntax: .htmlImg,
                        lineNumber: index + 1,
                        markdownFileURL: fileURL,
                        profile: profile
                    ) {
                        references.append(ref)
                    }
                }
            }
        }

        return references
    }

    /// 执行批量图床迁移并原子写回 Markdown 文件，返回完整迁移报告与回滚快照。
    public static func migrate(
        references: [MarkdownImageReference],
        profile: OSSProfile,
        credentials: OSSCredentials,
        coordinator: UploadCoordinator,
        existingAssets: [UploadAsset],
        process: OSSImageProcess = .none,
        includeRemote: Bool = false,
        dryRun: Bool = false,
        remoteFetcher: (@Sendable (URL) async throws -> Data)? = nil
    ) async -> MarkdownMigrationReport {
        let eligible = references.filter { ref in
            switch ref.kind {
            case .localFile:
                return true
            case .remoteExternal:
                return includeRemote
            case .alreadyOnOSS, .missingLocalFile:
                return false
            }
        }

        let groupedByFile = Dictionary(grouping: eligible, by: \.markdownFileURL)
        var targetToURL: [String: String] = [:]
        var uploadedAssets: [UploadAsset] = []
        var knownAssets = existingAssets
        var failures: [String] = []
        var rollbackEntries: [MarkdownRollbackEntry] = []
        var replacedCount = 0
        var modifiedFiles = 0

        let fetcher: @Sendable (URL) async throws -> Data = remoteFetcher ?? { url in
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw OSSClientError.networkError("下载外链失败（HTTP \(http.statusCode)）：\(url.absoluteString)")
            }
            return data
        }

        for (fileURL, refs) in groupedByFile.sorted(by: { $0.key.path < $1.key.path }) {
            guard let originalContent = try? String(contentsOf: fileURL, encoding: .utf8) else {
                failures.append("无法读取文档：\(fileURL.lastPathComponent)")
                continue
            }

            var replacementsForFile: [String: String] = [:]

            for ref in refs {
                let cacheKey: String
                if let local = ref.resolvedLocalURL {
                    cacheKey = "local:\(local.standardizedFileURL.path)"
                } else if let remote = ref.resolvedRemoteURL {
                    cacheKey = "remote:\(remote.absoluteString)"
                } else {
                    continue
                }

                if let alreadyUploadedURL = targetToURL[cacheKey] {
                    replacementsForFile[ref.rawTarget] = alreadyUploadedURL
                    continue
                }

                if dryRun {
                    replacementsForFile[ref.rawTarget] = "[DRY-RUN-OSS-URL]"
                    continue
                }

                do {
                    let outcome: UploadOutcome
                    if let localURL = ref.resolvedLocalURL {
                        outcome = try await coordinator.uploadFile(
                            at: localURL,
                            altText: ref.altText,
                            profile: profile,
                            credentials: credentials,
                            existingAssets: knownAssets,
                            source: .markdownMigration
                        )
                    } else if let remoteURL = ref.resolvedRemoteURL {
                        let data = try await fetcher(remoteURL)
                        let fallbackName = remoteURL.lastPathComponent.isEmpty ? "remote-image.png" : remoteURL.lastPathComponent
                        outcome = try await coordinator.uploadData(
                            data,
                            fileName: fallbackName,
                            altText: ref.altText,
                            profile: profile,
                            credentials: credentials,
                            existingAssets: knownAssets,
                            source: .markdownMigration
                        )
                    } else {
                        continue
                    }

                    let finalURL = process.applying(to: outcome.asset.publicURL)
                    targetToURL[cacheKey] = finalURL
                    replacementsForFile[ref.rawTarget] = finalURL
                    if !outcome.deduplicated {
                        uploadedAssets.append(outcome.asset)
                        knownAssets.insert(outcome.asset, at: 0)
                    }
                } catch {
                    failures.append("\(fileURL.lastPathComponent):\(ref.lineNumber) (\(ref.rawTarget)) - \(error.localizedDescription)")
                }
            }

            guard !replacementsForFile.isEmpty else { continue }

            let (updatedContent, count) = replaceTargets(in: originalContent, mapping: replacementsForFile)
            if count > 0 {
                replacedCount += count
                if !dryRun {
                    do {
                        try atomicWrite(content: updatedContent, to: fileURL)
                        rollbackEntries.append(MarkdownRollbackEntry(
                            filePath: fileURL.path,
                            originalContent: originalContent
                        ))
                        modifiedFiles += 1
                    } catch {
                        failures.append("写回文件失败 \(fileURL.lastPathComponent)：\(error.localizedDescription)")
                    }
                } else {
                    modifiedFiles += 1
                }
            }
        }

        let skipped = references.count - eligible.count
        return MarkdownMigrationReport(
            scannedFiles: Set(references.map(\.markdownFileURL)).count,
            modifiedFiles: modifiedFiles,
            uploadedAssets: uploadedAssets,
            replacedCount: replacedCount,
            skippedCount: skipped,
            failures: failures,
            rollbackEntries: rollbackEntries
        )
    }

    public static func rollback(_ entries: [MarkdownRollbackEntry]) throws {
        for entry in entries {
            let url = URL(fileURLWithPath: entry.filePath)
            try atomicWrite(content: entry.originalContent, to: url)
        }
    }

    // MARK: - Private Helpers

    private static func isMarkdownFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "md" || ext == "markdown" || ext == "mdx"
    }

    private static func classify(
        rawTarget: String,
        alt: String,
        syntax: MarkdownSyntaxKind,
        lineNumber: Int,
        markdownFileURL: URL,
        profile: OSSProfile
    ) -> MarkdownImageReference? {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("data:") else { return nil }

        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            guard let url = URL(string: trimmed) else { return nil }
            let publicPrefix = profile.publicBaseURLString.lowercased()
            let apiHost = profile.apiHost.lowercased()
            let lowered = trimmed.lowercased()
            let isOwnOSS = (!publicPrefix.isEmpty && lowered.hasPrefix(publicPrefix)) ||
                           (!apiHost.isEmpty && (url.host?.lowercased() == apiHost))
            return MarkdownImageReference(
                markdownFileURL: markdownFileURL,
                lineNumber: lineNumber,
                rawTarget: trimmed,
                altText: alt,
                syntax: syntax,
                kind: isOwnOSS ? .alreadyOnOSS : .remoteExternal,
                resolvedRemoteURL: url
            )
        }

        // 本地路径（支持 URL 解码，如 %20 空格）
        let decodedPath = trimmed.removingPercentEncoding ?? trimmed
        let resolved: URL
        if decodedPath.hasPrefix("/") {
            resolved = URL(fileURLWithPath: decodedPath)
        } else {
            resolved = markdownFileURL.deletingLastPathComponent().appendingPathComponent(decodedPath).standardizedFileURL
        }

        let exists = FileManager.default.fileExists(atPath: resolved.path)
        return MarkdownImageReference(
            markdownFileURL: markdownFileURL,
            lineNumber: lineNumber,
            rawTarget: trimmed,
            altText: alt,
            syntax: syntax,
            kind: exists ? .localFile : .missingLocalFile,
            resolvedLocalURL: exists ? resolved : nil
        )
    }

    private static func maskInlineCodeSpans(in line: String) -> String {
        var chars = Array(line)
        var inBacktick = false
        for i in chars.indices {
            if chars[i] == "`" {
                inBacktick.toggle()
            } else if inBacktick {
                chars[i] = " "
            }
        }
        return String(chars)
    }

    private static func replaceTargets(in markdown: String, mapping: [String: String]) -> (String, Int) {
        let lines = markdown.components(separatedBy: "\n")
        var output: [String] = []
        var totalReplaced = 0
        var inFence = false
        var fenceMarker = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = String(trimmed.prefix(3))
                if !inFence {
                    inFence = true
                    fenceMarker = marker
                } else if marker == fenceMarker {
                    inFence = false
                    fenceMarker = ""
                }
                output.append(line)
                continue
            }
            if inFence {
                output.append(line)
                continue
            }

            var updatedLine = line
            for (oldTarget, newURL) in mapping {
                // 精准替换 Markdown `](oldTarget` 或 `](<oldTarget>` 以及 HTML `src="oldTarget"`
                let candidates: [(String, String)] = [
                    ("](\(oldTarget))", "](\(newURL))"),
                    ("](<\(oldTarget)>)", "](\(newURL))"),
                    ("](\(oldTarget) ", "](\(newURL) "),
                    ("src=\"\(oldTarget)\"", "src=\"\(newURL)\""),
                    ("src='\(oldTarget)'", "src='\(newURL)'"),
                ]
                for (needle, replacement) in candidates {
                    if updatedLine.contains(needle) {
                        let before = updatedLine
                        updatedLine = updatedLine.replacingOccurrences(of: needle, with: replacement)
                        if updatedLine != before {
                            totalReplaced += 1
                        }
                    }
                }
            }
            output.append(updatedLine)
        }

        return (output.joined(separator: "\n"), totalReplaced)
    }

    private static func atomicWrite(content: String, to url: URL) throws {
        let data = Data(content.utf8)
        let dir = url.deletingLastPathComponent()
        let tempURL = dir.appendingPathComponent(".\(url.lastPathComponent).shelf-tmp-\(UUID().uuidString)")
        try data.write(to: tempURL, options: .atomic)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
    }
}
