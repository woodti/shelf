import Foundation

public enum UploadSource: String, Sendable, Codable, Equatable, Hashable {
    case drop
    case clipboard
    case filePicker
    case cloudSync
    case markdownMigration
    case cli
    case picgoCompat
    case mcp

    public var displayName: String {
        switch self {
        case .drop: "拖拽上传"
        case .clipboard: "剪贴板"
        case .filePicker: "文件选择"
        case .cloudSync: "云端同步"
        case .markdownMigration: "Markdown 迁移"
        case .cli: "命令行 CLI"
        case .picgoCompat: "编辑器插件"
        case .mcp: "AI MCP"
        }
    }
}

/// 单条已上传图床资产记录。
public struct UploadAsset: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var profileID: UUID
    public var profileName: String
    public var bucket: String
    public var objectKey: String
    public var publicURL: String
    public var originalFileName: String
    public var altText: String
    public var mimeType: String
    public var width: Int?
    public var height: Int?
    public var originalBytes: Int
    public var uploadedBytes: Int
    public var sha256: String
    public var eTag: String?
    public var uploadedAt: Date
    public var tags: [String]
    public var note: String
    public var source: UploadSource
    public var metadata: [String: JSONValue]

    public init(
        id: UUID = UUID(),
        profileID: UUID,
        profileName: String,
        bucket: String,
        objectKey: String,
        publicURL: String,
        originalFileName: String,
        altText: String = "",
        mimeType: String,
        width: Int? = nil,
        height: Int? = nil,
        originalBytes: Int,
        uploadedBytes: Int,
        sha256: String,
        eTag: String? = nil,
        uploadedAt: Date = Date(),
        tags: [String] = [],
        note: String = "",
        source: UploadSource = .drop,
        metadata: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.profileID = profileID
        self.profileName = profileName
        self.bucket = bucket
        self.objectKey = objectKey
        self.publicURL = publicURL
        self.originalFileName = originalFileName
        self.altText = altText
        self.mimeType = mimeType
        self.width = width
        self.height = height
        self.originalBytes = originalBytes
        self.uploadedBytes = uploadedBytes
        self.sha256 = sha256
        self.eTag = eTag
        self.uploadedAt = uploadedAt
        self.tags = tags
        self.note = note
        self.source = source
        self.metadata = metadata
    }

    public var displayAlt: String {
        if !altText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return altText
        }
        return URL(fileURLWithPath: originalFileName).deletingPathExtension().lastPathComponent
    }

    public var dimensionsText: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width) × \(height)"
    }

    public var savedBytes: Int {
        max(0, originalBytes - uploadedBytes)
    }

    public var savedPercentage: Double {
        guard originalBytes > 0, uploadedBytes < originalBytes else { return 0 }
        return Double(originalBytes - uploadedBytes) / Double(originalBytes) * 100.0
    }

    public var fileExtension: String {
        URL(fileURLWithPath: objectKey).pathExtension.lowercased()
    }
}

/// 阿里云 OSS 实时列表项（对象或虚拟目录）。
public struct CloudObjectItem: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var isFolder: Bool
    public var size: Int
    public var lastModified: Date?
    public var eTag: String?
    public var storageClass: String?

    public init(
        key: String,
        isFolder: Bool,
        size: Int = 0,
        lastModified: Date? = nil,
        eTag: String? = nil,
        storageClass: String? = nil
    ) {
        self.key = key
        self.isFolder = isFolder
        self.size = size
        self.lastModified = lastModified
        self.eTag = eTag
        self.storageClass = storageClass
    }

    public var displayName: String {
        let trimmed = key.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let last = trimmed.split(separator: "/").last {
            return String(last)
        }
        return key
    }

    public var isImage: Bool {
        guard !isFolder else { return false }
        let ext = URL(fileURLWithPath: key).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "avif", "gif", "svg", "heic", "heif", "bmp", "ico", "tiff"].contains(ext)
    }
}

/// 阿里云 OSS ListObjectsV2 分页响应。
public struct CloudListResult: Sendable, Equatable {
    public var prefix: String
    public var folders: [CloudObjectItem]
    public var objects: [CloudObjectItem]
    public var isTruncated: Bool
    public var nextContinuationToken: String?

    public init(
        prefix: String,
        folders: [CloudObjectItem],
        objects: [CloudObjectItem],
        isTruncated: Bool,
        nextContinuationToken: String?
    ) {
        self.prefix = prefix
        self.folders = folders
        self.objects = objects
        self.isTruncated = isTruncated
        self.nextContinuationToken = nextContinuationToken
    }
}
