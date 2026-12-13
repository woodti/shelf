import ShelfCore
import SwiftUI

struct MainWorkspaceView: View {
    @Bindable var model: AppModel
    @Namespace private var glassNamespace
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 205, ideal: 228, max: 280)
        } detail: {
            ZStack(alignment: .bottom) {
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                floatingOverlays
            }
            .inspector(isPresented: $model.inspectorVisible) {
                AssetInspectorView(model: model)
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 420)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await model.uploadClipboard() }
                } label: {
                    Label("传剪贴板", systemImage: "doc.on.clipboard")
                }
                .help("上传剪贴板图片（⇧⌘V）")

                Button {
                    Task { await model.pickAndUploadFiles() }
                } label: {
                    Label("选择图片", systemImage: "plus")
                }
                .help("选择本地图片上传（⌘O）")

                Button {
                    model.showCommandPalette = true
                } label: {
                    Label("命令面板", systemImage: "command")
                }
                .help("打开命令面板（⌘K）")

                Button {
                    withAnimation(.snappy) {
                        model.inspectorVisible.toggle()
                    }
                } label: {
                    Label("检视器", systemImage: "sidebar.right")
                }
                .help("显示或隐藏右侧检视器（⌥⌘I）")
            }
        }
        .overlay {
            if model.showCommandPalette {
                CommandPaletteView(model: model, isPresented: $model.showCommandPalette)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(.snappy(duration: 0.2), value: model.showCommandPalette)
        .animation(.snappy(duration: 0.22), value: model.statusBanner?.id)
        .animation(.snappy(duration: 0.22), value: model.clipboardDetectedPrompt)
    }

    private var pendingLocalMigrationCount: Int {
        model.markdownReferences.reduce(0) { $0 + ($1.kind == .localFile ? 1 : 0) }
    }

    private var sidebarContent: some View {
        List(selection: $model.selectedSection) {
            Section("工作区") {
                ForEach(WorkspaceSection.allCases) { section in
                    Label {
                        HStack {
                            Text(section.title)
                            Spacer()
                            if section == .history && !model.document.assets.isEmpty {
                                Text("\(model.document.assets.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if section == .migrate && pendingLocalMigrationCount > 0 {
                                Text("\(pendingLocalMigrationCount)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: section.systemImage)
                    }
                    .tag(section)
                }
            }

            Section("阿里云 OSS 方案") {
                ForEach(model.document.profiles) { profile in
                    sidebarProfileRow(profile)
                }

                Button {
                    openSettings()
                } label: {
                    Label("配置与偏好设置…", systemImage: "slider.horizontal.3")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("图床管家")
    }

    private func sidebarProfileRow(_ profile: OSSProfile) -> some View {
        let isActive = profile.id == model.activeProfile?.id
        let creds = model.credentialManager.loadCredentials(for: profile)
        let ready = !profile.bucket.isEmpty && creds.isComplete

        return Button {
            model.selectProfile(profile.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                    .font(.body)

                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.callout.weight(isActive ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(profile.bucket.isEmpty ? "待配置 Bucket" : "\(profile.bucket) · \(profile.normalizedRegion)")
                        .font(.caption2)
                        .foregroundStyle(ready ? Color.secondary : Color.orange)
                        .lineLimit(1)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedSection {
        case .upload:
            QuickUploadView(model: model)
        case .history:
            HistoryGalleryView(model: model)
        case .cloud:
            CloudBrowserView(model: model)
        case .migrate:
            MarkdownMigratorView(model: model)
        }
    }

    private var floatingOverlays: some View {
        VStack(spacing: 10) {
            if model.clipboardDetectedPrompt {
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: "photo.badge.plus")
                            .foregroundStyle(Color.accentColor)
                        Text("检测到剪贴板有新图片")
                            .font(.callout.weight(.medium))
                        Button("立即上传") {
                            Task { await model.uploadClipboard() }
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)

                        Button {
                            model.clipboardDetectedPrompt = false
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID("clipboard-prompt", in: glassNamespace)
                }
            }

            if let banner = model.statusBanner {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: iconName(for: banner.tone))
                            .foregroundStyle(iconColor(for: banner.tone))
                        Text(banner.message)
                            .font(.callout)
                            .lineLimit(2)
                        Button {
                            model.statusBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID("status-banner", in: glassNamespace)
                }
            }
        }
        .padding(.bottom, 18)
        .padding(.horizontal, 20)
    }

    private func iconName(for tone: StatusBanner.Tone) -> String {
        switch tone {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private func iconColor(for tone: StatusBanner.Tone) -> Color {
        switch tone {
        case .info: .accentColor
        case .success: .green
        case .warning: .orange
        case .error: .red
        }
    }
}
