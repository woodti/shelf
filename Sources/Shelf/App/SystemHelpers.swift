import AppKit
import Foundation
import UniformTypeIdentifiers

/// macOS 剪贴板与系统文件面板辅助工具。
@MainActor
public enum SystemHelpers {
    public struct ClipboardImagePayload {
        public let data: Data
        public let fileName: String
    }

    public static var pasteboardChangeCount: Int {
        NSPasteboard.general.changeCount
    }

    /// 从系统剪贴板读取图片文件或截图位图（优先保留原始文件字节，其次 PNG/TIFF）。
    public static func readClipboardImage() -> ClipboardImagePayload? {
        let pb = NSPasteboard.general

        // 1. 若剪贴板包含从访达复制的图片文件 URL
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL] {
            for url in urls where isSupportedImageFile(url) {
                if let data = try? Data(contentsOf: url), !data.isEmpty {
                    return ClipboardImagePayload(data: data, fileName: url.lastPathComponent)
                }
            }
        }

        let stamp = timestampString()

        // 2. 直接读取 PNG 数据
        if let pngData = pb.data(forType: .png), !pngData.isEmpty {
            return ClipboardImagePayload(data: pngData, fileName: "clipboard-\(stamp).png")
        }

        // 3. 读取 TIFF（系统截图常见）并转为 PNG 数据便于后续处理
        if let tiffData = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiffData),
           let pngData = rep.representation(using: .png, properties: [:])
        {
            return ClipboardImagePayload(data: pngData, fileName: "screenshot-\(stamp).png")
        }

        // 4. 其他图片类型回退（如 JPEG / WebP / HEIC）
        let extraTypes: [(NSPasteboard.PasteboardType, String)] = [
            (NSPasteboard.PasteboardType("public.jpeg"), "jpg"),
            (NSPasteboard.PasteboardType("org.webmproject.webp"), "webp"),
            (NSPasteboard.PasteboardType("public.heic"), "heic"),
            (NSPasteboard.PasteboardType("com.compuserve.gif"), "gif"),
        ]
        for (type, ext) in extraTypes {
            if let data = pb.data(forType: type), !data.isEmpty {
                return ClipboardImagePayload(data: data, fileName: "clipboard-\(stamp).\(ext)")
            }
        }

        return nil
    }

    public static func hasClipboardImage() -> Bool {
        let pb = NSPasteboard.general
        if pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil {
            return true
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            return urls.contains(where: isSupportedImageFile)
        }
        return false
    }

    public static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    public static func isSupportedImageFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "webp", "avif", "heic", "heif", "gif", "svg", "bmp", "ico", "tiff", "tif"].contains(ext)
    }

    public static func pickImageFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = "选择要上传到阿里云 OSS 的图片"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .svg]
        return panel.runModal() == .OK ? panel.urls : []
    }

    public static func pickMarkdownTargets() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = "选择 Markdown 文件或文章文件夹"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        var types: [UTType] = [.folder]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        if let mdx = UTType(filenameExtension: "mdx") { types.append(mdx) }
        panel.allowedContentTypes = types
        return panel.runModal() == .OK ? panel.urls : []
    }

    public static func pickJSONImportFile() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "导入图床管家配置与历史（JSON）"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json]
        return panel.runModal() == .OK ? panel.url : nil
    }

    public static func pickSaveLocation(defaultName: String, contentType: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    public static func formatBytes(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    public static func formatRelativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    public static var bundledCLIPath: String {
        let appHelper = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/shelf")
            .path
        if FileManager.default.isExecutableFile(atPath: appHelper) {
            return appHelper
        }
        return "/Applications/Shelf.app/Contents/Helpers/shelf"
    }

    private static func timestampString() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}
