import ShelfCore
import SwiftUI

struct CloudBrowserView: View {
    @Bindable var model: AppModel
    @State private var showNewFolderSheet = false
    @State private var newFolderName = ""
    @State private var renamingItem: CloudObjectItem?
    @State private var renameTargetKey = ""
    @State private var deletingItem: CloudObjectItem?
    @Environment(\.openSettings) private var openSettings

    private var breadcrumbSegments: [(title: String, prefix: String)] {
        var result: [(String, String)] = [("根目录", "")]
        let parts = model.cloudPrefix.split(separator: "/").map(String.init)
        var running = ""
        for part in parts {
            running += part + "/"
            result.append((part, running))
        }
        return result
    }

    private var filteredObjects: [CloudObjectItem] {
        let q = model.cloudSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return model.cloudObjects }
        return model.cloudObjects.filter { $0.displayName.lowercased().contains(q) || $0.key.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            cloudHeaderBar
            Divider()

            if let error = model.cloudError {
                ContentUnavailableView {
                    Label("无法读取阿里云 OSS 空间", systemImage: "icloud.slash")
                } description: {
                    Text(error)
                } actions: {
                    HStack(spacing: 10) {
                        Button("打开设置") { openSettings() }
                            .buttonStyle(.glassProminent)
                        Button("重试") {
                            Task { await model.refreshCloud() }
                        }
                        .buttonStyle(.glass)
                    }
                }
            } else if model.isLoadingCloud && model.cloudFolders.isEmpty && model.cloudObjects.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在列举阿里云 OSS 对象…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.cloudFolders.isEmpty && filteredObjects.isEmpty {
                ContentUnavailableView {
                    Label("当前目录为空", systemImage: "folder")
                } description: {
                    Text(model.cloudPrefix.isEmpty ? "点击「刷新」加载云端文件，或直接上传图片到此 Bucket。" : "目录 /\(model.cloudPrefix) 中还没有文件。")
                } actions: {
                    HStack(spacing: 10) {
                        Button("上传到此目录") {
                            Task { await model.pickAndUploadFiles(overrideDirectory: model.cloudPrefix) }
                        }
                        .buttonStyle(.glassProminent)
                        Button("刷新") {
                            Task { await model.refreshCloud() }
                        }
                        .buttonStyle(.glass)
                    }
                }
            } else {
                List {
                    if !model.cloudFolders.isEmpty {
                        Section("目录") {
                            ForEach(model.cloudFolders) { folder in
                                Button {
                                    Task { await model.openCloudFolder(folder.key) }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "folder.fill")
                                            .foregroundStyle(Color.accentColor)
                                        Text(folder.displayName)
                                            .font(.callout.weight(.medium))
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Section("云端文件（\(filteredObjects.count)）") {
                        ForEach(filteredObjects) { item in
                            cloudObjectRow(item)
                        }

                        if model.cloudNextToken != nil {
                            HStack {
                                Spacer()
                                Button("加载更多对象…") {
                                    Task { await model.refreshCloud(append: true) }
                                }
                                .buttonStyle(.glass)
                                Spacer()
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("云端空间")
        .task(id: model.activeProfile?.id) {
            if model.isActiveProfileReady && model.cloudFolders.isEmpty && model.cloudObjects.isEmpty {
                await model.refreshCloud()
            }
        }
        .sheet(isPresented: $showNewFolderSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text("在当前目录新建云端文件夹")
                    .font(.headline)
                Text("当前路径：/\(model.cloudPrefix)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                TextField("目录名称（如 2026-launch）", text: $newFolderName)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("取消") { showNewFolderSheet = false }
                    Button("创建") {
                        let name = newFolderName
                        newFolderName = ""
                        showNewFolderSheet = false
                        Task { await model.createCloudFolder(named: name) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
        .sheet(item: $renamingItem) { item in
            VStack(alignment: .leading, spacing: 14) {
                Text("重命名 / 移动云端对象")
                    .font(.headline)
                Text("原路径：\(item.key)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                TextField("新对象路径", text: $renameTargetKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                HStack {
                    Spacer()
                    Button("取消") { renamingItem = nil }
                    Button("确认移动") {
                        let target = renameTargetKey
                        renamingItem = nil
                        Task { await model.renameCloudObject(item, newKey: target) }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(renameTargetKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 440)
        }
        .confirmationDialog(
            "确认从阿里云 OSS 永久删除？",
            isPresented: Binding(
                get: { deletingItem != nil },
                set: { if !$0 { deletingItem = nil } }
            ),
            presenting: deletingItem
        ) { item in
            Button("永久删除 \(item.displayName)", role: .destructive) {
                Task { await model.deleteCloudObject(item) }
                deletingItem = nil
            }
            Button("取消", role: .cancel) { deletingItem = nil }
        } message: { item in
            Text("对象路径：\(item.key)。删除后无法恢复，引用该外链的网页或 Markdown 将无法加载此图。")
        }
    }

    private var cloudHeaderBar: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(breadcrumbSegments.enumerated()), id: \.offset) { index, seg in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Button(seg.title) {
                            Task { await model.openCloudFolder(seg.prefix) }
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(index == breadcrumbSegments.count - 1 ? .semibold : .regular))
                        .foregroundStyle(index == breadcrumbSegments.count - 1 ? .primary : .secondary)
                    }
                }
            }

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("过滤当前目录…", text: $model.cloudSearchQuery)
                    .textFieldStyle(.plain)
                    .frame(width: 140)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Button {
                showNewFolderSheet = true
            } label: {
                Label("新建目录", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.glass)
            .controlSize(.small)

            Button {
                Task { await model.pickAndUploadFiles(overrideDirectory: model.cloudPrefix) }
            } label: {
                Label("传到此目录", systemImage: "arrow.up.doc")
            }
            .buttonStyle(.glassProminent)
            .controlSize(.small)

            Button {
                Task { await model.refreshCloud() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .disabled(model.isLoadingCloud)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func cloudObjectRow(_ item: CloudObjectItem) -> some View {
        HStack(spacing: 12) {
            Group {
                if item.isImage, let url = model.cloudObjectDisplayURL(item) {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo").foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    Image(systemName: "doc")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 42, height: 34)
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(item.key)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(SystemHelpers.formatBytes(item.size))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .trailing)

            if let date = item.lastModified {
                Text(SystemHelpers.formatRelativeDate(date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .trailing)
            }

            Button("复制 \(model.selectedLinkFormat.shortLabel)") {
                model.copyCloudObjectLink(item)
            }
            .buttonStyle(.glass)
            .controlSize(.small)

            Menu {
                Button("复制 Markdown") { model.copyCloudObjectLink(item, format: .markdown) }
                Button("复制 HTML <img>") { model.copyCloudObjectLink(item, format: .htmlImage) }
                Button("复制纯链接 URL") { model.copyCloudObjectLink(item, format: .url) }
                Button("复制 1 小时临时预签名链接") {
                    if let url = model.cloudObjectDisplayURL(item, presigned: true) {
                        SystemHelpers.copyToClipboard(url.absoluteString)
                        model.showBanner("已复制 V4 临时预签名链接（1 小时有效）", tone: .success)
                    }
                }
                if let url = model.cloudObjectDisplayURL(item) {
                    Button("在浏览器中打开") { NSWorkspace.shared.open(url) }
                }
                Divider()
                Button("重命名 / 移动…") {
                    renameTargetKey = item.key
                    renamingItem = item
                }
                Button("从 OSS 删除…", role: .destructive) {
                    deletingItem = item
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.vertical, 3)
    }
}
