import Foundation

/// 全局应用偏好设置（持久化在 store.json 中）。
public struct ShelfPreferences: Sendable, Codable, Equatable, Hashable {
    public var defaultLinkFormat: LinkFormatKind
    public var customLinkTemplate: String
    public var autoCopyAfterUpload: Bool
    public var watchClipboardImages: Bool
    public var autoUploadClipboardSilently: Bool
    public var picgoServerEnabled: Bool
    public var picgoServerPort: UInt16
    public var websiteSizeBudgetKB: Int
    public var metadata: [String: JSONValue]

    public init(
        defaultLinkFormat: LinkFormatKind = .markdown,
        customLinkTemplate: String = LinkFormatter.defaultCustomTemplate,
        autoCopyAfterUpload: Bool = true,
        watchClipboardImages: Bool = false,
        autoUploadClipboardSilently: Bool = false,
        picgoServerEnabled: Bool = false,
        picgoServerPort: UInt16 = 36677,
        websiteSizeBudgetKB: Int = 300,
        metadata: [String: JSONValue] = [:]
    ) {
        self.defaultLinkFormat = defaultLinkFormat
        self.customLinkTemplate = customLinkTemplate
        self.autoCopyAfterUpload = autoCopyAfterUpload
        self.watchClipboardImages = watchClipboardImages
        self.autoUploadClipboardSilently = autoUploadClipboardSilently
        self.picgoServerEnabled = picgoServerEnabled
        self.picgoServerPort = picgoServerPort
        self.websiteSizeBudgetKB = websiteSizeBudgetKB
        self.metadata = metadata
    }
}

/// 顶层持久化文档模型（含 `schemaVersion` 与 `metadata` 扩展字段，绝不包含敏感密钥）。
public struct ShelfDocument: Sendable, Codable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var activeProfileID: UUID?
    public var profiles: [OSSProfile]
    public var assets: [UploadAsset]
    public var stylePresets: [OSSStylePreset]
    public var preferences: ShelfPreferences
    public var metadata: [String: JSONValue]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        activeProfileID: UUID? = nil,
        profiles: [OSSProfile] = [],
        assets: [UploadAsset] = [],
        stylePresets: [OSSStylePreset] = OSSStylePreset.builtIns,
        preferences: ShelfPreferences = ShelfPreferences(),
        metadata: [String: JSONValue] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.activeProfileID = activeProfileID
        self.profiles = profiles
        self.assets = assets
        self.stylePresets = stylePresets
        self.preferences = preferences
        self.metadata = metadata
    }

    public static func makeDefault() -> ShelfDocument {
        let blogProfile = OSSProfile(
            name: "博客 Markdown",
            region: "cn-hangzhou",
            basePath: "blog",
            pathTemplate: "{year}/{month}/{slug}-{shortHash}.{ext}",
            defaultLinkFormat: .markdown,
            defaultStylePresetID: OSSStylePreset.blogWebPID,
            optimization: .markdownBalanced
        )
        let siteProfile = OSSProfile(
            name: "官网静态资源",
            region: "cn-hangzhou",
            basePath: "site",
            pathTemplate: "{year}/{slug}-{width}x{height}-{shortHash}.{ext}",
            defaultLinkFormat: .htmlPicture,
            defaultStylePresetID: OSSStylePreset.siteAVIFID,
            optimization: .websitePerformance
        )
        return ShelfDocument(
            activeProfileID: blogProfile.id,
            profiles: [blogProfile, siteProfile],
            assets: [],
            stylePresets: OSSStylePreset.builtIns,
            preferences: ShelfPreferences()
        )
    }

    public var activeProfile: OSSProfile? {
        if let activeProfileID, let match = profiles.first(where: { $0.id == activeProfileID }) {
            return match
        }
        return profiles.first
    }

    public func stylePreset(for id: UUID?) -> OSSStylePreset {
        if let id, let found = stylePresets.first(where: { $0.id == id }) {
            return found
        }
        return stylePresets.first ?? OSSStylePreset.builtIns[0]
    }
}

/// 原子写入本地持久化仓库 + JSON / Markdown / CSV 导入导出。
public struct ShelfStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = ShelfStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    public static var defaultDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Shelf", isDirectory: true)
    }

    public static var defaultFileURL: URL {
        defaultDirectoryURL.appendingPathComponent("store.json")
    }

    public func load() throws -> ShelfDocument {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return .makeDefault()
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = Self.makeDecoder()
        var doc = try decoder.decode(ShelfDocument.self, from: data)
        // 向前兼容：确保内置样式预设始终存在
        for builtIn in OSSStylePreset.builtIns where !doc.stylePresets.contains(where: { $0.id == builtIn.id }) {
            doc.stylePresets.insert(builtIn, at: 0)
        }
        if doc.activeProfileID == nil {
            doc.activeProfileID = doc.profiles.first?.id
        }
        return doc
    }

    public func save(_ document: ShelfDocument) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var toWrite = document
        toWrite.schemaVersion = ShelfDocument.currentSchemaVersion
        let data = try Self.makeEncoder().encode(toWrite)

        let tmpURL = dir.appendingPathComponent(".store-\(UUID().uuidString).tmp")
        try data.write(to: tmpURL, options: .atomic)
        if fm.fileExists(atPath: fileURL.path) {
            _ = try fm.replaceItemAt(fileURL, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: fileURL)
        }
    }

    // MARK: - Import / Export

    public static func exportJSON(_ document: ShelfDocument) throws -> Data {
        try makeEncoder().encode(document)
    }

    public static func importJSON(_ data: Data) throws -> ShelfDocument {
        try makeDecoder().decode(ShelfDocument.self, from: data)
    }

    public static func exportAssetsMarkdown(_ assets: [UploadAsset], process: OSSImageProcess = .none) -> String {
        var lines = [
            "# 图床资产清单",
            "",
            "| 预览 | 文件名 | 尺寸 | 体积 | 链接 |",
            "| :--- | :--- | :--- | :--- | :--- |",
        ]
        for asset in assets {
            let url = process.applying(to: asset.publicURL)
            let dim = asset.dimensionsText ?? "-"
            let size = ByteCountFormatter.string(fromByteCount: Int64(asset.uploadedBytes), countStyle: .file)
            let safeName = asset.originalFileName.replacingOccurrences(of: "|", with: "\\|")
            lines.append("| ![thumb](\(url)) | \(safeName) | \(dim) | \(size) | `\(url)` |")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func exportAssetsCSV(_ assets: [UploadAsset]) -> String {
        let header = "id,uploadedAt,profile,bucket,objectKey,publicURL,originalFileName,mimeType,width,height,originalBytes,uploadedBytes,tags,note"
        let iso = ISO8601DateFormatter()
        let rows = assets.map { asset -> String in
            let fields: [String] = [
                asset.id.uuidString,
                iso.string(from: asset.uploadedAt),
                asset.profileName,
                asset.bucket,
                asset.objectKey,
                asset.publicURL,
                asset.originalFileName,
                asset.mimeType,
                asset.width.map(String.init) ?? "",
                asset.height.map(String.init) ?? "",
                String(asset.originalBytes),
                String(asset.uploadedBytes),
                asset.tags.joined(separator: ";"),
                asset.note,
            ]
            return fields.map(escapeCSV).joined(separator: ",")
        }
        return ([header] + rows).joined(separator: "\n") + "\n"
    }

    private static func escapeCSV(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
