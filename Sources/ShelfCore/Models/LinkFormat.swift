import Foundation

/// 链接输出格式种类（覆盖 Markdown 写作与前端网站开发全场景）。
public enum LinkFormatKind: String, Sendable, Codable, Equatable, Hashable, CaseIterable, Identifiable {
    case markdown
    case htmlImage
    case htmlPicture
    case url
    case jsxImage
    case cssBackground
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .markdown: "Markdown"
        case .htmlImage: "HTML <img>"
        case .htmlPicture: "响应式 <picture>"
        case .url: "纯链接 URL"
        case .jsxImage: "Next.js / JSX"
        case .cssBackground: "CSS Background"
        case .custom: "自定义模板"
        }
    }

    public var shortLabel: String {
        switch self {
        case .markdown: "MD"
        case .htmlImage: "IMG"
        case .htmlPicture: "Picture"
        case .url: "URL"
        case .jsxImage: "JSX"
        case .cssBackground: "CSS"
        case .custom: "自定义"
        }
    }
}

/// 阿里云 OSS 图片缩放模式。
public enum OSSResizeMode: String, Sendable, Codable, Equatable, Hashable, CaseIterable, Identifiable {
    case lfit
    case mfit
    case fill
    case pad
    case fixed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .lfit: "等比限宽（lfit）"
        case .mfit: "等比覆盖（mfit）"
        case .fill: "居中裁剪（fill）"
        case .pad: "留白填充（pad）"
        case .fixed: "强制拉伸（fixed）"
        }
    }
}

/// 阿里云 OSS 云端转码输出格式。
public enum OSSCloudFormat: String, Sendable, Codable, Equatable, Hashable, CaseIterable, Identifiable {
    case webp
    case avif
    case jpg
    case png
    case heic

    public var id: String { rawValue }

    public var displayName: String {
        rawValue.uppercased()
    }
}

/// 阿里云 OSS `x-oss-process` 参数规则模型。
public struct OSSProcessRules: Sendable, Codable, Equatable, Hashable {
    public var autoOrient: Bool
    public var resizeWidth: Int?
    public var resizeHeight: Int?
    public var resizeMode: OSSResizeMode
    public var limitNoUpscale: Bool
    public var quality: Int?
    public var format: OSSCloudFormat?
    public var interlace: Bool

    public init(
        autoOrient: Bool = true,
        resizeWidth: Int? = nil,
        resizeHeight: Int? = nil,
        resizeMode: OSSResizeMode = .lfit,
        limitNoUpscale: Bool = true,
        quality: Int? = nil,
        format: OSSCloudFormat? = nil,
        interlace: Bool = false
    ) {
        self.autoOrient = autoOrient
        self.resizeWidth = resizeWidth
        self.resizeHeight = resizeHeight
        self.resizeMode = resizeMode
        self.limitNoUpscale = limitNoUpscale
        self.quality = quality
        self.format = format
        self.interlace = interlace
    }

    /// 拼装阿里云 OSS 标准 `x-oss-process` 参数值（如 `image/auto-orient,1/resize,m_lfit,w_1200,limit_1/quality,q_82/format,webp`）。
    public var processString: String? {
        var actions: [String] = []
        if autoOrient {
            actions.append("auto-orient,1")
        }
        if resizeWidth != nil || resizeHeight != nil {
            var params = ["m_\(resizeMode.rawValue)"]
            if let w = resizeWidth, w > 0 { params.append("w_\(w)") }
            if let h = resizeHeight, h > 0 { params.append("h_\(h)") }
            if limitNoUpscale { params.append("limit_1") }
            actions.append("resize," + params.joined(separator: ","))
        }
        if let q = quality, (1...100).contains(q) {
            actions.append("quality,q_\(q)")
        }
        if interlace && (format == nil || format == .jpg) {
            actions.append("interlace,1")
        }
        if let fmt = format {
            actions.append("format,\(fmt.rawValue)")
        }
        guard !actions.isEmpty else { return nil }
        return "image/" + actions.joined(separator: "/")
    }
}

/// 阿里云 OSS 图片处理模式：无处理、命名样式（`style/xxx`）或可视化参数规则。
public enum OSSImageProcess: Sendable, Codable, Equatable, Hashable {
    case none
    case namedStyle(String)
    case rules(OSSProcessRules)

    public var queryValue: String? {
        switch self {
        case .none:
            return nil
        case .namedStyle(let style):
            let trimmed = style.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if trimmed.hasPrefix("style/") || trimmed.hasPrefix("image/") {
                return trimmed
            }
            return "style/\(trimmed)"
        case .rules(let rules):
            return rules.processString
        }
    }

    public func applying(to rawURLString: String) -> String {
        guard let value = queryValue else { return rawURLString }
        // SVG 与 GIF 不附加栅格图片处理，避免破坏矢量或动图
        let lower = rawURLString.lowercased()
        if lower.hasSuffix(".svg") || lower.hasSuffix(".gif") {
            return rawURLString
        }
        let separator = rawURLString.contains("?") ? "&" : "?"
        return "\(rawURLString)\(separator)x-oss-process=\(value)"
    }
}

/// 可保存复用的阿里云 OSS 图片样式预设。
public struct OSSStylePreset: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var note: String
    public var process: OSSImageProcess
    public var isBuiltIn: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        note: String = "",
        process: OSSImageProcess,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.note = note
        self.process = process
        self.isBuiltIn = isBuiltIn
    }

    public static let noneID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public static let blogWebPID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    public static let siteAVIFID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    public static let thumbWebPID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!

    public static let builtIns: [OSSStylePreset] = [
        OSSStylePreset(
            id: noneID,
            name: "原图直出",
            note: "不附加 x-oss-process 参数",
            process: .none,
            isBuiltIn: true
        ),
        OSSStylePreset(
            id: blogWebPID,
            name: "博客正文 WebP · 1200w",
            note: "Markdown 文章推荐：限宽 1200px + WebP + 82 质量",
            process: .rules(OSSProcessRules(
                autoOrient: true,
                resizeWidth: 1200,
                resizeMode: .lfit,
                limitNoUpscale: true,
                quality: 82,
                format: .webp
            )),
            isBuiltIn: true
        ),
        OSSStylePreset(
            id: siteAVIFID,
            name: "网站封面 AVIF · 1600w",
            note: "网站首屏 / Hero 图推荐：限宽 1600px + AVIF + 80 质量",
            process: .rules(OSSProcessRules(
                autoOrient: true,
                resizeWidth: 1600,
                resizeMode: .lfit,
                limitNoUpscale: true,
                quality: 80,
                format: .avif
            )),
            isBuiltIn: true
        ),
        OSSStylePreset(
            id: thumbWebPID,
            name: "卡片缩略图 WebP · 480w",
            note: "列表卡片 / 预览缩略图",
            process: .rules(OSSProcessRules(
                autoOrient: true,
                resizeWidth: 480,
                resizeMode: .lfit,
                limitNoUpscale: true,
                quality: 78,
                format: .webp
            )),
            isBuiltIn: true
        ),
    ]
}

/// 面向 Markdown 写作与网站开发的智能链接格式化引擎。
public enum LinkFormatter {
    public static let defaultCustomTemplate = "![{alt}]({processUrl})"

    public static func format(
        url: String,
        alt: String,
        filename: String,
        width: Int? = nil,
        height: Int? = nil,
        format: LinkFormatKind,
        process: OSSImageProcess = .none,
        customTemplate: String = defaultCustomTemplate
    ) -> String {
        let processedURL = process.applying(to: url)
        let escapedAlt = escapeHTMLAttribute(alt)
        let cleanAlt = alt.replacingOccurrences(of: "]", with: "\\]")

        switch format {
        case .markdown:
            return "![\(cleanAlt)](\(processedURL))"

        case .url:
            return processedURL

        case .htmlImage:
            var attrs = [
                "src=\"\(processedURL)\"",
                "alt=\"\(escapedAlt)\"",
            ]
            if let width, width > 0 { attrs.append("width=\"\(width)\"") }
            if let height, height > 0 { attrs.append("height=\"\(height)\"") }
            attrs.append("loading=\"lazy\"")
            attrs.append("decoding=\"async\"")
            return "<img \(attrs.joined(separator: " ")) />"

        case .htmlPicture:
            return responsivePictureSnippet(
                rawURL: url,
                fallbackURL: processedURL,
                alt: escapedAlt,
                width: width,
                height: height
            )

        case .jsxImage:
            var props = [
                "src=\"\(processedURL)\"",
                "alt=\"\(escapedAlt)\"",
            ]
            if let width, width > 0 { props.append("width={\(width)}") }
            if let height, height > 0 { props.append("height={\(height)}") }
            props.append("loading=\"lazy\"")
            return "<Image \(props.joined(separator: " ")) />"

        case .cssBackground:
            return "background-image: url('\(processedURL)');"

        case .custom:
            let tpl = customTemplate.isEmpty ? defaultCustomTemplate : customTemplate
            return tpl
                .replacingOccurrences(of: "{processUrl}", with: processedURL)
                .replacingOccurrences(of: "{url}", with: url)
                .replacingOccurrences(of: "{alt}", with: alt)
                .replacingOccurrences(of: "{filename}", with: filename)
                .replacingOccurrences(of: "{width}", with: width.map(String.init) ?? "")
                .replacingOccurrences(of: "{height}", with: height.map(String.init) ?? "")
        }
    }

    public static func format(
        asset: UploadAsset,
        format: LinkFormatKind,
        process: OSSImageProcess = .none,
        customTemplate: String = defaultCustomTemplate
    ) -> String {
        Self.format(
            url: asset.publicURL,
            alt: asset.displayAlt,
            filename: asset.originalFileName,
            width: asset.width,
            height: asset.height,
            format: format,
            process: process,
            customTemplate: customTemplate
        )
    }

    /// 生成网站生产级响应式 `<picture>` 标签（阿里云 OSS 实时 AVIF + WebP + 多断点赞 srcset）。
    public static func responsivePictureSnippet(
        rawURL: String,
        fallbackURL: String,
        alt: String,
        width: Int?,
        height: Int?,
        breakpoints: [Int] = [480, 800, 1200, 1600]
    ) -> String {
        let lower = rawURL.lowercased()
        if lower.hasSuffix(".svg") || lower.hasSuffix(".gif") {
            return format(
                url: rawURL,
                alt: alt,
                filename: "",
                width: width,
                height: height,
                format: .htmlImage
            )
        }
        let effectiveWidths: [Int]
        if let maxW = width, maxW > 0 {
            let filtered = breakpoints.filter { $0 <= maxW }
            effectiveWidths = filtered.isEmpty ? [maxW] : filtered
        } else {
            effectiveWidths = breakpoints
        }

        func buildSrcset(cloudFormat: OSSCloudFormat) -> String {
            effectiveWidths.map { w in
                let proc = OSSImageProcess.rules(OSSProcessRules(
                    autoOrient: true,
                    resizeWidth: w,
                    resizeMode: .lfit,
                    limitNoUpscale: true,
                    quality: 80,
                    format: cloudFormat
                ))
                return "\(proc.applying(to: rawURL)) \(w)w"
            }.joined(separator: ", ")
        }

        var imgAttrs = [
            "src=\"\(fallbackURL)\"",
            "alt=\"\(alt)\"",
        ]
        if let width, width > 0 { imgAttrs.append("width=\"\(width)\"") }
        if let height, height > 0 { imgAttrs.append("height=\"\(height)\"") }
        imgAttrs.append("loading=\"lazy\"")
        imgAttrs.append("decoding=\"async\"")

        return """
        <picture>
          <source type="image/avif" srcset="\(buildSrcset(cloudFormat: .avif))" sizes="(max-width: 768px) 100vw, 1200px" />
          <source type="image/webp" srcset="\(buildSrcset(cloudFormat: .webp))" sizes="(max-width: 768px) 100vw, 1200px" />
          <img \(imgAttrs.joined(separator: " ")) />
        </picture>
        """
    }

    public static func openGraphMeta(url: String, width: Int? = nil, height: Int? = nil) -> String {
        var lines = ["<meta property=\"og:image\" content=\"\(url)\" />"]
        if let width, width > 0 {
            lines.append("<meta property=\"og:image:width\" content=\"\(width)\" />")
        }
        if let height, height > 0 {
            lines.append("<meta property=\"og:image:height\" content=\"\(height)\" />")
        }
        return lines.joined(separator: "\n")
    }

    private static func escapeHTMLAttribute(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
