import ShelfCore
import SwiftUI

struct CommandPaletteView: View {
    @Bindable var model: AppModel
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool
    @Environment(\.openSettings) private var openSettings

    struct CommandAction: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let systemImage: String
        let shortcutHint: String
        let run: () -> Void
    }

    private var allActions: [CommandAction] {
        var list: [CommandAction] = [
            CommandAction(
                id: "upload-clipboard",
                title: "上传剪贴板图片",
                subtitle: "读取剪贴板截图或图片文件并上传阿里云 OSS",
                systemImage: "doc.on.clipboard",
                shortcutHint: "⇧⌘V"
            ) {
                Task { await model.uploadClipboard() }
            },
            CommandAction(
                id: "upload-files",
                title: "选择本地图片上传…",
                subtitle: "支持批量选择多张图片",
                systemImage: "photo.badge.plus",
                shortcutHint: "⌘O"
            ) {
                Task { await model.pickAndUploadFiles() }
            },
            CommandAction(
                id: "scan-markdown",
                title: "扫描 Markdown 文件/目录迁移图床…",
                subtitle: "自动替换本地图片与第三方外链，支持回滚",
                systemImage: "doc.text.magnifyingglass",
                shortcutHint: "⇧⌘M"
            ) {
                model.selectedSection = .migrate
                model.pickAndScanMarkdown()
            },
            CommandAction(
                id: "open-cloud",
                title: "打开云端空间并刷新目录",
                subtitle: "直接管理阿里云 OSS Bucket 文件与目录",
                systemImage: "icloud",
                shortcutHint: ""
            ) {
                model.selectedSection = .cloud
                Task { await model.refreshCloud() }
            },
            CommandAction(
                id: "open-history",
                title: "查看上传历史图库",
                subtitle: "共 \(model.document.assets.count) 条资产记录",
                systemImage: "photo.on.rectangle.angled",
                shortcutHint: ""
            ) {
                model.selectedSection = .history
            },
            CommandAction(
                id: "toggle-inspector",
                title: model.inspectorVisible ? "隐藏右侧检视器" : "显示右侧检视器",
                subtitle: "查看 OSS 图片样式与网站代码片段",
                systemImage: "sidebar.right",
                shortcutHint: "⌥⌘I"
            ) {
                model.inspectorVisible.toggle()
            },
            CommandAction(
                id: "copy-typora-cmd",
                title: "复制 Typora 自定义上传命令",
                subtitle: "\(SystemHelpers.bundledCLIPath) upload",
                systemImage: "terminal",
                shortcutHint: ""
            ) {
                SystemHelpers.copyToClipboard("\(SystemHelpers.bundledCLIPath) upload")
                model.showBanner("已复制 Typora 自定义上传命令", tone: .success)
            },
            CommandAction(
                id: "open-settings",
                title: "打开偏好设置（阿里云 OSS / 压缩 / 集成）",
                subtitle: "管理 Bucket、钥匙串密钥与路径模板",
                systemImage: "gearshape",
                shortcutHint: "⌘,"
            ) {
                openSettings()
            },
        ]

        // 切换格式动作
        for kind in LinkFormatKind.allCases where kind != .custom {
            list.append(CommandAction(
                id: "fmt-\(kind.rawValue)",
                title: "切换复制格式：\(kind.displayName)",
                subtitle: "上传后默认复制此格式链接",
                systemImage: "link",
                shortcutHint: ""
            ) {
                model.selectedLinkFormat = kind
                model.showBanner("默认复制格式已切换为 \(kind.displayName)", tone: .info)
            })
        }

        // 切换 OSS 方案动作
        for profile in model.document.profiles {
            list.append(CommandAction(
                id: "profile-\(profile.id.uuidString)",
                title: "切换图床方案：\(profile.name)",
                subtitle: profile.bucket.isEmpty ? "尚未配置 Bucket" : "\(profile.bucket) · \(profile.normalizedRegion)",
                systemImage: "externaldrive.connected.to.line.below",
                shortcutHint: ""
            ) {
                model.selectProfile(profile.id)
            })
        }

        // 最近图片快捷复制
        for asset in model.document.assets.prefix(5) {
            list.append(CommandAction(
                id: "copy-asset-\(asset.id.uuidString)",
                title: "复制最近图片：\(asset.displayAlt)",
                subtitle: asset.objectKey,
                systemImage: "doc.on.doc",
                shortcutHint: ""
            ) {
                model.copyAssetLink(asset)
            })
        }

        return list
    }

    private var filteredActions: [CommandAction] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allActions }
        return allActions.filter {
            $0.title.lowercased().contains(q) || $0.subtitle.lowercased().contains(q)
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(.secondary)

                    TextField("输入命令、图床方案或最近图片…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($searchFocused)
                        .onSubmit { executeSelected() }

                    Button {
                        isPresented = false
                    } label: {
                        Text("ESC")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                Divider()

                ScrollView {
                    LazyVStack(spacing: 4) {
                        if filteredActions.isEmpty {
                            Text("没有匹配的命令")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 24)
                        } else {
                            ForEach(Array(filteredActions.enumerated()), id: \.element.id) { index, action in
                                let isSelected = index == selectedIndex
                                Button {
                                    isPresented = false
                                    action.run()
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: action.systemImage)
                                            .frame(width: 22)
                                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(action.title)
                                                .font(.callout.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(action.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }

                                        Spacer()

                                        if !action.shortcutHint.isEmpty {
                                            Text(action.shortcutHint)
                                                .font(.caption.monospaced())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .onHover { hovering in
                                    if hovering { selectedIndex = index }
                                }
                            }
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 360)
            }
            .frame(width: 560)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.20), radius: 28, y: 12)
            .padding(.bottom, 80)
        }
        .onAppear {
            searchFocused = true
            selectedIndex = 0
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onKeyPress(.escape) {
            isPresented = false
            return .handled
        }
        .onKeyPress(.downArrow) {
            if !filteredActions.isEmpty {
                selectedIndex = (selectedIndex + 1) % filteredActions.count
            }
            return .handled
        }
        .onKeyPress(.upArrow) {
            if !filteredActions.isEmpty {
                selectedIndex = (selectedIndex - 1 + filteredActions.count) % filteredActions.count
            }
            return .handled
        }
    }

    private func executeSelected() {
        guard filteredActions.indices.contains(selectedIndex) else { return }
        let action = filteredActions[selectedIndex]
        isPresented = false
        action.run()
    }
}
