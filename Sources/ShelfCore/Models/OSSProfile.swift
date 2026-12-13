import Foundation

/// 阿里云 OSS 常用地域清单（Region ID 遵循 V4 签名规范，不含 `oss-` 前缀）。
public struct AliyunRegion: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let displayName: String

    public init(id: String, displayName: String) {
        self.id = Self.normalize(id)
        self.displayName = displayName
    }

    public var defaultEndpoint: String {
        "oss-\(id).aliyuncs.com"
    }

    public static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("https://") { value.removeFirst("https://".count) }
        if value.hasPrefix("http://") { value.removeFirst("http://".count) }
        if let firstPart = value.split(separator: ".").first {
            value = String(firstPart)
        }
        if value.hasPrefix("oss-") {
            value.removeFirst("oss-".count)
        }
        return value
    }

    public static let presets: [AliyunRegion] = [
        .init(id: "cn-hangzhou", displayName: "华东1（杭州）"),
        .init(id: "cn-shanghai", displayName: "华东2（上海）"),
        .init(id: "cn-nanjing", displayName: "华东5（南京）"),
        .init(id: "cn-fuzhou", displayName: "华东6（福州）"),
        .init(id: "cn-qingdao", displayName: "华北1（青岛）"),
        .init(id: "cn-beijing", displayName: "华北2（北京）"),
        .init(id: "cn-zhangjiakou", displayName: "华北3（张家口）"),
        .init(id: "cn-huhehaote", displayName: "华北5（呼和浩特）"),
        .init(id: "cn-shenzhen", displayName: "华南1（深圳）"),
        .init(id: "cn-guangzhou", displayName: "华南3（广州）"),
        .init(id: "cn-chengdu", displayName: "西南1（成都）"),
        .init(id: "cn-hongkong", displayName: "中国香港"),
        .init(id: "ap-southeast-1", displayName: "新加坡"),
        .init(id: "ap-northeast-1", displayName: "日本（东京）"),
        .init(id: "us-west-1", displayName: "美国（硅谷）"),
        .init(id: "us-east-1", displayName: "美国（弗吉尼亚）"),
        .init(id: "eu-central-1", displayName: "德国（法兰克福）"),
        .init(id: "eu-west-1", displayName: "英国（伦敦）"),
    ]
}

/// 运行时敏感凭证（永不写入普通 JSON，仅存系统钥匙串或运行时 `.env`）。
public struct OSSCredentials: Sendable, Equatable {
    public var accessKeyID: String
    public var accessKeySecret: String
    public var securityToken: String?

    public init(accessKeyID: String, accessKeySecret: String, securityToken: String? = nil) {
        self.accessKeyID = accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accessKeySecret = accessKeySecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = securityToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.securityToken = (trimmedToken?.isEmpty == false) ? trimmedToken : nil
    }

    public var isComplete: Bool {
        !accessKeyID.isEmpty && !accessKeySecret.isEmpty
    }
}

/// 单个阿里云 OSS 图床配置方案（支持多场景切换：如博客 Markdown、官网静态资源、私有草稿）。
public struct OSSProfile: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var region: String
    public var endpointOverride: String
    public var bucket: String
    public var accessKeyID: String
    public var customDomain: String
    public var basePath: String
    public var pathTemplate: String
    public var isPrivateBucket: Bool
    public var useHTTPS: Bool
    public var cacheControl: String
    public var defaultLinkFormat: LinkFormatKind
    public var defaultStylePresetID: UUID?
    public var optimization: OptimizationConfig
    public var metadata: [String: JSONValue]

    public init(
        id: UUID = UUID(),
        name: String = "默认图床",
        region: String = "cn-hangzhou",
        endpointOverride: String = "",
        bucket: String = "",
        accessKeyID: String = "",
        customDomain: String = "",
        basePath: String = "images",
        pathTemplate: String = "{year}/{month}/{slug}-{shortHash}.{ext}",
        isPrivateBucket: Bool = false,
        useHTTPS: Bool = true,
        cacheControl: String = "public, max-age=31536000, immutable",
        defaultLinkFormat: LinkFormatKind = .markdown,
        defaultStylePresetID: UUID? = nil,
        optimization: OptimizationConfig = .markdownBalanced,
        metadata: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.name = name
        self.region = AliyunRegion.normalize(region)
        self.endpointOverride = endpointOverride
        self.bucket = bucket.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accessKeyID = accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customDomain = customDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        self.basePath = basePath
        self.pathTemplate = pathTemplate
        self.isPrivateBucket = isPrivateBucket
        self.useHTTPS = useHTTPS
        self.cacheControl = cacheControl
        self.defaultLinkFormat = defaultLinkFormat
        self.defaultStylePresetID = defaultStylePresetID
        self.optimization = optimization
        self.metadata = metadata
    }

    public var normalizedRegion: String {
        AliyunRegion.normalize(region)
    }

    public var endpointHost: String {
        let custom = endpointOverride
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !custom.isEmpty {
            return custom
        }
        return "oss-\(normalizedRegion).aliyuncs.com"
    }

    /// 实际 OSS REST API Host（Virtual-Hosted Style: `<bucket>.<endpoint>`）
    public var apiHost: String {
        let cleanBucket = bucket.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanBucket.isEmpty {
            return endpointHost
        }
        if endpointHost.hasPrefix("\(cleanBucket).") {
            return endpointHost
        }
        return "\(cleanBucket).\(endpointHost)"
    }

    public var scheme: String {
        useHTTPS ? "https" : "http"
    }

    /// 对外访问基础域名（优先使用绑定的自定义 CDN 域名）
    public var publicBaseURLString: String {
        let trimmed = customDomain
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !trimmed.isEmpty {
            if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
                return trimmed
            }
            return "\(scheme)://\(trimmed)"
        }
        return "\(scheme)://\(apiHost)"
    }

    /// 拼接对象的公开访问 URL（正确对路径段进行百分号编码）。
    public func publicURL(for objectKey: String) -> URL? {
        let cleanKey = objectKey.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedPath = Self.encodeObjectKeyForURLPath(cleanKey)
        let full = encodedPath.isEmpty ? publicBaseURLString : "\(publicBaseURLString)/\(encodedPath)"
        return URL(string: full)
    }

    public var isConfiguredBasic: Bool {
        !bucket.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !normalizedRegion.isEmpty &&
        !accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public static func encodeObjectKeyForURLPath(_ key: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        return key
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { segment in
                String(segment).addingPercentEncoding(withAllowedCharacters: allowed) ?? String(segment)
            }
            .joined(separator: "/")
    }
}
