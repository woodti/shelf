import ShelfCore
import SwiftUI

struct AssetInspectorView: View {
    @Bindable var model: AppModel
    @State private var editAlt: String = ""
    @State private var editTags: String = ""
    @State private var editNote: String = ""

    // 阿里云 OSS x-oss-process 实时调参状态
    @State private var useCustomProcess = false
    @State private var customWidth: Int = 1200
    @State private var enableResize: Bool = false
    @State private var cloudFormat: OSSCloudFormat? = .webp
    @State private var cloudQuality: Double = 82
    @State private var namedStyleInput: String = ""
    @State private var newPresetName: String = ""
    @State private var showDeleteConfirm = false

    private var activeProcess: OSSImageProcess {
        if !useCustomProcess {
            return model.activeStylePreset.process
        }
        let style = namedStyleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !style.isEmpty {
            return .namedStyle(style)
        }
        return .rules(OSSProcessRules(
            autoOrient: true,
            resizeWidth: enableResize ? customWidth : nil,
            resizeMode: .lfit,
            limitNoUpscale: true,
            quality: Int(cloudQuality),
            format: cloudFormat
        ))
    }

    var body: some View {
        Group {
            if let asset = model.selectedAsset {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        previewBox(for: asset)
                        telemetrySection(for: asset)
                        Divider()
                        ossProcessStudio(for: asset)
                        Divider()
                        codeSnippetsSection(for: asset)
                        Divider()
                        metadataEditor(for: asset)
                        Divider()
                        cloudActions(for: asset)
                    }
                    .padding(16)
                }
                .onAppear { syncFields(from: asset) }
                .onChange(of: asset.id) { _, _ in syncFields(from: asset) }
                .confirmationDialog(
                    "删除「\(asset.originalFileName)」",
                    isPresented: $showDeleteConfirm
                ) {
                    Button("仅移除本地历史") {
                        Task { await model.deleteAsset(asset, alsoDeleteFromOSS: false) }
                    }
                    Button("同时从阿里云 OSS 永久删除", role: .destructive) {
                        Task { await model.deleteAsset(asset, alsoDeleteFromOSS: true) }
                    }
                    Button("取消", role: .cancel) {}
                }
            } else {
                ContentUnavailableView(
                    "未选择图片",
                    systemImage: "sidebar.right",
                    description: Text("点击任意图片查看尺寸、阿里云 OSS 样式调参以及 Markdown / 网站响应图代码。")
                )
            }
        }
    }

    private func previewBox(for asset: UploadAsset) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .frame(height: 190)

            if let url = model.previewURL(for: asset, process: activeProcess) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 182)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    case .failure:
                        VStack(spacing: 6) {
                            Image(systemName: "photo.badge.exclamationmark")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("暂无法预览（可检查域名或私有桶权限）")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    case .empty:
                        ProgressView()
                    @unknown default:
                        EmptyView()
                    }
                }
            }
        }
    }

    private func telemetrySection(for asset: UploadAsset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(asset.originalFileName)
                .font(.headline)
                .lineLimit(2)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("分辨率").foregroundStyle(.secondary)
                    Text(asset.dimensionsText ?? "未知").monospacedDigit()
                }
                GridRow {
                    Text("体积变化").foregroundStyle(.secondary)
                    if asset.savedPercentage >= 1 {
                        Text("\(SystemHelpers.formatBytes(asset.originalBytes)) → \(SystemHelpers.formatBytes(asset.uploadedBytes))（省 \(Int(asset.savedPercentage))%）")
                            .monospacedDigit()
                    } else {
                        Text(SystemHelpers.formatBytes(asset.uploadedBytes)).monospacedDigit()
                    }
                }
                GridRow {
                    Text("格式").foregroundStyle(.secondary)
                    Text(asset.mimeType).font(.caption.monospaced())
                }
                GridRow {
                    Text("OSS 路径").foregroundStyle(.secondary)
                    Text(asset.objectKey)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                GridRow {
                    Text("来源").foregroundStyle(.secondary)
                    Text("\(asset.source.displayName) · \(SystemHelpers.formatRelativeDate(asset.uploadedAt))")
                }
            }
            .font(.caption)
        }
    }

    private func ossProcessStudio(for asset: UploadAsset) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("阿里云图片处理", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Toggle("实时调参", isOn: $useCustomProcess)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }

            if !useCustomProcess {
                Picker("预设样式", selection: $model.selectedStylePresetID) {
                    ForEach(model.document.stylePresets) { preset in
                        Text(preset.name).tag(Optional(preset.id))
                    }
                }
                .labelsHidden()
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("或填 OSS 控制台命名样式（如 style/webp）", text: $namedStyleInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                    if namedStyleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Toggle("限制最大宽度", isOn: $enableResize)
                            .controlSize(.small)
                        if enableResize {
                            HStack {
                                Picker("宽度", selection: $customWidth) {
                                    Text("480w").tag(480)
                                    Text("800w").tag(800)
                                    Text("1200w").tag(1200)
                                    Text("1600w").tag(1600)
                                    Text("2048w").tag(2048)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                            }
                        }

                        Picker("云端转格式", selection: $cloudFormat) {
                            Text("原格式").tag(OSSCloudFormat?.none)
                            Text("WebP").tag(Optional(OSSCloudFormat.webp))
                            Text("AVIF").tag(Optional(OSSCloudFormat.avif))
                            Text("JPG").tag(Optional(OSSCloudFormat.jpg))
                        }
                        .pickerStyle(.segmented)

                        HStack {
                            Text("质量 \(Int(cloudQuality))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Slider(value: $cloudQuality, in: 50...95, step: 1)
                        }
                    }

                    if let query = activeProcess.queryValue {
                        Text("?x-oss-process=\(query)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))

                        HStack(spacing: 6) {
                            TextField("预设名（如：官网封面 WebP）", text: $newPresetName)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                            Button("存为预设") {
                                let name = newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty else { return }
                                let preset = OSSStylePreset(name: name, process: activeProcess, isBuiltIn: false)
                                model.apply(.upsertStylePreset(preset))
                                model.selectedStylePresetID = preset.id
                                newPresetName = ""
                                useCustomProcess = false
                                model.showBanner("已保存 OSS 样式预设「\(name)」", tone: .success)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                            .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        }
    }

    private func codeSnippetsSection(for asset: UploadAsset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Markdown 与网站代码直出", systemImage: "chevron.left.forwardslash.chevron.right")
                .font(.subheadline.weight(.semibold))

            snippetRow(
                title: "Markdown（⌘1）",
                code: LinkFormatter.format(asset: asset, format: .markdown, process: activeProcess)
            )
            snippetRow(
                title: "HTML <img> 防 CLS（⌘2）",
                code: LinkFormatter.format(asset: asset, format: .htmlImage, process: activeProcess)
            )
            snippetRow(
                title: "响应式 <picture> AVIF+WebP（⌘3）",
                code: LinkFormatter.format(asset: asset, format: .htmlPicture, process: activeProcess)
            )
            snippetRow(
                title: "Next.js / JSX <Image>（⌘5）",
                code: LinkFormatter.format(asset: asset, format: .jsxImage, process: activeProcess)
            )
            snippetRow(
                title: "纯链接 URL（⌘4）",
                code: LinkFormatter.format(asset: asset, format: .url, process: activeProcess)
            )
            snippetRow(
                title: "OpenGraph 分享 Meta",
                code: LinkFormatter.openGraphMeta(
                    url: activeProcess.applying(to: asset.publicURL),
                    width: asset.width,
                    height: asset.height
                )
            )
        }
    }

    private func snippetRow(title: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("复制") {
                    SystemHelpers.copyToClipboard(code)
                    model.showBanner("已复制 \(title)", tone: .success)
                }
                .buttonStyle(.glass)
                .controlSize(.mini)
            }

            Text(code)
                .font(.caption2.monospaced())
                .lineLimit(3)
                .textSelection(.enabled)
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func metadataEditor(for asset: UploadAsset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Alt 文本与标签（支持 ⌘Z 撤销）", systemImage: "tag")
                .font(.subheadline.weight(.semibold))

            TextField("Alt 描述（写作与网站无障碍文本）", text: $editAlt)
                .textFieldStyle(.roundedBorder)
            TextField("标签（逗号分隔，如 blog, hero, 2026）", text: $editTags)
                .textFieldStyle(.roundedBorder)
            TextField("备注", text: $editNote)
                .textFieldStyle(.roundedBorder)

            Button("保存元信息") {
                let parsedTags = editTags
                    .split(whereSeparator: { $0 == "," || $0 == "，" })
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                model.apply(.updateAssetMeta(id: asset.id, altText: editAlt, tags: parsedTags, note: editNote))
                model.showBanner("已更新图片元信息", tone: .success)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    private func cloudActions(for asset: UploadAsset) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    if let url = model.previewURL(for: asset, process: activeProcess) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("浏览器打开", systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.small)

                Button {
                    if let profile = model.document.profiles.first(where: { $0.id == asset.profileID }) {
                        let creds = model.credentialManager.loadCredentials(for: profile)
                        if let url = model.ossClient.presignedGetURL(
                            profile: profile,
                            credentials: creds,
                            key: asset.objectKey,
                            expiresIn: 3600,
                            process: activeProcess
                        ) {
                            SystemHelpers.copyToClipboard(url.absoluteString)
                            model.showBanner("已复制 1 小时有效预签名链接", tone: .success)
                        }
                    }
                } label: {
                    Label("临时签名链", systemImage: "key")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }

            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Label("删除图片…", systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    private func syncFields(from asset: UploadAsset) {
        editAlt = asset.altText
        editTags = asset.tags.joined(separator: ", ")
        editNote = asset.note
    }
}
