import AppKit
import ShelfCore
import SwiftUI

@main
struct ShelfApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("图床管家", id: "main") {
            MainWorkspaceView(model: model)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1180, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("上传本地图片…") {
                    Task { await model.pickAndUploadFiles() }
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("上传剪贴板图片") {
                    Task { await model.uploadClipboard() }
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Button("扫描 Markdown 迁移…") {
                    model.selectedSection = .migrate
                    model.pickAndScanMarkdown()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Divider()

                Button("导出脱敏 JSON 备份…") {
                    model.exportJSONBackup()
                }
                Button("导入 JSON 备份…") {
                    model.importJSONBackup()
                }
                Button("导出 Markdown 图库清单…") {
                    model.exportMarkdownReport()
                }
                Button("导出 CSV 资产明细…") {
                    model.exportCSVInventory()
                }
            }

            CommandGroup(replacing: .undoRedo) {
                Button("撤销") {
                    model.undo()
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!model.canUndo)

                Button("重做") {
                    model.redo()
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!model.canRedo)
            }

            CommandMenu("图床操作") {
                Button("打开命令面板") {
                    model.showCommandPalette.toggle()
                }
                .keyboardShortcut("k", modifiers: .command)

                Button(model.inspectorVisible ? "隐藏检视器" : "显示检视器") {
                    withAnimation(.snappy) {
                        model.inspectorVisible.toggle()
                    }
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Divider()

                Button("复制为 Markdown") {
                    model.selectedLinkFormat = .markdown
                    model.copySelectedAssetsLinks(format: .markdown)
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("复制为 HTML <img>") {
                    model.selectedLinkFormat = .htmlImage
                    model.copySelectedAssetsLinks(format: .htmlImage)
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("复制为响应式 <picture>") {
                    model.selectedLinkFormat = .htmlPicture
                    model.copySelectedAssetsLinks(format: .htmlPicture)
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("复制为纯链接 URL") {
                    model.selectedLinkFormat = .url
                    model.copySelectedAssetsLinks(format: .url)
                }
                .keyboardShortcut("4", modifiers: .command)

                Button("复制为 Next.js JSX") {
                    model.selectedLinkFormat = .jsxImage
                    model.copySelectedAssetsLinks(format: .jsxImage)
                }
                .keyboardShortcut("5", modifiers: .command)
            }
        }

        MenuBarExtra("图床管家", systemImage: "icloud.and.arrow.up") {
            MenuBarPopoverView(model: model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(model: model)
        }
    }
}
