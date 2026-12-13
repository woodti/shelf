import ShelfCore
import SwiftUI
import UniformTypeIdentifiers

struct MarkdownMigratorView: View {
    @Bindable var model: AppModel
    @State private var isDropTargeted = false

    private var localCount: Int { model.markdownReferences.filter { $0.kind == .localFile }.count }
    private var remoteCount: Int { model.markdownReferences.filter { $0.kind == .remoteExternal }.count }
    private var onOSSCount: Int { model.markdownReferences.filter { $0.kind == .alreadyOnOSS }.count }
    private var missingCount: Int { model.markdownReferences.filter { $0.kind == .missingLocalFile }.count }
    private var actionableCount: Int { localCount + (model.includeRemoteInMigration ? remoteCount : 0) }

    var body: some View {
        VStack(spacing: 0) {
            headerPanel
            Divider()

            if model.scannedMarkdownFiles.isEmpty {
                emptyDropView
            } else {
                List {
                    if let report = model.lastMigrationReport {
                        Section("最近一次迁移结果") {
                            HStack(spacing: 12) {
                                Image(systemName: report.failures.isEmpty ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(report.failures.isEmpty ? .green : .orange)
                                    .font(.title3)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("已更新 \(report.modifiedFiles) 篇文档，替换 \(report.replacedCount) 处图片链接（新上传 \(report.uploadedAssets.count) 张）")
                                        .font(.callout.weight(.medium))
                                    if !report.failures.isEmpty {
                                        Text("有 \(report.failures.count) 处失败：\(report.failures.first ?? "")")
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                    }
                                }

                                Spacer()

                                if !report.rollbackEntries.isEmpty {
                                    Button("一键回滚原文档") {
                                        model.rollbackLastMigration()
                                    }
                                    .buttonStyle(.glass)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section("扫描到的图片引用（\(model.markdownReferences.count) 处 · 自动跳过代码块）") {
                        ForEach(model.markdownReferences) { ref in
                            HStack(spacing: 12) {
                                statusBadge(for: ref.kind)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text("\(ref.markdownFileURL.lastPathComponent):\(ref.lineNumber)")
                                            .font(.callout.weight(.medium))
                                        Text(ref.syntax == .markdown ? "Markdown" : "HTML <img>")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(.quaternary, in: Capsule())
                                    }
                                    Text(ref.rawTarget)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer()

                                if !ref.altText.isEmpty {
                                    Text("alt: \(ref.altText)")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Markdown 迁移")
    }

    private var headerPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    model.pickAndScanMarkdown()
                } label: {
                    Label("选择 .md 文件或目录", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.glass)

                Toggle("同时转存第三方外链图", isOn: $model.includeRemoteInMigration)
                    .toggleStyle(.checkbox)

                Picker("替换后附加 OSS 样式", selection: $model.migrationStylePresetID) {
                    ForEach(model.document.stylePresets) { preset in
                        Text(preset.name).tag(Optional(preset.id))
                    }
                }
                .frame(maxWidth: 260)

                Spacer()

                Button {
                    Task { await model.runMarkdownMigration() }
                } label: {
                    if model.isMigrating {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("一键上云并替换（\(actionableCount)）", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(actionableCount == 0 || model.isMigrating || !model.isActiveProfileReady)
            }

            if !model.scannedMarkdownFiles.isEmpty {
                HStack(spacing: 14) {
                    metricPill("已扫文档", value: model.scannedMarkdownFiles.count, color: .secondary)
                    metricPill("本地待上云", value: localCount, color: .accentColor)
                    metricPill("第三方外链", value: remoteCount, color: .orange)
                    metricPill("已在当前 OSS", value: onOSSCount, color: .green)
                    if missingCount > 0 {
                        metricPill("本地缺失", value: missingCount, color: .red)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var emptyDropView: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.text.image")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)

            Text("拖入 Markdown 文件或整个博客目录")
                .font(.title3.weight(.semibold))

            Text("自动扫描 ![alt](path) 与 <img src=\"...\">（智能忽略代码块），批量压缩上传阿里云 OSS 并原子替换链接，支持一键回滚。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)

            Button("选择 Markdown 文件或文件夹") {
                model.pickAndScanMarkdown()
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(isDropTargeted ? Color.accentColor.opacity(0.07) : Color.clear)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            Task {
                var urls: [URL] = []
                for provider in providers {
                    if let url = await loadURL(from: provider) {
                        urls.append(url)
                    }
                }
                if !urls.isEmpty {
                    model.scanMarkdown(urls: urls)
                }
            }
            return true
        }
    }

    private func metricPill(_ title: String, value: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text("\(value)").font(.caption.monospacedDigit().weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.4), in: Capsule())
    }

    private func statusBadge(for kind: MarkdownImageKind) -> some View {
        let color: Color = switch kind {
        case .localFile: .accentColor
        case .remoteExternal: .orange
        case .alreadyOnOSS: .green
        case .missingLocalFile: .red
        }
        return Text(kind.displayName)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .frame(width: 86)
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
