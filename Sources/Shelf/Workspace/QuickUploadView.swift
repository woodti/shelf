import ShelfCore
import SwiftUI
import UniformTypeIdentifiers

struct QuickUploadView: View {
    @Bindable var model: AppModel
    @State private var isDropTargeted = false
    @Namespace private var hudNS
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !model.isActiveProfileReady {
                    onboardingBanner
                }

                dropZoneCard

                quickOptionsBar

                if !model.uploadTasks.isEmpty {
                    uploadQueueSection
                }

                if !model.document.assets.isEmpty {
                    recentUploadsSection
                }
            }
            .padding(24)
            .padding(.bottom, 56)
        }
        .navigationTitle("快速上传")
    }

    private var onboardingBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "key.icloud")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text("配置您的阿里云 OSS 图床后即可秒传")
                    .font(.headline)
                Text("填写 Bucket、地域、AccessKey（密钥安全保存在系统钥匙串中），可选绑定自定义 CDN 域名与图片处理样式。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("前往设置") {
                openSettings()
            }
            .buttonStyle(.glassProminent)
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var dropZoneCard: some View {
        VStack(spacing: 16) {
            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "icloud.and.arrow.up")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
                .symbolEffect(.bounce, value: isDropTargeted)

            VStack(spacing: 6) {
                Text(isDropTargeted ? "松手立即优化并上传到阿里云 OSS" : "拖入图片、截图，或整个 Markdown 文件夹")
                    .font(.title3.weight(.semibold))
                Text("支持 PNG / JPG / WebP / AVIF / HEIC / GIF / SVG · 拖入 .md 自动进入文档图床迁移")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        Task { await model.uploadClipboard() }
                    } label: {
                        Label("上传剪贴板图片", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(model.isUploading)

                    Button {
                        Task { await model.pickAndUploadFiles() }
                    } label: {
                        Label("选择本地图片", systemImage: "photo.badge.plus")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .disabled(model.isUploading)

                    Button {
                        model.selectedSection = .migrate
                        model.pickAndScanMarkdown()
                    } label: {
                        Label("Markdown 迁移", systemImage: "doc.text.magnifyingglass")
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 38)
        .padding(.horizontal, 24)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.28),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.2, dash: [7, 5])
                )
        )
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private var quickOptionsBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                // 默认复制格式
                Menu {
                    ForEach(LinkFormatKind.allCases) { kind in
                        Button {
                            model.selectedLinkFormat = kind
                        } label: {
                            HStack {
                                Text(kind.displayName)
                                if kind == model.selectedLinkFormat {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("复制格式：\(model.selectedLinkFormat.displayName)", systemImage: "link")
                        .font(.callout)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                }
                .menuStyle(.borderlessButton)
                .glassEffect(.regular.interactive(), in: .capsule)
                .glassEffectID("format-pill", in: hudNS)

                // 云端 OSS 样式预设
                Menu {
                    ForEach(model.document.stylePresets) { preset in
                        Button {
                            model.selectedStylePresetID = preset.id
                        } label: {
                            HStack {
                                Text(preset.name)
                                if preset.id == model.activeStylePreset.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("OSS 样式：\(model.activeStylePreset.name)", systemImage: "wand.and.stars")
                        .font(.callout)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                }
                .menuStyle(.borderlessButton)
                .glassEffect(.regular.interactive(), in: .capsule)
                .glassEffectID("style-pill", in: hudNS)

                if let profile = model.activeProfile {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.horizontal.circle")
                            .foregroundStyle(.secondary)
                        Text(optimizationSummary(for: profile.optimization))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID("opt-summary", in: hudNS)
                }

                Spacer()
            }
        }
    }

    private var uploadQueueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("本次上传队列")
                    .font(.headline)
                Spacer()
                Button("清空列表") {
                    model.uploadTasks.removeAll()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                ForEach(model.uploadTasks.prefix(8)) { task in
                    HStack(spacing: 12) {
                        statusIcon(for: task.status)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.fileName)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(taskSubtitle(for: task))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let asset = task.asset {
                            Button("复制 \(model.selectedLinkFormat.shortLabel)") {
                                model.copyAssetLink(asset)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let asset = task.asset {
                            model.selectedAssetID = asset.id
                            model.inspectorVisible = true
                        }
                    }
                }
            }
        }
    }

    private var recentUploadsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近上传")
                    .font(.headline)
                Spacer()
                Button("查看全部历史 →") {
                    model.selectedSection = .history
                }
                .buttonStyle(.plain)
                .font(.callout)
                .foregroundStyle(Color.accentColor)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 185, maximum: 240), spacing: 14)], spacing: 14) {
                ForEach(model.document.assets.prefix(8)) { asset in
                    AssetGridCard(
                        asset: asset,
                        previewURL: model.previewURL(for: asset, process: OSSStylePreset.builtIns[3].process),
                        isSelected: model.selectedAssetID == asset.id,
                        sizeBudgetKB: model.document.preferences.websiteSizeBudgetKB,
                        copyShortLabel: model.selectedLinkFormat.shortLabel,
                        onSelect: {
                            model.selectedAssetID = asset.id
                            model.inspectorVisible = true
                        },
                        onCopy: {
                            model.copyAssetLink(asset)
                        },
                        dragPayload: model.formatLink(for: asset)
                    )
                }
            }
        }
    }

    private func optimizationSummary(for config: OptimizationConfig) -> String {
        guard config.enabled else { return "原图直传" }
        var parts: [String] = [config.outputFormat == .original ? "原格式" : config.outputFormat.rawValue.uppercased()]
        if let edge = config.maxEdge { parts.append("≤\(edge)px") }
        if let kb = config.maxFileSizeKB { parts.append("≤\(kb)KB") }
        if config.stripMetadata { parts.append("去EXIF") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func statusIcon(for status: UploadTaskStatus) -> some View {
        switch status {
        case .queued:
            Image(systemName: "clock")
                .foregroundStyle(.secondary)
        case .uploading:
            ProgressView()
                .controlSize(.small)
        case .completed(let deduplicated):
            Image(systemName: deduplicated ? "bolt.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(deduplicated ? Color.accentColor : .green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }

    private func taskSubtitle(for task: UploadTaskItem) -> String {
        switch task.status {
        case .queued:
            return "等待中 · \(SystemHelpers.formatBytes(task.originalBytes))"
        case .uploading:
            return "正在优化并上传至阿里云 OSS…"
        case .completed(let deduplicated):
            if let asset = task.asset {
                let saved = asset.savedPercentage > 1 ? String(format: " · 节省 %.0f%%", asset.savedPercentage) : ""
                let dup = deduplicated ? " · 哈希秒传复用" : ""
                return "\(SystemHelpers.formatBytes(asset.uploadedBytes))\(saved)\(dup) · \(asset.objectKey)"
            }
            return "上传完成"
        case .failed(let msg):
            return msg
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let model = self.model
        Task {
            var fileURLs: [URL] = []
            var rawImages: [(Data, String)] = []

            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = await loadFileURL(from: provider) {
                        fileURLs.append(url)
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let data = await loadImageData(from: provider) {
                        rawImages.append((data, "dropped-\(Int(Date().timeIntervalSince1970)).png"))
                    }
                }
            }

            if !fileURLs.isEmpty {
                await model.uploadFiles(fileURLs, source: .drop)
            }
            if !rawImages.isEmpty {
                await model.uploadRawItems(rawImages, source: .drop)
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadImageData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

struct AssetGridCard: View {
    let asset: UploadAsset
    let previewURL: URL?
    let isSelected: Bool
    let sizeBudgetKB: Int
    let copyShortLabel: String
    let onSelect: () -> Void
    let onCopy: () -> Void

    private var exceedsWebBudget: Bool {
        sizeBudgetKB > 0 && asset.uploadedBytes > sizeBudgetKB * 1024
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .frame(height: 124)
                    .overlay {
                        if let previewURL {
                            AsyncImage(url: previewURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFill()
                                case .failure:
                                    Image(systemName: "photo")
                                        .font(.title2)
                                        .foregroundStyle(.tertiary)
                                case .empty:
                                    ProgressView()
                                        .controlSize(.small)
                                @unknown default:
                                    EmptyView()
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: 124)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        } else {
                            Image(systemName: "photo")
                                .font(.title2)
                                .foregroundStyle(.tertiary)
                        }
                    }

                HStack(spacing: 4) {
                    if asset.savedPercentage >= 5 {
                        Text(String(format: "-%.0f%%", asset.savedPercentage))
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.thinMaterial, in: Capsule())
                    }
                    if exceedsWebBudget {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .padding(4)
                            .background(.thinMaterial, in: Circle())
                            .help("超过网站单图体积预算（\(sizeBudgetKB) KB），建议使用阿里云 OSS WebP/AVIF 样式")
                    }
                }
                .padding(6)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(asset.displayAlt)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(SystemHelpers.formatBytes(asset.uploadedBytes))
                    if let dim = asset.dimensionsText {
                        Text("·")
                        Text(dim)
                    }
                    Spacer()
                    Button(copyShortLabel) {
                        onCopy()
                    }
                    .buttonStyle(.glass)
                    .controlSize(.mini)
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.07), lineWidth: isSelected ? 1.5 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .draggable(dragPayload)
    }

    let dragPayload: String
}
