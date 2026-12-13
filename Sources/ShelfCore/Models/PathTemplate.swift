import Foundation

/// 阿里云 OSS 对象路径模板引擎。
/// 支持变量：`{year}` `{month}` `{day}` `{yyyyMMdd}` `{HHmmss}` `{timestamp}` `{uuid}` `{shortHash}` `{filename}` `{slug}` `{ext}` `{width}` `{height}`
public enum PathTemplate {
    public struct Context: Sendable {
        public var originalBaseName: String
        public var fileExtension: String
        public var contentHash: String
        public var date: Date
        public var width: Int?
        public var height: Int?
        public var uuid: String

        public init(
            originalBaseName: String,
            fileExtension: String,
            contentHash: String,
            date: Date = Date(),
            width: Int? = nil,
            height: Int? = nil,
            uuid: String = UUID().uuidString.lowercased()
        ) {
            self.originalBaseName = originalBaseName
            self.fileExtension = fileExtension.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            self.contentHash = contentHash
            self.date = date
            self.width = width
            self.height = height
            self.uuid = uuid
        }
    }

    public static let availableTokens: [(token: String, description: String)] = [
        ("{year}", "4位年份（如 2026）"),
        ("{month}", "2位月份（如 12）"),
        ("{day}", "2位日期（如 13）"),
        ("{yyyyMMdd}", "紧凑日期（20261213）"),
        ("{HHmmss}", "时分秒（153045）"),
        ("{timestamp}", "Unix 秒级时间戳"),
        ("{slug}", "URL 安全文件名"),
        ("{filename}", "原始文件名（去扩展名）"),
        ("{shortHash}", "内容 SHA-256 前 8 位"),
        ("{uuid}", "随机短 UUID"),
        ("{ext}", "最终文件扩展名"),
        ("{width}", "图片宽度（像素）"),
        ("{height}", "图片高度（像素）"),
    ]

    public static func render(
        basePath: String,
        template: String,
        context: Context,
        timeZone: TimeZone = .current
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: context.date)

        let year = String(format: "%04d", comps.year ?? 2026)
        let month = String(format: "%02d", comps.month ?? 1)
        let day = String(format: "%02d", comps.day ?? 1)
        let hhmmss = String(format: "%02d%02d%02d", comps.hour ?? 0, comps.minute ?? 0, comps.second ?? 0)
        let shortHash = String(context.contentHash.prefix(8))
        let shortUUID = String(context.uuid.replacingOccurrences(of: "-", with: "").prefix(8))
        let cleanFilename = sanitizeFileName(context.originalBaseName)
        let slug = slugify(context.originalBaseName)
        let ext = context.fileExtension.isEmpty ? "bin" : context.fileExtension

        let effectiveTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "{year}/{month}/{slug}-{shortHash}.{ext}"
            : template

        var rendered = effectiveTemplate
            .replacingOccurrences(of: "{year}", with: year)
            .replacingOccurrences(of: "{month}", with: month)
            .replacingOccurrences(of: "{day}", with: day)
            .replacingOccurrences(of: "{yyyyMMdd}", with: "\(year)\(month)\(day)")
            .replacingOccurrences(of: "{HHmmss}", with: hhmmss)
            .replacingOccurrences(of: "{timestamp}", with: String(Int(context.date.timeIntervalSince1970)))
            .replacingOccurrences(of: "{shortHash}", with: shortHash.isEmpty ? shortUUID : shortHash)
            .replacingOccurrences(of: "{uuid}", with: shortUUID)
            .replacingOccurrences(of: "{filename}", with: cleanFilename)
            .replacingOccurrences(of: "{slug}", with: slug)
            .replacingOccurrences(of: "{ext}", with: ext)
            .replacingOccurrences(of: "{width}", with: context.width.map(String.init) ?? "0")
            .replacingOccurrences(of: "{height}", with: context.height.map(String.init) ?? "0")

        // 如果模板没写扩展名，自动补上
        if !effectiveTemplate.contains("{ext}") && !rendered.lowercased().hasSuffix(".\(ext)") {
            rendered += ".\(ext)"
        }

        return joinObjectKey(basePath: basePath, relativePath: rendered)
    }

    public static func joinObjectKey(basePath: String, relativePath: String) -> String {
        let parts = [basePath, relativePath]
            .flatMap { $0.split(separator: "/") }
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        return parts.joined(separator: "/")
    }

    public static func sanitizeFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "image" }
        let forbidden = CharacterSet(charactersIn: "/\\?%*:|\"<>#")
        let parts = trimmed.components(separatedBy: forbidden).filter { !$0.isEmpty }
        let joined = parts.joined(separator: "-")
        return joined.isEmpty ? "image" : joined
    }

    /// 将中文、空格与特殊字符清洗为整洁的网站 URL Slug（若无 ASCII 字母数字则回退为 `img`）。
    public static func slugify(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "img" }
        // 尝试 Latin 转写（便于中文标题生成可读英文拼音 slug），失败则直接过滤 ASCII
        let latin = trimmed.applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? trimmed
        let lowered = latin.lowercased()
        var out = ""
        var lastWasHyphen = false
        for scalar in lowered.unicodeScalars {
            if (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57) {
                out.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !out.isEmpty && !lastWasHyphen {
                out.append("-")
                lastWasHyphen = true
            }
        }
        let cleaned = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if cleaned.isEmpty {
            return "img"
        }
        return String(cleaned.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
