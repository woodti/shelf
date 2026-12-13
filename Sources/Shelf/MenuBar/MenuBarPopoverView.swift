import AppKit
import ShelfCore
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarPopoverView: View {
    @Bindable var model: AppModel
    @State private var isDropTargeted = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 顶部方案与格式快捷切换
            HStack(spacing: 8) {
                Menu {
                    ForEach(model.document.profiles) { profile in
                        Button {
                            model.selectProfile(profile.id)
                        } label: {
                            HStack {
                                Text(profile.name)
                                if profile.id == model.activeProfile?.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label(model.activeProfile?.name ?? "未选方案", systemImage: "icloud")
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)

                Spacer()

                Picker("格式", selection: $model.selectedLinkFormat) {
                    Text("MD").tag(LinkFormatKind.markdown)
                    Text("IMG").tag(LinkFormatKind.htmlImage)
                    Text("Picture").tag(LinkFormatKind.htmlPicture)
                    Text("URL").tag(LinkFormatKind.url)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 170)
            }

            // 拖拽与剪贴板上传区
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Button {
                        Task { await model.uploadClipboard() }
                    } label: {
                        Label("上传剪贴板图片", systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(model.isUploading)

                    Button {
                        Task { await model.pickAndUploadFiles() }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.glass)
                    .help("选择本地图片")
                    .disabled(model.isUploading)
                }

                Text(isDropTargeted ? "松手立即上传至阿里云 OSS" : "拖放图片到此处，上传后自动复制链接")
                    .font(.caption)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isDropTargeted ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                            )
                    )
                    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                        Task {
                            var urls: [URL] = []
                            for provider in providers {
                                if let url = await loadURL(from: provider) {
                                    urls.append(url)
                                }
                            }
                            if !urls.isEmpty {
                                await model.uploadFiles(urls, source: .drop)
                            }
                        }
                        return true
                    }
            }

            // 剪贴板监听开关
            Toggle(
                "监听剪贴板新截图（自动提示上传）",
                isOn: Binding(
                    get: { model.document.preferences.watchClipboardImages },
                    set: { enabled in
                        model.updatePreferences { $0.watchClipboardImages = enabled }
                    }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.caption)

            Divider()

            // 最近上传记录（点击即复制）
            if model.document.assets.isEmpty {
                Text("暂无最近上传记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("最近上传（点击复制 \(model.selectedLinkFormat.displayName)）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    ForEach(model.document.assets.prefix(6)) { asset in
                        Button {
                            model.copyAssetLink(asset)
                        } label: {
                            HStack(spacing: 8) {
                                AsyncImage(url: model.previewURL(for: asset, process: OSSStylePreset.builtIns[3].process)) { phase in
                                    if case .success(let image) = phase {
                                        image.resizable().scaledToFill()
                                    } else {
                                        Image(systemName: "photo").foregroundStyle(.tertiary)
                                    }
                                }
                                .frame(width: 34, height: 26)
                                .background(Color.primary.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(asset.displayAlt)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Text("\(SystemHelpers.formatBytes(asset.uploadedBytes)) · \(SystemHelpers.formatRelativeDate(asset.uploadedAt))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Image(systemName: "doc.on.doc")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            Divider()

            // 底部控制栏
            HStack {
                Button("打开主窗口") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
                .buttonStyle(.glass)
                .controlSize(.small)

                Button("设置…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
                .buttonStyle(.glass)
                .controlSize(.small)

                Spacer()

                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 348)
    }

    private func loadURL(from provider: NSItemProvider) async -> URL? {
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
}
