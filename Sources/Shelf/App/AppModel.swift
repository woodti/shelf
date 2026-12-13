import AppKit
import Foundation
import Observation
import ShelfCore
import SwiftUI

public enum WorkspaceSection: String, CaseIterable, Identifiable, Hashable {
    case upload
    case history
    case cloud
    case migrate

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .upload: "快速上传"
        case .history: "上传历史"
        case .cloud: "云端空间"
        case .migrate: "Markdown 迁移"
        }
    }

    public var systemImage: String {
        switch self {
        case .upload: "arrow.up.circle"
        case .history: "photo.on.rectangle.angled"
        case .cloud: "icloud"
        case .migrate: "doc.text.magnifyingglass"
        }
    }
}

public enum UploadTaskStatus: Equatable {
    case queued
    case uploading
    case completed(deduplicated: Bool)
    case failed(String)
}

public struct UploadTaskItem: Identifiable, Equatable {
    public let id: UUID
    public let fileName: String
    public let originalBytes: Int
    public var status: UploadTaskStatus
    public var asset: UploadAsset?

    public init(
        id: UUID = UUID(),
        fileName: String,
        originalBytes: Int,
        status: UploadTaskStatus = .queued,
        asset: UploadAsset? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.originalBytes = originalBytes
        self.status = status
        self.asset = asset
    }
}

public struct StatusBanner: Equatable, Identifiable {
    public enum Tone: Equatable {
        case info
        case success
        case warning
        case error
    }

    public let id = UUID()
    public let message: String
    public let tone: Tone
    public let actionTitle: String?
}

@MainActor
@Observable
public final class AppModel {
    // MARK: - Core Dependencies
    public let store: ShelfStore
    public let credentialManager: ProfileCredentialManager
    public let ossClient: AliyunOSSClient
    public let coordinator: UploadCoordinator

    // MARK: - Persistent Document & Undo
    public var document: ShelfDocument
    public var patchEngine = ShelfPatchEngine()

    // MARK: - Navigation & Selection
    public var selectedSection: WorkspaceSection = .upload
    public var selectedAssetID: UUID?
    public var selectedAssetIDs: Set<UUID> = []
    public var inspectorVisible: Bool = true
    public var showCommandPalette: Bool = false
    public var historySearchQuery: String = ""
    public var historyFilterProfileOnly: Bool = false
    public var historyGridMode: Bool = true

    // MARK: - Active Copy Format & Style
    public var selectedLinkFormat: LinkFormatKind
    public var selectedStylePresetID: UUID?

    // MARK: - Upload Queue & Status Banner
    public var uploadTasks: [UploadTaskItem] = []
    public var isUploading: Bool = false
    public var statusBanner: StatusBanner?
    private var bannerDismissTask: Task<Void, Never>?

    // MARK: - Clipboard Watcher
    public var clipboardDetectedPrompt: Bool = false
    private var lastObservedPasteboardCount: Int = 0
    private var clipboardWatchTask: Task<Void, Never>?

    // MARK: - Cloud Browser State
    public var cloudPrefix: String = ""
    public var cloudFolders: [CloudObjectItem] = []
    public var cloudObjects: [CloudObjectItem] = []
    public var cloudNextToken: String?
    public var isLoadingCloud: Bool = false
    public var cloudError: String?
    public var selectedCloudKey: String?
    public var cloudSearchQuery: String = ""

    // MARK: - Markdown Migrator State
    public var scannedMarkdownFiles: [URL] = []
    public var markdownReferences: [MarkdownImageReference] = []
    public var includeRemoteInMigration: Bool = false
    public var migrationStylePresetID: UUID? = OSSStylePreset.noneID
    public var isMigrating: Bool = false
    public var lastMigrationReport: MarkdownMigrationReport?

    // MARK: - Local PicGo Compat Server
    private var compatServer: PicGoCompatServer?
    public var compatServerRunning: Bool = false
    public var compatServerError: String?

    public init(
        store: ShelfStore = ShelfStore(),
        credentialManager: ProfileCredentialManager = ProfileCredentialManager(),
        ossClient: AliyunOSSClient = AliyunOSSClient()
    ) {
        self.store = store
        self.credentialManager = credentialManager
        self.ossClient = ossClient
        self.coordinator = UploadCoordinator(client: ossClient)

        let loaded = (try? store.load()) ?? ShelfDocument.makeDefault()
        self.document = loaded
        let active = loaded.activeProfile
        self.selectedLinkFormat = active?.defaultLinkFormat ?? loaded.preferences.defaultLinkFormat
        self.selectedStylePresetID = active?.defaultStylePresetID ?? OSSStylePreset.noneID
        self.lastObservedPasteboardCount = SystemHelpers.pasteboardChangeCount

        syncClipboardWatcher()
        syncPicGoServer()
    }

    // MARK: - Derived Properties

    public var activeProfile: OSSProfile? {
        document.activeProfile
    }

    public var activeStylePreset: OSSStylePreset {
        document.stylePreset(for: selectedStylePresetID)
    }

    public var activeCredentials: OSSCredentials {
        guard let profile = activeProfile else {
            return OSSCredentials(accessKeyID: "", accessKeySecret: "")
        }
        return credentialManager.loadCredentials(for: profile)
    }

    public var isActiveProfileReady: Bool {
        guard let profile = activeProfile else { return false }
        return !profile.bucket.isEmpty && !profile.normalizedRegion.isEmpty && activeCredentials.isComplete
    }

    public var selectedAsset: UploadAsset? {
        guard let selectedAssetID else { return nil }
        return document.assets.first { $0.id == selectedAssetID }
    }

    public var filteredAssets: [UploadAsset] {
        let query = historySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return document.assets.filter { asset in
            if historyFilterProfileOnly, let activeID = activeProfile?.id, asset.profileID != activeID {
                return false
            }
            if query.isEmpty { return true }
            return asset.originalFileName.lowercased().contains(query) ||
                asset.altText.lowercased().contains(query) ||
                asset.objectKey.lowercased().contains(query) ||
                asset.tags.contains(where: { $0.lowercased().contains(query) }) ||
                asset.note.lowercased().contains(query)
        }
    }

    public var canUndo: Bool { patchEngine.canUndo }
    public var canRedo: Bool { patchEngine.canRedo }

    // MARK: - Patch Engine & Persistence

    public func apply(_ patch: ShelfPatch) {
        patchEngine.apply(patch, to: &document)
        persistDocument()
    }

    public func undo() {
        if let label = patchEngine.undo(document: &document) {
            persistDocument()
            showBanner("已撤销：\(label)", tone: .info)
        }
    }

    public func redo() {
        if let label = patchEngine.redo(document: &document) {
            persistDocument()
            showBanner("已重做：\(label)", tone: .info)
        }
    }

    public func persistDocument() {
        do {
            try store.save(document)
        } catch {
            showBanner("保存本地数据失败：\(error.localizedDescription)", tone: .error)
        }
    }

    public func showBanner(_ message: String, tone: StatusBanner.Tone = .info, actionTitle: String? = nil) {
        statusBanner = StatusBanner(message: message, tone: tone, actionTitle: actionTitle)
        bannerDismissTask?.cancel()
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }

    // MARK: - Profile & Settings Management

    public func selectProfile(_ id: UUID) {
        apply(.setActiveProfile(id: id))
        if let profile = activeProfile {
            selectedLinkFormat = profile.defaultLinkFormat
            selectedStylePresetID = profile.defaultStylePresetID ?? OSSStylePreset.noneID
            cloudPrefix = ""
            cloudFolders = []
            cloudObjects = []
            cloudError = nil
            showBanner("已切换图床方案：\(profile.name)", tone: .info)
            if selectedSection == .cloud {
                Task { await refreshCloud() }
            }
        }
    }

    public func saveProfile(
        _ profile: OSSProfile,
        accessKeySecret: String?,
        securityToken: String?
    ) {
        apply(.upsertProfile(profile))
        if let accessKeySecret {
            do {
                try credentialManager.save(
                    accessKeySecret: accessKeySecret,
                    securityToken: securityToken,
                    for: profile.id
                )
            } catch {
                showBanner("保存钥匙串密钥失败：\(error.localizedDescription)", tone: .error)
                return
            }
        }
        if activeProfile?.id == profile.id {
            selectedLinkFormat = profile.defaultLinkFormat
            selectedStylePresetID = profile.defaultStylePresetID ?? OSSStylePreset.noneID
        }
        showBanner("已保存配置方案「\(profile.name)」", tone: .success)
    }

    public func deleteProfile(id: UUID) {
        apply(.deleteProfile(id: id))
        try? credentialManager.delete(for: id)
        showBanner("已删除配置方案", tone: .info)
    }

    public func testConnection(profile: OSSProfile, secretOverride: String? = nil, tokenOverride: String? = nil) async -> Result<String, Error> {
        let stored = credentialManager.loadCredentials(for: profile)
        let effectiveSecret = (secretOverride?.isEmpty == false) ? secretOverride! : stored.accessKeySecret
        let effectiveToken = (tokenOverride?.isEmpty == false) ? tokenOverride : stored.securityToken
        let creds = OSSCredentials(
            accessKeyID: profile.accessKeyID.isEmpty ? stored.accessKeyID : profile.accessKeyID,
            accessKeySecret: effectiveSecret,
            securityToken: effectiveToken
        )
        do {
            try await ossClient.testConnection(profile: profile, credentials: creds)
            return .success("连接成功：\(profile.bucket) (\(profile.normalizedRegion))")
        } catch {
            return .failure(error)
        }
    }

    public func updatePreferences(_ mutate: (inout ShelfPreferences) -> Void) {
        var next = document.preferences
        mutate(&next)
        apply(.updatePreferences(next))
        syncClipboardWatcher()
        syncPicGoServer()
    }

    // MARK: - Uploading

    public func uploadClipboard() async {
        clipboardDetectedPrompt = false
        guard let payload = SystemHelpers.readClipboardImage() else {
            showBanner("剪贴板中没有检测到图片或图片文件", tone: .warning)
            return
        }
        await uploadRawItems([(payload.data, payload.fileName)], source: .clipboard)
    }

    public func pickAndUploadFiles(overrideDirectory: String? = nil) async {
        let urls = SystemHelpers.pickImageFiles()
        guard !urls.isEmpty else { return }
        await uploadFiles(urls, overrideDirectory: overrideDirectory, source: .filePicker)
    }

    public func uploadFiles(_ urls: [URL], overrideDirectory: String? = nil, source: UploadSource = .drop) async {
        let imageURLs = urls.filter { SystemHelpers.isSupportedImageFile($0) }
        guard !imageURLs.isEmpty else {
            // 若拖入的是 Markdown 文件，智能引导进入 Markdown 迁移工作区
            let mdURLs = MarkdownMigrator.collectMarkdownFiles(at: urls)
            if !mdURLs.isEmpty {
                selectedSection = .migrate
                scanMarkdown(urls: urls)
                showBanner("检测到 \(mdURLs.count) 篇 Markdown 文档，已切换至迁移视图", tone: .info)
            } else {
                showBanner("未发现支持的图片格式", tone: .warning)
            }
            return
        }

        var items: [(Data, String)] = []
        for url in imageURLs {
            if let data = try? Data(contentsOf: url) {
                items.append((data, url.lastPathComponent))
            }
        }
        guard !items.isEmpty else {
            showBanner("读取本地图片失败", tone: .error)
            return
        }
        await uploadRawItems(items, overrideDirectory: overrideDirectory, source: source)
    }

    public func uploadRawItems(
        _ items: [(Data, String)],
        overrideDirectory: String? = nil,
        source: UploadSource = .drop
    ) async {
        guard let profile = activeProfile else {
            showBanner("请先在设置中创建阿里云 OSS 配置方案", tone: .warning)
            return
        }
        let creds = credentialManager.loadCredentials(for: profile)
        guard !profile.bucket.isEmpty, creds.isComplete else {
            showBanner("请先在设置（⌘,）中填写 Bucket、AccessKey ID 与 AccessKey Secret", tone: .warning)
            return
        }

        isUploading = true
        defer { isUploading = false }

        var formattedOutputs: [String] = []
        var succeededCount = 0
        var deduplicatedCount = 0

        for (data, fileName) in items {
            let taskID = UUID()
            let taskItem = UploadTaskItem(
                id: taskID,
                fileName: fileName,
                originalBytes: data.count,
                status: .uploading
            )
            uploadTasks.insert(taskItem, at: 0)
            if uploadTasks.count > 30 {
                uploadTasks = Array(uploadTasks.prefix(30))
            }

            do {
                let outcome = try await coordinator.uploadData(
                    data,
                    fileName: fileName,
                    profile: profile,
                    credentials: creds,
                    existingAssets: document.assets,
                    overrideDirectory: overrideDirectory,
                    source: source
                )
                if !outcome.deduplicated {
                    apply(.addAsset(outcome.asset))
                } else {
                    deduplicatedCount += 1
                }
                selectedAssetID = outcome.asset.id
                succeededCount += 1

                if let idx = uploadTasks.firstIndex(where: { $0.id == taskID }) {
                    uploadTasks[idx].status = .completed(deduplicated: outcome.deduplicated)
                    uploadTasks[idx].asset = outcome.asset
                }

                formattedOutputs.append(formatLink(for: outcome.asset))
            } catch {
                if let idx = uploadTasks.firstIndex(where: { $0.id == taskID }) {
                    uploadTasks[idx].status = .failed(error.localizedDescription)
                }
                showBanner("上传失败：\(error.localizedDescription)", tone: .error)
            }
        }

        if !formattedOutputs.isEmpty && document.preferences.autoCopyAfterUpload {
            let joined = formattedOutputs.joined(separator: "\n")
            SystemHelpers.copyToClipboard(joined)
            lastObservedPasteboardCount = SystemHelpers.pasteboardChangeCount
            let suffix = deduplicatedCount > 0 ? "（含 \(deduplicatedCount) 张哈希秒传复用）" : ""
            showBanner(
                "已上传 \(succeededCount) 张图片，并复制 \(selectedLinkFormat.displayName) 链接\(suffix)",
                tone: .success
            )
        } else if succeededCount > 0 {
            showBanner("已成功上传 \(succeededCount) 张图片", tone: .success)
        }

        if overrideDirectory != nil && selectedSection == .cloud {
            await refreshCloud()
        }
    }

    // MARK: - Formatting & Copying

    public func formatLink(
        for asset: UploadAsset,
        format: LinkFormatKind? = nil,
        processOverride: OSSImageProcess? = nil
    ) -> String {
        let effectiveFormat = format ?? selectedLinkFormat
        let effectiveProcess = processOverride ?? activeStylePreset.process
        return LinkFormatter.format(
            asset: asset,
            format: effectiveFormat,
            process: effectiveProcess,
            customTemplate: document.preferences.customLinkTemplate
        )
    }

    public func copyAssetLink(
        _ asset: UploadAsset,
        format: LinkFormatKind? = nil,
        processOverride: OSSImageProcess? = nil
    ) {
        let effectiveFormat = format ?? selectedLinkFormat
        let text = formatLink(for: asset, format: effectiveFormat, processOverride: processOverride)
        SystemHelpers.copyToClipboard(text)
        lastObservedPasteboardCount = SystemHelpers.pasteboardChangeCount
        showBanner("已复制 \(effectiveFormat.displayName) 链接", tone: .success)
    }

    public func copySelectedAssetsLinks(format: LinkFormatKind? = nil) {
        let targets: [UploadAsset]
        if !selectedAssetIDs.isEmpty {
            targets = document.assets.filter { selectedAssetIDs.contains($0.id) }
        } else if let current = selectedAsset {
            targets = [current]
        } else {
            return
        }
        guard !targets.isEmpty else { return }
        let effectiveFormat = format ?? selectedLinkFormat
        let text = targets.map { formatLink(for: $0, format: effectiveFormat) }.joined(separator: "\n")
        SystemHelpers.copyToClipboard(text)
        lastObservedPasteboardCount = SystemHelpers.pasteboardChangeCount
        showBanner("已复制 \(targets.count) 条 \(effectiveFormat.displayName) 链接", tone: .success)
    }

    public func previewURL(for asset: UploadAsset, process: OSSImageProcess = .none) -> URL? {
        if let profile = document.profiles.first(where: { $0.id == asset.profileID }), profile.isPrivateBucket {
            let creds = credentialManager.loadCredentials(for: profile)
            if creds.isComplete {
                return ossClient.presignedGetURL(
                    profile: profile,
                    credentials: creds,
                    key: asset.objectKey,
                    expiresIn: 3600,
                    process: process
                )
            }
        }
        return URL(string: process.applying(to: asset.publicURL))
    }

    public func deleteAsset(_ asset: UploadAsset, alsoDeleteFromOSS: Bool) async {
        if alsoDeleteFromOSS,
           let profile = document.profiles.first(where: { $0.id == asset.profileID })
        {
            let creds = credentialManager.loadCredentials(for: profile)
            do {
                try await ossClient.deleteObject(profile: profile, credentials: creds, key: asset.objectKey)
            } catch {
                showBanner("云端删除失败：\(error.localizedDescription)", tone: .error)
                return
            }
        }
        apply(.deleteAssets(ids: [asset.id]))
        if selectedAssetID == asset.id {
            selectedAssetID = document.assets.first?.id
        }
        selectedAssetIDs.remove(asset.id)
        showBanner(alsoDeleteFromOSS ? "已从云端和历史中删除" : "已从本地历史中移除", tone: .info)
    }

    // MARK: - Cloud Browser

    public func refreshCloud(append: Bool = false) async {
        guard let profile = activeProfile else {
            cloudError = "尚未选择阿里云 OSS 配置方案"
            return
        }
        let creds = credentialManager.loadCredentials(for: profile)
        guard !profile.bucket.isEmpty, creds.isComplete else {
            cloudError = "请先在偏好设置（⌘,）中配置 Bucket 与 AccessKey"
            return
        }

        isLoadingCloud = true
        cloudError = nil
        defer { isLoadingCloud = false }

        do {
            let res = try await ossClient.listObjects(
                profile: profile,
                credentials: creds,
                prefix: cloudPrefix,
                delimiter: "/",
                maxKeys: 100,
                continuationToken: append ? cloudNextToken : nil
            )
            if append {
                cloudFolders = Array(Set(cloudFolders + res.folders)).sorted { $0.key < $1.key }
                cloudObjects.append(contentsOf: res.objects)
            } else {
                cloudFolders = res.folders
                cloudObjects = res.objects
            }
            cloudNextToken = res.isTruncated ? res.nextContinuationToken : nil
        } catch {
            cloudError = error.localizedDescription
        }
    }

    public func openCloudFolder(_ prefix: String) async {
        cloudPrefix = prefix
        cloudNextToken = nil
        selectedCloudKey = nil
        await refreshCloud()
    }

    public func createCloudFolder(named name: String) async {
        guard let profile = activeProfile else { return }
        let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.isEmpty else { return }
        let fullKey = cloudPrefix + clean + "/"
        let creds = credentialManager.loadCredentials(for: profile)
        do {
            try await ossClient.createFolder(profile: profile, credentials: creds, folderKey: fullKey)
            showBanner("已新建目录「\(clean)」", tone: .success)
            await refreshCloud()
        } catch {
            showBanner("创建目录失败：\(error.localizedDescription)", tone: .error)
        }
    }

    public func deleteCloudObject(_ item: CloudObjectItem) async {
        guard let profile = activeProfile else { return }
        let creds = credentialManager.loadCredentials(for: profile)
        do {
            try await ossClient.deleteObject(profile: profile, credentials: creds, key: item.key)
            cloudObjects.removeAll { $0.key == item.key }
            if selectedCloudKey == item.key { selectedCloudKey = nil }
            showBanner("已从阿里云 OSS 删除「\(item.displayName)」", tone: .info)
        } catch {
            showBanner("删除云端文件失败：\(error.localizedDescription)", tone: .error)
        }
    }

    public func renameCloudObject(_ item: CloudObjectItem, newKey: String) async {
        guard let profile = activeProfile else { return }
        let cleanNew = newKey.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !cleanNew.isEmpty, cleanNew != item.key else { return }
        let creds = credentialManager.loadCredentials(for: profile)
        do {
            try await ossClient.copyObject(profile: profile, credentials: creds, sourceKey: item.key, destinationKey: cleanNew)
            try await ossClient.deleteObject(profile: profile, credentials: creds, key: item.key)
            showBanner("已移动/重命名为 \(cleanNew)", tone: .success)
            await refreshCloud()
        } catch {
            showBanner("重命名失败：\(error.localizedDescription)", tone: .error)
        }
    }

    public func cloudObjectDisplayURL(_ item: CloudObjectItem, presigned: Bool = false) -> URL? {
        guard let profile = activeProfile else { return nil }
        if presigned || profile.isPrivateBucket {
            let creds = credentialManager.loadCredentials(for: profile)
            if creds.isComplete {
                return ossClient.presignedGetURL(profile: profile, credentials: creds, key: item.key, expiresIn: 3600)
            }
        }
        return profile.publicURL(for: item.key)
    }

    public func copyCloudObjectLink(_ item: CloudObjectItem, format: LinkFormatKind? = nil) {
        guard let profile = activeProfile,
              let url = profile.publicURL(for: item.key)?.absoluteString
        else { return }
        let effectiveFormat = format ?? selectedLinkFormat
        let baseName = URL(fileURLWithPath: item.displayName).deletingPathExtension().lastPathComponent
        let formatted = LinkFormatter.format(
            url: url,
            alt: baseName,
            filename: item.displayName,
            format: effectiveFormat,
            process: activeStylePreset.process,
            customTemplate: document.preferences.customLinkTemplate
        )
        SystemHelpers.copyToClipboard(formatted)
        lastObservedPasteboardCount = SystemHelpers.pasteboardChangeCount
        showBanner("已复制云端图片 \(effectiveFormat.displayName) 链接", tone: .success)
    }

    // MARK: - Markdown Migrator

    public func pickAndScanMarkdown() {
        let urls = SystemHelpers.pickMarkdownTargets()
        guard !urls.isEmpty else { return }
        scanMarkdown(urls: urls)
    }

    public func scanMarkdown(urls: [URL]) {
        guard let profile = activeProfile else {
            showBanner("请先配置阿里云 OSS 方案", tone: .warning)
            return
        }
        let files = MarkdownMigrator.collectMarkdownFiles(at: urls)
        scannedMarkdownFiles = files
        markdownReferences = MarkdownMigrator.scan(files: files, profile: profile)
        lastMigrationReport = nil
        showBanner("扫描 \(files.count) 篇文档，共发现 \(markdownReferences.count) 处图片引用", tone: .info)
    }

    public func runMarkdownMigration() async {
        guard let profile = activeProfile else { return }
        let creds = credentialManager.loadCredentials(for: profile)
        guard !profile.bucket.isEmpty, creds.isComplete else {
            showBanner("请先在设置（⌘,）中完成阿里云 OSS 配置", tone: .warning)
            return
        }

        isMigrating = true
        defer { isMigrating = false }

        let style = document.stylePreset(for: migrationStylePresetID).process
        let report = await MarkdownMigrator.migrate(
            references: markdownReferences,
            profile: profile,
            credentials: creds,
            coordinator: coordinator,
            existingAssets: document.assets,
            process: style,
            includeRemote: includeRemoteInMigration,
            dryRun: false
        )

        for asset in report.uploadedAssets {
            apply(.addAsset(asset))
        }
        lastMigrationReport = report
        // 重新扫描以直观展示最新状态
        markdownReferences = MarkdownMigrator.scan(files: scannedMarkdownFiles, profile: profile)

        if report.failures.isEmpty {
            showBanner("迁移完成：修改 \(report.modifiedFiles) 篇文档，替换 \(report.replacedCount) 处图片", tone: .success)
        } else {
            showBanner("迁移完成（替换 \(report.replacedCount) 处，\(report.failures.count) 处失败）", tone: .warning)
        }
    }

    public func rollbackLastMigration() {
        guard let report = lastMigrationReport, !report.rollbackEntries.isEmpty else { return }
        do {
            try MarkdownMigrator.rollback(report.rollbackEntries)
            if let profile = activeProfile {
                markdownReferences = MarkdownMigrator.scan(files: scannedMarkdownFiles, profile: profile)
            }
            lastMigrationReport = nil
            showBanner("已一键回滚 \(report.rollbackEntries.count) 篇 Markdown 文档", tone: .success)
        } catch {
            showBanner("回滚失败：\(error.localizedDescription)", tone: .error)
        }
    }

    // MARK: - Import / Export

    public func exportJSONBackup() {
        guard let url = SystemHelpers.pickSaveLocation(defaultName: "shelf-backup.json", contentType: .json) else { return }
        do {
            let data = try ShelfStore.exportJSON(document)
            try data.write(to: url, options: .atomic)
            showBanner("已导出脱敏 JSON 备份（不含密钥）", tone: .success)
        } catch {
            showBanner("导出失败：\(error.localizedDescription)", tone: .error)
        }
    }

    public func importJSONBackup() {
        guard let url = SystemHelpers.pickJSONImportFile() else { return }
        do {
            let data = try Data(contentsOf: url)
            let imported = try ShelfStore.importJSON(data)
            document = imported
            persistDocument()
            showBanner("已导入 \(imported.profiles.count) 个方案与 \(imported.assets.count) 条历史", tone: .success)
        } catch {
            showBanner("导入失败：\(error.localizedDescription)", tone: .error)
        }
    }

    public func exportMarkdownReport() {
        guard let url = SystemHelpers.pickSaveLocation(defaultName: "shelf-gallery.md", contentType: .plainText) else { return }
        let md = ShelfStore.exportAssetsMarkdown(filteredAssets, process: activeStylePreset.process)
        do {
            try md.write(to: url, atomically: true, encoding: .utf8)
            showBanner("已导出 Markdown 图库清单", tone: .success)
        } catch {
            showBanner("导出失败：\(error.localizedDescription)", tone: .error)
        }
    }

    public func exportCSVInventory() {
        guard let url = SystemHelpers.pickSaveLocation(defaultName: "shelf-assets.csv", contentType: .commaSeparatedText) else { return }
        let csv = ShelfStore.exportAssetsCSV(filteredAssets)
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            showBanner("已导出 CSV 资产明细", tone: .success)
        } catch {
            showBanner("导出失败：\(error.localizedDescription)", tone: .error)
        }
    }

    // MARK: - Clipboard Watcher & Local Compat Server

    public func syncClipboardWatcher() {
        clipboardWatchTask?.cancel()
        clipboardWatchTask = nil
        guard document.preferences.watchClipboardImages else {
            clipboardDetectedPrompt = false
            return
        }
        lastObservedPasteboardCount = SystemHelpers.pasteboardChangeCount
        clipboardWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1200))
                guard let self, !Task.isCancelled else { break }
                let count = SystemHelpers.pasteboardChangeCount
                if count != self.lastObservedPasteboardCount {
                    self.lastObservedPasteboardCount = count
                    if SystemHelpers.hasClipboardImage() {
                        if self.document.preferences.autoUploadClipboardSilently {
                            await self.uploadClipboard()
                        } else {
                            self.clipboardDetectedPrompt = true
                        }
                    }
                }
            }
        }
    }

    public func syncPicGoServer() {
        compatServer?.stop()
        compatServer = nil
        compatServerRunning = false
        compatServerError = nil

        guard document.preferences.picgoServerEnabled else { return }
        let port = document.preferences.picgoServerPort
        let server = PicGoCompatServer(port: port) { [weak self] urls in
            guard let self else { throw OSSClientError.networkError("App unavailable") }
            return try await self.handleCompatUpload(urls: urls)
        }
        do {
            try server.start()
            compatServer = server
            compatServerRunning = true
        } catch {
            compatServerError = error.localizedDescription
        }
    }

    private func handleCompatUpload(urls: [URL]) async throws -> [String] {
        guard let profile = activeProfile else {
            throw OSSClientError.incompleteConfiguration("未配置阿里云 OSS 方案")
        }
        let creds = credentialManager.loadCredentials(for: profile)
        var results: [String] = []
        let process = activeStylePreset.process

        if urls.isEmpty {
            if let clip = SystemHelpers.readClipboardImage() {
                let outcome = try await coordinator.uploadData(
                    clip.data,
                    fileName: clip.fileName,
                    profile: profile,
                    credentials: creds,
                    existingAssets: document.assets,
                    source: .picgoCompat
                )
                if !outcome.deduplicated { apply(.addAsset(outcome.asset)) }
                results.append(process.applying(to: outcome.asset.publicURL))
            }
        } else {
            for url in urls {
                let outcome = try await coordinator.uploadFile(
                    at: url,
                    profile: profile,
                    credentials: creds,
                    existingAssets: document.assets,
                    source: .picgoCompat
                )
                if !outcome.deduplicated { apply(.addAsset(outcome.asset)) }
                results.append(process.applying(to: outcome.asset.publicURL))
            }
        }
        return results
    }
}
