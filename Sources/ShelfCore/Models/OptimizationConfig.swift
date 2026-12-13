import Foundation

/// 上传前本地硬件优化目标格式（基于 macOS 26 原生 ImageIO 硬件编码）。
public enum ImageOutputFormat: String, Sendable, Codable, Equatable, Hashable, CaseIterable, Identifiable {
    case original
    case avif
    case jpeg
    case png
    case heic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: "保持原格式"
        case .avif: "AVIF（网站高压缩）"
        case .jpeg: "JPEG（通用兼容）"
        case .png: "PNG（无损透明）"
        case .heic: "HEIC（Apple 生态）"
        }
    }

    public var fileExtension: String? {
        switch self {
        case .original: nil
        case .avif: "avif"
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        }
    }

    public var mimeType: String? {
        switch self {
        case .original: nil
        case .avif: "image/avif"
        case .jpeg: "image/jpeg"
        case .png: "image/png"
        case .heic: "image/heic"
        }
    }
}

/// 上传前智能优化策略。
public struct OptimizationConfig: Sendable, Codable, Equatable, Hashable {
    public var enabled: Bool
    public var outputFormat: ImageOutputFormat
    /// 编码质量 0.1 ... 1.0
    public var quality: Double
    /// 限制最长边（像素），nil 表示不缩放；仅缩小绝不放大
    public var maxEdge: Int?
    /// 目标体积上限（KB），nil 表示不限；自动二分逼近最高可用画质
    public var maxFileSizeKB: Int?
    /// 擦除 EXIF / GPS 拍摄定位等隐私元数据
    public var stripMetadata: Bool
    /// 多帧动图 GIF 自动跳过栅格压缩原样直传
    public var skipAnimatedGIF: Bool
    /// SVG 矢量图自动原样直传
    public var skipSVG: Bool
    /// 上传前 SHA-256 哈希去重，同一 Profile 已有完全相同图片时直接复用
    public var deduplicateByHash: Bool
    /// 未强制转格式时，若压缩后反而更大则保留原文件
    public var preserveOriginalIfLarger: Bool

    public init(
        enabled: Bool = true,
        outputFormat: ImageOutputFormat = .original,
        quality: Double = 0.84,
        maxEdge: Int? = 2048,
        maxFileSizeKB: Int? = nil,
        stripMetadata: Bool = true,
        skipAnimatedGIF: Bool = true,
        skipSVG: Bool = true,
        deduplicateByHash: Bool = true,
        preserveOriginalIfLarger: Bool = true
    ) {
        self.enabled = enabled
        self.outputFormat = outputFormat
        self.quality = min(max(quality, 0.1), 1.0)
        self.maxEdge = maxEdge
        self.maxFileSizeKB = maxFileSizeKB
        self.stripMetadata = stripMetadata
        self.skipAnimatedGIF = skipAnimatedGIF
        self.skipSVG = skipSVG
        self.deduplicateByHash = deduplicateByHash
        self.preserveOriginalIfLarger = preserveOriginalIfLarger
    }

    /// 写 Markdown 均衡预设：去隐私、限 2048px、保留格式与清晰度
    public static let markdownBalanced = OptimizationConfig(
        enabled: true,
        outputFormat: .original,
        quality: 0.84,
        maxEdge: 2048,
        maxFileSizeKB: nil,
        stripMetadata: true,
        skipAnimatedGIF: true,
        skipSVG: true,
        deduplicateByHash: true,
        preserveOriginalIfLarger: true
    )

    /// 做网站性能预设：自动转 AVIF、限 1920px、卡死 ≤ 300 KB
    public static let websitePerformance = OptimizationConfig(
        enabled: true,
        outputFormat: .avif,
        quality: 0.80,
        maxEdge: 1920,
        maxFileSizeKB: 300,
        stripMetadata: true,
        skipAnimatedGIF: true,
        skipSVG: true,
        deduplicateByHash: true,
        preserveOriginalIfLarger: false
    )

    /// 原图直传预设：不做压缩与缩放
    public static let losslessOriginal = OptimizationConfig(
        enabled: false,
        outputFormat: .original,
        quality: 1.0,
        maxEdge: nil,
        maxFileSizeKB: nil,
        stripMetadata: false,
        skipAnimatedGIF: true,
        skipSVG: true,
        deduplicateByHash: true,
        preserveOriginalIfLarger: true
    )
}
