import Foundation
import ShelfCore

@main
struct ShelfCLI {
    static let version = "0.1.0"

    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let subcommand = args.first else {
            printHelp()
            return
        }

        let rest = Array(args.dropFirst())
        do {
            switch subcommand {
            case "upload":
                try await runUpload(args: rest)
            case "list":
                try await runList(args: rest)
            case "delete":
                try await runDelete(args: rest)
            case "migrate":
                try await runMigrate(args: rest)
            case "profiles":
                try runProfiles()
            case "history":
                try runHistory(args: rest)
            case "server":
                try await runServer(args: rest)
            case "mcp":
                await ShelfMCPServer().run()
            case "help", "-h", "--help":
                printHelp()
            case "--version", "-v":
                print("shelf \(version)")
            default:
                // 兼容直接 `shelf /path/to/img.png` 作为快捷上传
                if FileManager.default.fileExists(atPath: subcommand) {
                    try await runUpload(args: args)
                } else {
                    fputs("未知命令：\(subcommand)\n运行 `shelf help` 查看帮助。\n", stderr)
                    exit(1)
                }
            }
        } catch {
            fputs("错误：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    // MARK: - Subcommands

    private static func runUpload(args: [String]) async throws {
        var profileName: String?
        var formatStr: String?
        var styleName: String?
        var overrideDir: String?
        var asJSON = false
        var paths: [String] = []

        var i = 0
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--profile", "-p":
                i += 1
                if i < args.count { profileName = args[i] }
            case "--format", "-f":
                i += 1
                if i < args.count { formatStr = args[i] }
            case "--style", "-s":
                i += 1
                if i < args.count { styleName = args[i] }
            case "--dir", "-d":
                i += 1
                if i < args.count { overrideDir = args[i] }
            case "--json":
                asJSON = true
            default:
                if !arg.hasPrefix("-") {
                    paths.append(arg)
                }
            }
            i += 1
        }

        guard !paths.isEmpty else {
            throw OSSClientError.incompleteConfiguration("请提供至少一个本地图片路径，例如：shelf upload ./demo.png")
        }

        let store = ShelfStore()
        var doc = try store.load()
        let profile = try resolveProfile(in: doc, named: profileName)
        let creds = ProfileCredentialManager().loadCredentials(for: profile)
        let coordinator = UploadCoordinator(client: AliyunOSSClient())
        let process = resolveStyle(in: doc, named: styleName, profile: profile)
        let formatKind = parseLinkFormat(formatStr) ?? .url

        var uploaded: [UploadAsset] = []
        var outputs: [String] = []

        for path in paths {
            let url = URL(fileURLWithPath: path)
            let outcome = try await coordinator.uploadFile(
                at: url,
                profile: profile,
                credentials: creds,
                existingAssets: doc.assets,
                overrideDirectory: overrideDir,
                source: .cli
            )
            if !outcome.deduplicated {
                doc.assets.insert(outcome.asset, at: 0)
            }
            uploaded.append(outcome.asset)
            outputs.append(LinkFormatter.format(
                asset: outcome.asset,
                format: formatKind,
                process: process,
                customTemplate: doc.preferences.customLinkTemplate
            ))
        }

        try store.save(doc)

        if asJSON {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(uploaded)
            print(String(data: data, encoding: .utf8) ?? "[]")
        } else {
            // 默认每行输出一个 URL，与 Typora 自定义上传命令规范 100% 兼容
            for line in outputs {
                print(line)
            }
        }
    }

    private static func runList(args: [String]) async throws {
        var profileName: String?
        var prefix = ""
        var limit = 50
        var asJSON = false

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--profile", "-p":
                i += 1; if i < args.count { profileName = args[i] }
            case "--prefix":
                i += 1; if i < args.count { prefix = args[i] }
            case "--limit":
                i += 1; if i < args.count { limit = Int(args[i]) ?? 50 }
            case "--json":
                asJSON = true
            default:
                break
            }
            i += 1
        }

        let doc = try ShelfStore().load()
        let profile = try resolveProfile(in: doc, named: profileName)
        let creds = ProfileCredentialManager().loadCredentials(for: profile)
        let res = try await AliyunOSSClient().listObjects(
            profile: profile,
            credentials: creds,
            prefix: prefix,
            delimiter: "/",
            maxKeys: limit
        )

        if asJSON {
            let payload: [String: Any] = [
                "prefix": res.prefix,
                "folders": res.folders.map(\.key),
                "objects": res.objects.map { ["key": $0.key, "size": $0.size, "url": profile.publicURL(for: $0.key)?.absoluteString ?? ""] },
            ]
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
            print(String(data: data, encoding: .utf8) ?? "{}")
        } else {
            for folder in res.folders {
                print("[DIR]  \(folder.key)")
            }
            for obj in res.objects {
                let size = ByteCountFormatter.string(fromByteCount: Int64(obj.size), countStyle: .file)
                print("\(size.padding(toLength: 10, withPad: " ", startingAt: 0))  \(obj.key)")
            }
        }
    }

    private static func runDelete(args: [String]) async throws {
        var profileName: String?
        var keys: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == "--profile" || args[i] == "-p" {
                i += 1; if i < args.count { profileName = args[i] }
            } else if !args[i].hasPrefix("-") {
                keys.append(args[i])
            }
            i += 1
        }
        guard !keys.isEmpty else {
            throw OSSClientError.incompleteConfiguration("请提供要删除的 OSS 对象路径")
        }
        let doc = try ShelfStore().load()
        let profile = try resolveProfile(in: doc, named: profileName)
        let creds = ProfileCredentialManager().loadCredentials(for: profile)
        try await AliyunOSSClient().deleteObjects(profile: profile, credentials: creds, keys: keys)
        print("已删除 \(keys.count) 个云端对象。")
    }

    private static func runMigrate(args: [String]) async throws {
        var profileName: String?
        var styleName: String?
        var includeRemote = false
        var dryRun = false
        var targets: [String] = []

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--profile", "-p":
                i += 1; if i < args.count { profileName = args[i] }
            case "--style", "-s":
                i += 1; if i < args.count { styleName = args[i] }
            case "--include-remote":
                includeRemote = true
            case "--dry-run":
                dryRun = true
            default:
                if !args[i].hasPrefix("-") { targets.append(args[i]) }
            }
            i += 1
        }
        guard !targets.isEmpty else {
            throw OSSClientError.incompleteConfiguration("请提供 Markdown 文件或文件夹路径")
        }

        let store = ShelfStore()
        var doc = try store.load()
        let profile = try resolveProfile(in: doc, named: profileName)
        let creds = ProfileCredentialManager().loadCredentials(for: profile)
        let process = resolveStyle(in: doc, named: styleName, profile: profile)

        let urls = targets.map { URL(fileURLWithPath: $0) }
        let files = MarkdownMigrator.collectMarkdownFiles(at: urls)
        let refs = MarkdownMigrator.scan(files: files, profile: profile)
        let report = await MarkdownMigrator.migrate(
            references: refs,
            profile: profile,
            credentials: creds,
            coordinator: UploadCoordinator(client: AliyunOSSClient()),
            existingAssets: doc.assets,
            process: process,
            includeRemote: includeRemote,
            dryRun: dryRun
        )

        if !dryRun && !report.uploadedAssets.isEmpty {
            for asset in report.uploadedAssets {
                doc.assets.insert(asset, at: 0)
            }
            try store.save(doc)
        }

        print("扫描文档：\(files.count) 篇 | 发现图片：\(refs.count) 处 | 替换：\(report.replacedCount) 处 | 新上传：\(report.uploadedAssets.count) 张\(dryRun ? "（演练模式）" : "")")
        for failure in report.failures {
            fputs("失败：\(failure)\n", stderr)
        }
    }

    private static func runProfiles() throws {
        let doc = try ShelfStore().load()
        for profile in doc.profiles {
            let mark = profile.id == doc.activeProfile?.id ? "*" : " "
            let domain = profile.customDomain.isEmpty ? profile.apiHost : profile.customDomain
            print("\(mark) \(profile.name) | bucket=\(profile.bucket.isEmpty ? "<未配置>" : profile.bucket) | region=\(profile.normalizedRegion) | domain=\(domain)")
        }
    }

    private static func runHistory(args: [String]) throws {
        var limit = 20
        var exportFormat: String?
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--limit":
                i += 1; if i < args.count { limit = Int(args[i]) ?? 20 }
            case "--export":
                i += 1; if i < args.count { exportFormat = args[i] }
            default:
                break
            }
            i += 1
        }

        let doc = try ShelfStore().load()
        let items = Array(doc.assets.prefix(limit))

        switch exportFormat?.lowercased() {
        case "json":
            let data = try ShelfStore.exportJSON(doc)
            print(String(data: data, encoding: .utf8) ?? "{}")
        case "markdown", "md":
            print(ShelfStore.exportAssetsMarkdown(items))
        case "csv":
            print(ShelfStore.exportAssetsCSV(items))
        default:
            for item in items {
                print("\(item.originalFileName)\t\(item.publicURL)")
            }
        }
    }

    private static func runServer(args: [String]) async throws {
        var port: UInt16 = 36677
        if let idx = args.firstIndex(of: "--port"), idx + 1 < args.count, let p = UInt16(args[idx + 1]) {
            port = p
        }

        let server = PicGoCompatServer(port: port) { urls in
            let store = ShelfStore()
            var doc = try store.load()
            let profile = try resolveProfile(in: doc, named: nil)
            let creds = ProfileCredentialManager().loadCredentials(for: profile)
            let coordinator = UploadCoordinator(client: AliyunOSSClient())
            let style = doc.stylePreset(for: profile.defaultStylePresetID).process
            var result: [String] = []
            for url in urls {
                let outcome = try await coordinator.uploadFile(
                    at: url,
                    profile: profile,
                    credentials: creds,
                    existingAssets: doc.assets,
                    source: .picgoCompat
                )
                if !outcome.deduplicated {
                    doc.assets.insert(outcome.asset, at: 0)
                }
                result.append(style.applying(to: outcome.asset.publicURL))
            }
            try store.save(doc)
            return result
        }
        try server.start()
        print("Shelf PicGo-compatible server listening on http://127.0.0.1:\(port)/upload")
        while true {
            try await Task.sleep(for: .seconds(3600))
        }
    }

    // MARK: - Helpers

    static func resolveProfile(in doc: ShelfDocument, named name: String?) throws -> OSSProfile {
        if let name, !name.isEmpty {
            if let found = doc.profiles.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                return found
            }
            throw OSSClientError.incompleteConfiguration("未找到名为「\(name)」的配置方案")
        }
        if let active = doc.activeProfile {
            return active
        }
        // 支持纯环境变量零配置模式
        let env = EnvCredentialLoader.load()
        if let bucket = env["ALIYUN_OSS_BUCKET"], !bucket.isEmpty {
            return OSSProfile(
                name: "环境变量",
                region: env["ALIYUN_OSS_REGION"] ?? "cn-hangzhou",
                bucket: bucket,
                accessKeyID: env["ALIYUN_OSS_ACCESS_KEY_ID"] ?? "",
                customDomain: env["ALIYUN_OSS_CUSTOM_DOMAIN"] ?? ""
            )
        }
        throw OSSClientError.incompleteConfiguration("尚未配置任何阿里云 OSS 方案")
    }

    static func resolveStyle(in doc: ShelfDocument, named name: String?, profile: OSSProfile) -> OSSImageProcess {
        if let name, !name.isEmpty {
            if let found = doc.stylePresets.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) {
                return found.process
            }
            return .namedStyle(name)
        }
        return doc.stylePreset(for: profile.defaultStylePresetID).process
    }

    static func parseLinkFormat(_ raw: String?) -> LinkFormatKind? {
        switch raw?.lowercased() {
        case "markdown", "md": return .markdown
        case "html", "img": return .htmlImage
        case "picture": return .htmlPicture
        case "url": return .url
        case "jsx", "nextjs": return .jsxImage
        case "css": return .cssBackground
        case "custom": return .custom
        default: return nil
        }
    }

    private static func printHelp() {
        print("""
        图床管家 · Shelf CLI v\(version)
        专为 macOS 26 与阿里云 OSS 打造的原生图床命令行、Typora 上传器与 MCP 服务。

        用法：
          shelf upload <file...> [--profile <名>] [--format url|md|img|picture|jsx] [--style <样式>] [--dir <目录>] [--json]
          shelf list [--prefix <目录>] [--limit <数量>] [--profile <名>] [--json]
          shelf delete <object-key...> [--profile <名>]
          shelf migrate <md-or-dir...> [--include-remote] [--dry-run] [--style <样式>] [--profile <名>]
          shelf profiles
          shelf history [--limit <数量>] [--export json|markdown|csv]
          shelf server [--port 36677]
          shelf mcp

        Typora 集成：
          偏好设置 → 图像 → 上传服务选择「Custom Command」，命令填写：
          /Applications/Shelf.app/Contents/Helpers/shelf upload
        """)
    }
}
