import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct OptimizedImagePayload: Sendable, Equatable {
    public let data: Data
    public let fileExtension: String
    public let mimeType: String
    public let width: Int?
    public let height: Int?
    public let originalBytes: Int
    public let optimizedBytes: Int
    public let sha256: String
    public let wasOptimized: Bool
    public let passthroughReason: String?

    public init(
        data: Data,
        fileExtension: String,
        mimeType: String,
        width: Int?,
        height: Int?,
        originalBytes: Int,
        optimizedBytes: Int,
        sha256: String,
        wasOptimized: Bool,
        passthroughReason: String? = nil
    ) {
        self.data = data
        self.fileExtension = fileExtension
        self.mimeType = mimeType
        self.width = width
        self.height = height
        self.originalBytes = originalBytes
        self.optimizedBytes = optimizedBytes
        self.sha256 = sha256
        self.wasOptimized = wasOptimized
        self.passthroughReason = passthroughReason
    }
}

/// 纯 Swift 原生 Apple Silicon 图片预处理器（基于 ImageIO / CoreGraphics，零第三方依赖）。
public enum ImageOptimizer {
    public static func optimize(
        data: Data,
        originalFileName: String,
        config: OptimizationConfig
    ) -> OptimizedImagePayload {
        let originalExt = detectExtension(data: data, fileName: originalFileName)
        let originalMime = mimeType(forExtension: originalExt)
        let rawDimensions = inspectDimensions(data: data)

        // 1. SVG 矢量图直通
        if config.skipSVG && isSVG(data: data, ext: originalExt) {
            return makePassthrough(
                data: data,
                ext: "svg",
                mime: "image/svg+xml",
                dimensions: rawDimensions,
                reason: "SVG 矢量图原样直传"
            )
        }

        // 2. 未开启优化直接直通
        guard config.enabled else {
            return makePassthrough(
                data: data,
                ext: originalExt,
                mime: originalMime,
                dimensions: rawDimensions,
                reason: "未开启上传前压缩"
            )
        }

        // 3. 检测非图片文件或无法解码文件
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return makePassthrough(
                data: data,
                ext: originalExt,
                mime: originalMime,
                dimensions: rawDimensions,
                reason: "非栅格图片原样直传"
            )
        }

        let frameCount = CGImageSourceGetCount(source)
        let sourceUTI = (CGImageSourceGetType(source) as String?) ?? ""

        // 4. 多帧动图 GIF / APNG 直通保护
        if config.skipAnimatedGIF && frameCount > 1 && sourceUTI == UTType.gif.identifier {
            return makePassthrough(
                data: data,
                ext: "gif",
                mime: "image/gif",
                dimensions: rawDimensions,
                reason: "多帧 GIF 动图原样直传"
            )
        }

        // 5. 生成已归正方向的 CGImage（若超过 maxEdge 则按比例缩小，绝不放大）
        guard let cgImage = decodeNormalizedImage(source: source, maxEdge: config.maxEdge, rawDimensions: rawDimensions) else {
            return makePassthrough(
                data: data,
                ext: originalExt,
                mime: originalMime,
                dimensions: rawDimensions,
                reason: "解码跳过"
            )
        }

        let targetSpec = resolveTargetFormat(requested: config.outputFormat, sourceUTI: sourceUTI, originalExt: originalExt)
        let maxBytes = config.maxFileSizeKB.map { max(10, $0) * 1024 }

        let encoded: Data?
        if let maxBytes, isLossyUTI(targetSpec.uti) {
            encoded = encodeWithTargetBudget(
                image: cgImage,
                uti: targetSpec.uti,
                initialQuality: config.quality,
                maxBytes: maxBytes,
                stripMetadata: config.stripMetadata,
                source: source
            )
        } else {
            encoded = encode(
                image: cgImage,
                uti: targetSpec.uti,
                quality: config.quality,
                stripMetadata: config.stripMetadata,
                source: source
            )
        }

        guard let outData = encoded, !outData.isEmpty else {
            return makePassthrough(
                data: data,
                ext: originalExt,
                mime: originalMime,
                dimensions: (cgImage.width, cgImage.height),
                reason: "编码回退原文件"
            )
        }

        // 若未强制转格式、未缩小尺寸、未要求去 EXIF，且压缩后反而更大，则保留原图
        let didResize: Bool = {
            guard let raw = rawDimensions else { return false }
            return cgImage.width < raw.0 || cgImage.height < raw.1
        }()
        let forcedFormatChange = config.outputFormat != .original && targetSpec.ext != originalExt
        if config.preserveOriginalIfLarger && !forcedFormatChange && !didResize && !config.stripMetadata && outData.count >= data.count {
            return makePassthrough(
                data: data,
                ext: originalExt,
                mime: originalMime,
                dimensions: (cgImage.width, cgImage.height),
                reason: "原图已更小，保留原文件"
            )
        }

        return OptimizedImagePayload(
            data: outData,
            fileExtension: targetSpec.ext,
            mimeType: targetSpec.mime,
            width: cgImage.width,
            height: cgImage.height,
            originalBytes: data.count,
            optimizedBytes: outData.count,
            sha256: OSSSignatureV4.sha256Hex(outData),
            wasOptimized: true,
            passthroughReason: nil
        )
    }

    public static func inspectDimensions(data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            return nil
        }
        guard let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0
        else {
            return nil
        }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        // Orientation 5..8 旋转 90/270 度，宽高互换
        if (5...8).contains(orientation) {
            return (h, w)
        }
        return (w, h)
    }

    public static func mimeType(forExtension ext: String) -> String {
        let lower = ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        switch lower {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "avif": return "image/avif"
        case "heic", "heif": return "image/heic"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "ico": return "image/x-icon"
        case "bmp": return "image/bmp"
        case "tiff", "tif": return "image/tiff"
        case "pdf": return "application/pdf"
        default:
            if let ut = UTType(filenameExtension: lower), let mime = ut.preferredMIMEType {
                return mime
            }
            return "application/octet-stream"
        }
    }

    public static func detectExtension(data: Data, fileName: String) -> String {
        let fromName = URL(fileURLWithPath: fileName).pathExtension.lowercased()
        if !fromName.isEmpty {
            return fromName == "jpeg" ? "jpg" : fromName
        }
        if isSVG(data: data, ext: "") {
            return "svg"
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let typeID = CGImageSourceGetType(source) as String?,
           let ut = UTType(typeID),
           let ext = ut.preferredFilenameExtension
        {
            return ext == "jpeg" ? "jpg" : ext.lowercased()
        }
        return "png"
    }

    // MARK: - Private Helpers

    private static func makePassthrough(
        data: Data,
        ext: String,
        mime: String,
        dimensions: (Int, Int)?,
        reason: String
    ) -> OptimizedImagePayload {
        OptimizedImagePayload(
            data: data,
            fileExtension: ext,
            mimeType: mime,
            width: dimensions?.0,
            height: dimensions?.1,
            originalBytes: data.count,
            optimizedBytes: data.count,
            sha256: OSSSignatureV4.sha256Hex(data),
            wasOptimized: false,
            passthroughReason: reason
        )
    }

    private static func isSVG(data: Data, ext: String) -> Bool {
        if ext.lowercased() == "svg" { return true }
        let prefix = String(data: data.prefix(512), encoding: .utf8)?.lowercased() ?? ""
        return prefix.contains("<svg")
    }

    private static func decodeNormalizedImage(
        source: CGImageSource,
        maxEdge: Int?,
        rawDimensions: (Int, Int)?
    ) -> CGImage? {
        let needsResize: Bool = {
            guard let maxEdge, maxEdge > 0, let raw = rawDimensions else { return false }
            return max(raw.0, raw.1) > maxEdge
        }()

        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if needsResize, let maxEdge {
            options[kCGImageSourceThumbnailMaxPixelSize] = maxEdge
        } else if let raw = rawDimensions {
            options[kCGImageSourceThumbnailMaxPixelSize] = max(raw.0, raw.1)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func resolveTargetFormat(
        requested: ImageOutputFormat,
        sourceUTI: String,
        originalExt: String
    ) -> (uti: String, ext: String, mime: String) {
        let supported = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])

        switch requested {
        case .avif:
            if supported.contains("public.avif") {
                return ("public.avif", "avif", "image/avif")
            }
            return (UTType.jpeg.identifier, "jpg", "image/jpeg")
        case .heic:
            if supported.contains("public.heic") {
                return ("public.heic", "heic", "image/heic")
            }
            return (UTType.jpeg.identifier, "jpg", "image/jpeg")
        case .jpeg:
            return (UTType.jpeg.identifier, "jpg", "image/jpeg")
        case .png:
            return (UTType.png.identifier, "png", "image/png")
        case .original:
            if !sourceUTI.isEmpty && supported.contains(sourceUTI) {
                let ext = originalExt.isEmpty ? (UTType(sourceUTI)?.preferredFilenameExtension ?? "png") : originalExt
                return (sourceUTI, ext, mimeType(forExtension: ext))
            }
            // 原图是 WebP 等系统只读不写的格式，保持高画质转 AVIF 或 PNG
            if supported.contains("public.avif") {
                return ("public.avif", "avif", "image/avif")
            }
            return (UTType.png.identifier, "png", "image/png")
        }
    }

    private static func isLossyUTI(_ uti: String) -> Bool {
        uti == UTType.jpeg.identifier || uti == "public.avif" || uti == "public.heic"
    }

    private static func encode(
        image: CGImage,
        uti: String,
        quality: Double,
        stripMetadata: Bool,
        source: CGImageSource
    ) -> Data? {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, uti as CFString, 1, nil) else {
            return nil
        }

        var props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: min(max(quality, 0.1), 1.0),
            kCGImagePropertyOrientation: 1,
        ]

        // CGImageDestinationAddImage 写入全新 CGImage 时本身不携带原图 EXIF/GPS；
        // 仅在保留元数据时才拷贝原图属性字典，避免 AVIF/HEIC 编码器因 kCFNull 报错。
        if !stripMetadata,
           let existing = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        {
            for (k, v) in existing where k != kCGImagePropertyOrientation {
                props[k] = v
            }
            props[kCGImagePropertyOrientation] = 1
        }

        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            return nil
        }
        return mutableData as Data
    }

    private static func encodeWithTargetBudget(
        image: CGImage,
        uti: String,
        initialQuality: Double,
        maxBytes: Int,
        stripMetadata: Bool,
        source: CGImageSource
    ) -> Data? {
        let startQ = min(max(initialQuality, 0.15), 1.0)
        guard let first = encode(image: image, uti: uti, quality: startQ, stripMetadata: stripMetadata, source: source) else {
            return nil
        }
        if first.count <= maxBytes {
            return first
        }

        var low = 0.12
        var high = startQ
        var bestUnderBudget: Data?
        var smallestSeen = first

        for _ in 0..<7 {
            let mid = (low + high) / 2.0
            guard let candidate = encode(image: image, uti: uti, quality: mid, stripMetadata: stripMetadata, source: source) else {
                break
            }
            if candidate.count < smallestSeen.count {
                smallestSeen = candidate
            }
            if candidate.count <= maxBytes {
                bestUnderBudget = candidate
                low = mid
            } else {
                high = mid
            }
        }

        return bestUnderBudget ?? smallestSeen
    }
}
