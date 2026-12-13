import ShelfCore
import SwiftUI

struct HistoryGalleryView: View {
    @Bindable var model: AppModel
    @State private var pendingDeleteAsset: UploadAsset?
    @Namespace private var batchNS

    var body: some View {
        VStack(spacing: 0) {
            filterToolbar
            Divider()

            if model.filteredAssets.isEmpty {
                emptyState
            } else if model.historyGridMode {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 195, maximum: 250), spacing: 14)], spacing: 14) {
                        ForEach(model.filteredAssets) { asset in
                            AssetGridCard(
                                asset: asset,
                                previewURL: model.previewURL(for: asset, process: OSSStylePreset.builtIns[3].process),
                                isSelected: model.selectedAssetID == asset.id || model.selectedAssetIDs.contains(asset.id),
                                sizeBudgetKB: model.document.preferences.websiteSizeBudgetKB,
                                copyShortLabel: model.selectedLinkFormat.shortLabel,
                                onSelect: {
                                    handleSelection(asset)
                                },
                                onCopy: {
                                    model.copyAssetLink(asset)
                                },
                                dragPayload: model.formatLink(for: asset)
                            )
                            .contextMenu { assetContextMenu(for: asset) }
                        }
                    }
                    .padding(20)
                    .padding(.bottom, 72)
                }
            } else {
                List(model.filteredAssets, selection: $model.selectedAssetID) { asset in
                    HStack(spacing: 12) {
                        AsyncImage(url: model.previewURL(for: asset, process: OSSStylePreset.builtIns[3].process)) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFill()
                            } else {
                                Image(systemName: "photo").foregroundStyle(.tertiary)
                            }
                        }
                        .frame(width: 44, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(asset.displayAlt)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Text(asset.objectKey)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if let dim = asset.dimensionsText {
                            Text(dim)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Text(SystemHelpers.formatBytes(asset.uploadedBytes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 68, alignment: .trailing)

                        Text(SystemHelpers.formatRelativeDate(asset.uploadedAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 70, alignment: .trailing)

                        Button("复制") {
                            model.copyAssetLink(asset)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 3)
                    .contextMenu { assetContextMenu(for: asset) }
                }
                .listStyle(.inset)
            }
        }
        .overlay(alignment: .bottom) {
            if !model.selectedAssetIDs.isEmpty {
                batchActionBar
                    .padding(.bottom, 16)
            }
        }
        .navigationTitle("上传历史")
        .confirmationDialog(
            "删除图片资产",
            isPresented: Binding(
                get: { pendingDeleteAsset != nil },
                set: { if !$0 { pendingDeleteAsset = nil } }
            ),
            presenting: pendingDeleteAsset
        ) { asset in
            Button("仅移除本地历史") {
                Task { await model.deleteAsset(asset, alsoDeleteFromOSS: false) }
                pendingDeleteAsset = nil
            }
            Button("同时从阿里云 OSS 永久删除", role: .destructive) {
                Task { await model.deleteAsset(asset, alsoDeleteFromOSS: true) }
                pendingDeleteAsset = nil
            }
            Button("取消", role: .cancel) {
                pendingDeleteAsset = nil
            }
        } message: { asset in
            Text("确认处理「\(asset.originalFileName)」？从阿里云 OSS 删除后引用该图片的文章或网页将失效。")
        }
    }

    private var filterToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索文件名、Alt、OSS 路径或标签…", text: $model.historySearchQuery)
                    .textFieldStyle(.plain)
                if !model.historySearchQuery.isEmpty {
                    Button {
                        model.historySearchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Toggle("仅当前方案", isOn: $model.historyFilterProfileOnly)
                .toggleStyle(.checkbox)
                .controlSize(.small)

            Picker("视图", selection: $model.historyGridMode) {
                Image(systemName: "square.grid.2x2").tag(true)
                Image(systemName: "list.bullet").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(width: 72)

            Menu {
                Button("导出 Markdown 图库清单…") { model.exportMarkdownReport() }
                Button("导出 CSV 资产明细…") { model.exportCSVInventory() }
                Divider()
                Button("全选当前筛选结果") {
                    model.selectedAssetIDs = Set(model.filteredAssets.map(\.id))
                }
                if !model.selectedAssetIDs.isEmpty {
                    Button("取消多选") {
                        model.selectedAssetIDs.removeAll()
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var batchActionBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 10) {
                Text("已选 \(model.selectedAssetIDs.count) 项")
                    .font(.callout.weight(.semibold))

                Button("批量复制 Markdown") {
                    model.copySelectedAssetsLinks(format: .markdown)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)

                Button("批量复制 <img>") {
                    model.copySelectedAssetsLinks(format: .htmlImage)
                }
                .buttonStyle(.glass)
                .controlSize(.small)

                Button("批量复制 URL") {
                    model.copySelectedAssetsLinks(format: .url)
                }
                .buttonStyle(.glass)
                .controlSize(.small)

                Button("清空选择") {
                    model.selectedAssetIDs.removeAll()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .glassEffectID("batch-bar", in: batchNS)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(model.document.assets.isEmpty ? "还没有上传记录" : "没有匹配的图片", systemImage: "photo.on.rectangle.angled")
        } description: {
            Text(model.document.assets.isEmpty ? "在「快速上传」拖入图片或按 ⇧⌘V 上传剪贴板截图，历史记录会自动保存在这里。" : "尝试更换搜索关键词或关闭「仅当前方案」筛选。")
        } actions: {
            if model.document.assets.isEmpty {
                Button("上传本地图片") {
                    Task { await model.pickAndUploadFiles() }
                }
                .buttonStyle(.glassProminent)
            }
        }
    }

    private func handleSelection(_ asset: UploadAsset) {
        if NSEvent.modifierFlags.contains(.command) {
            if model.selectedAssetIDs.contains(asset.id) {
                model.selectedAssetIDs.remove(asset.id)
            } else {
                model.selectedAssetIDs.insert(asset.id)
            }
        } else {
            model.selectedAssetIDs.removeAll()
        }
        model.selectedAssetID = asset.id
        model.inspectorVisible = true
    }

    @ViewBuilder
    private func assetContextMenu(for asset: UploadAsset) -> some View {
        Button("复制 Markdown") { model.copyAssetLink(asset, format: .markdown) }
        Button("复制 HTML <img>") { model.copyAssetLink(asset, format: .htmlImage) }
        Button("复制响应式 <picture>") { model.copyAssetLink(asset, format: .htmlPicture) }
        Button("复制纯链接 URL") { model.copyAssetLink(asset, format: .url) }
        Divider()
        if let url = model.previewURL(for: asset) {
            Button("在浏览器中打开") { NSWorkspace.shared.open(url) }
        }
        Divider()
        Button("删除…", role: .destructive) {
            pendingDeleteAsset = asset
        }
    }
}
