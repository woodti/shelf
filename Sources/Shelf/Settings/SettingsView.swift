import ShelfCore
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var editingProfileID: UUID?

    var body: some View {
        TabView {
            OSSProfilesSettingsTab(model: model, editingProfileID: $editingProfileID)
                .tabItem {
                    Label("阿里云 OSS", systemImage: "icloud.and.arrow.up")
                }

            OptimizationAndPathTab(model: model, editingProfileID: $editingProfileID)
                .tabItem {
                    Label("压缩与路径", systemImage: "slider.horizontal.3")
                }

            LinksAndStylesTab(model: model)
                .tabItem {
                    Label("链接与样式", systemImage: "wand.and.stars")
                }

            IntegrationsTab(model: model)
                .tabItem {
                    Label("生态与备份", systemImage: "terminal")
                }
        }
        .frame(width: 740, height: 540)
        .onAppear {
            if editingProfileID == nil {
                editingProfileID = model.activeProfile?.id ?? model.document.profiles.first?.id
            }
        }
    }
}

// MARK: - Tab 1: Aliyun OSS Profiles

private struct OSSProfilesSettingsTab: View {
    @Bindable var model: AppModel
    @Binding var editingProfileID: UUID?

    @State private var draft = OSSProfile()
    @State private var secretInput = ""
    @State private var stsTokenInput = ""
    @State private var hasStoredSecret = false
    @State private var isTesting = false
    @State private var testResultMessage: String?
    @State private var testSucceeded = false

    var body: some View {
        HSplitView {
            // 左侧方案列表
            VStack(spacing: 0) {
                List(model.document.profiles, selection: $editingProfileID) { profile in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                                .font(.callout.weight(.medium))
                            Text(profile.bucket.isEmpty ? "未填写 Bucket" : profile.bucket)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if profile.id == model.activeProfile?.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.accentColor)
                                .font(.caption)
                        }
                    }
                    .tag(profile.id)
                }
                .listStyle(.sidebar)

                Divider()
                HStack(spacing: 8) {
                    Button {
                        let created = OSSProfile(name: "新阿里云方案")
                        model.apply(.upsertProfile(created))
                        editingProfileID = created.id
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)

                    Button {
                        if let id = editingProfileID, model.document.profiles.count > 1 {
                            model.deleteProfile(id: id)
                            editingProfileID = model.document.profiles.first?.id
                        }
                    } label: {
                        Image(systemName: "minus")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.document.profiles.count <= 1)

                    Spacer()

                    if let id = editingProfileID, id != model.activeProfile?.id {
                        Button("设为默认") {
                            model.selectProfile(id)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(8)
            }
            .frame(minWidth: 185, maxWidth: 215)

            // 右侧配置表单
            Form {
                Section("基本信息") {
                    TextField("方案名称", text: $draft.name, prompt: Text("如：博客 Markdown / 官网资源"))
                    Picker("阿里云地域", selection: $draft.region) {
                        ForEach(AliyunRegion.presets) { reg in
                            Text("\(reg.displayName) · \(reg.id)").tag(reg.id)
                        }
                    }
                    TextField("Bucket 名称", text: $draft.bucket, prompt: Text("如：my-blog-assets"))
                    TextField("自定义 Endpoint（留空自动）", text: $draft.endpointOverride, prompt: Text("默认：\(draft.endpointHost)"))
                }

                Section("访问凭证（AccessKey Secret 安全存储在系统钥匙串）") {
                    TextField("AccessKey ID", text: $draft.accessKeyID, prompt: Text("LTAI5t..."))
                    SecureField(
                        "AccessKey Secret",
                        text: $secretInput,
                        prompt: Text(hasStoredSecret ? "已安全保存在系统钥匙串（留空保持不变）" : "粘贴阿里云 RAM 子账号 Secret")
                    )
                    SecureField("STS Security Token（可选）", text: $stsTokenInput, prompt: Text("临时凭证时填写"))
                }

                Section("域名与网站缓存策略") {
                    TextField("自定义 CDN 域名（推荐）", text: $draft.customDomain, prompt: Text("如：https://cdn.yourdomain.com"))
                    TextField("默认存储目录前缀", text: $draft.basePath, prompt: Text("如：blog 或 site/assets"))
                    TextField("HTTP Cache-Control", text: $draft.cacheControl, prompt: Text("public, max-age=31536000, immutable"))
                    Toggle("使用 HTTPS 访问链接", isOn: $draft.useHTTPS)
                    Toggle("私有 Bucket（预览与分享使用 V4 临时签名 URL）", isOn: $draft.isPrivateBucket)
                }

                Section {
                    HStack(spacing: 10) {
                        Button("保存方案") {
                            saveDraft()
                        }
                        .buttonStyle(.glassProminent)

                        Button {
                            Task { await runConnectionTest() }
                        } label: {
                            if isTesting {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("测试连接")
                            }
                        }
                        .buttonStyle(.glass)
                        .disabled(isTesting)

                        Spacer()
                    }

                    if let msg = testResultMessage {
                        Label(msg, systemImage: testSucceeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.caption)
                            .foregroundStyle(testSucceeded ? .green : .red)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .onAppear { loadDraft() }
        .onChange(of: editingProfileID) { _, _ in loadDraft() }
    }

    private func loadDraft() {
        let targetID = editingProfileID ?? model.activeProfile?.id ?? model.document.profiles.first?.id
        editingProfileID = targetID
        guard let found = model.document.profiles.first(where: { $0.id == targetID }) else { return }
        draft = found
        secretInput = ""
        stsTokenInput = ""
        hasStoredSecret = model.credentialManager.hasStoredSecret(for: found.id)
        testResultMessage = nil
    }

    private func saveDraft() {
        let secretToSave: String? = secretInput.isEmpty ? nil : secretInput
        let tokenToSave: String? = stsTokenInput.isEmpty ? nil : stsTokenInput
        model.saveProfile(draft, accessKeySecret: secretToSave, securityToken: tokenToSave)
        if secretToSave != nil {
            hasStoredSecret = true
            secretInput = ""
        }
    }

    private func runConnectionTest() async {
        isTesting = true
        testResultMessage = nil
        defer { isTesting = false }
        let res = await model.testConnection(
            profile: draft,
            secretOverride: secretInput.isEmpty ? nil : secretInput,
            tokenOverride: stsTokenInput.isEmpty ? nil : stsTokenInput
        )
        switch res {
        case .success(let message):
            testSucceeded = true
            testResultMessage = message
        case .failure(let error):
            testSucceeded = false
            testResultMessage = error.localizedDescription
        }
    }
}

// MARK: - Tab 2: Optimization & Path Template

private struct OptimizationAndPathTab: View {
    @Bindable var model: AppModel
    @Binding var editingProfileID: UUID?

    @State private var draft = OSSProfile()
    @State private var enableMaxEdge = true
    @State private var maxEdgeValue = 2048
    @State private var enableMaxKB = false
    @State private var maxKBValue = 300

    private var previewObjectKey: String {
        let ctx = PathTemplate.Context(
            originalBaseName: "架构设计 封面图",
            fileExtension: draft.optimization.outputFormat.fileExtension ?? "png",
            contentHash: "a1b2c3d4e5f67890",
            width: 1920,
            height: 1080
        )
        return PathTemplate.render(basePath: draft.basePath, template: draft.pathTemplate, context: ctx)
    }

    var body: some View {
        Form {
            Section("当前编辑方案") {
                Picker("方案", selection: $editingProfileID) {
                    ForEach(model.document.profiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
                HStack(spacing: 8) {
                    Text("快捷预设：").foregroundStyle(.secondary)
                    Button("Markdown 均衡") {
                        draft.optimization = .markdownBalanced
                        syncSliders()
                    }
                    .controlSize(.small)
                    Button("网站极致 AVIF") {
                        draft.optimization = .websitePerformance
                        syncSliders()
                    }
                    .controlSize(.small)
                    Button("原图无损直传") {
                        draft.optimization = .losslessOriginal
                        syncSliders()
                    }
                    .controlSize(.small)
                }
            }

            Section("上传前本地硬件优化（Apple Silicon 原生 ImageIO）") {
                Toggle("启用上传前智能压缩与隐私清理", isOn: $draft.optimization.enabled)

                if draft.optimization.enabled {
                    Picker("输出格式", selection: $draft.optimization.outputFormat) {
                        ForEach(ImageOutputFormat.allCases) { fmt in
                            Text(fmt.displayName).tag(fmt)
                        }
                    }

                    HStack {
                        Text("编码画质：\(Int(draft.optimization.quality * 100))%")
                            .monospacedDigit()
                        Slider(value: $draft.optimization.quality, in: 0.4...1.0, step: 0.02)
                    }

                    Toggle("限制最长边（仅缩小，绝不放大）", isOn: $enableMaxEdge)
                    if enableMaxEdge {
                        Stepper("最长边上限：\(maxEdgeValue) px", value: $maxEdgeValue, in: 480...4096, step: 160)
                    }

                    Toggle("卡死单图体积上限（自动二分逼近画质）", isOn: $enableMaxKB)
                    if enableMaxKB {
                        Stepper("目标体积上限：≤ \(maxKBValue) KB", value: $maxKBValue, in: 50...2000, step: 50)
                    }

                    Toggle("擦除 EXIF / GPS 拍摄定位等隐私元数据", isOn: $draft.optimization.stripMetadata)
                    Toggle("多帧 GIF 动图与 SVG 矢量图自动无损直通", isOn: $draft.optimization.skipAnimatedGIF)
                    Toggle("SHA-256 哈希去重（相同图片秒传复用）", isOn: $draft.optimization.deduplicateByHash)
                }
            }

            Section("对象路径命名模板") {
                TextField("路径模板", text: $draft.pathTemplate)
                    .font(.callout.monospaced())

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(PathTemplate.availableTokens, id: \.token) { item in
                            Button(item.token) {
                                draft.pathTemplate += item.token
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help(item.description)
                        }
                    }
                }

                LabeledContent("实时预览") {
                    Text(previewObjectKey)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Section {
                Button("应用并保存优化策略") {
                    draft.optimization.maxEdge = enableMaxEdge ? maxEdgeValue : nil
                    draft.optimization.maxFileSizeKB = enableMaxKB ? maxKBValue : nil
                    draft.optimization.skipSVG = draft.optimization.skipAnimatedGIF
                    model.apply(.upsertProfile(draft))
                    model.showBanner("已保存「\(draft.name)」的压缩与路径配置", tone: .success)
                }
                .buttonStyle(.glassProminent)
            }
        }
        .formStyle(.grouped)
        .onAppear { loadDraft() }
        .onChange(of: editingProfileID) { _, _ in loadDraft() }
    }

    private func loadDraft() {
        let targetID = editingProfileID ?? model.activeProfile?.id ?? model.document.profiles.first?.id
        editingProfileID = targetID
        guard let found = model.document.profiles.first(where: { $0.id == targetID }) else { return }
        draft = found
        syncSliders()
    }

    private func syncSliders() {
        enableMaxEdge = draft.optimization.maxEdge != nil
        maxEdgeValue = draft.optimization.maxEdge ?? 2048
        enableMaxKB = draft.optimization.maxFileSizeKB != nil
        maxKBValue = draft.optimization.maxFileSizeKB ?? 300
    }
}

// MARK: - Tab 3: Link Formatting & Style Presets

private struct LinksAndStylesTab: View {
    @Bindable var model: AppModel
    @State private var newStyleName = ""
    @State private var newStyleValue = ""

    var body: some View {
        Form {
            Section("默认链接行为") {
                Picker("全局默认复制格式", selection: Binding(
                    get: { model.document.preferences.defaultLinkFormat },
                    set: { val in
                        model.updatePreferences { $0.defaultLinkFormat = val }
                        model.selectedLinkFormat = val
                    }
                )) {
                    ForEach(LinkFormatKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }

                Toggle("上传完成后自动写入系统剪贴板", isOn: Binding(
                    get: { model.document.preferences.autoCopyAfterUpload },
                    set: { val in model.updatePreferences { $0.autoCopyAfterUpload = val } }
                ))

                TextField("自定义链接模板（支持 {url} {processUrl} {alt} {width} {height}）", text: Binding(
                    get: { model.document.preferences.customLinkTemplate },
                    set: { val in model.updatePreferences { $0.customLinkTemplate = val } }
                ))
                .font(.callout.monospaced())

                Stepper(
                    "网站大图体积预警阈值：\(model.document.preferences.websiteSizeBudgetKB) KB",
                    value: Binding(
                        get: { model.document.preferences.websiteSizeBudgetKB },
                        set: { val in model.updatePreferences { $0.websiteSizeBudgetKB = val } }
                    ),
                    in: 50...2000,
                    step: 50
                )
            }

            Section("阿里云 OSS 图片样式预设") {
                ForEach(model.document.stylePresets) { preset in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.name)
                                .font(.callout.weight(.medium))
                            Text(preset.process.queryValue ?? "原图无处理参数")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !preset.isBuiltIn {
                            Button(role: .destructive) {
                                model.apply(.deleteStylePreset(id: preset.id))
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("样式名称（如：公众号封面）", text: $newStyleName)
                    TextField("style/xxx 或 image/resize,w_900/format,webp", text: $newStyleValue)
                        .font(.caption.monospaced())
                    Button("添加") {
                        let name = newStyleName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let val = newStyleValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty, !val.isEmpty else { return }
                        let preset = OSSStylePreset(name: name, process: .namedStyle(val), isBuiltIn: false)
                        model.apply(.upsertStylePreset(preset))
                        newStyleName = ""
                        newStyleValue = ""
                    }
                    .disabled(newStyleName.isEmpty || newStyleValue.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tab 4: Integrations & Data

private struct IntegrationsTab: View {
    @Bindable var model: AppModel

    private var typoraCommand: String {
        "\(SystemHelpers.bundledCLIPath) upload"
    }

    private var mcpConfigJSON: String {
        """
        {
          "mcpServers": {
            "shelf": {
              "command": "\(SystemHelpers.bundledCLIPath)",
              "args": ["mcp"]
            }
          }
        }
        """
    }

    var body: some View {
        Form {
            Section("剪贴板自动化") {
                Toggle("监听剪贴板新截图/图片", isOn: Binding(
                    get: { model.document.preferences.watchClipboardImages },
                    set: { val in model.updatePreferences { $0.watchClipboardImages = val } }
                ))
                Toggle("检测到新图片时静默自动上传（无感写作模式）", isOn: Binding(
                    get: { model.document.preferences.autoUploadClipboardSilently },
                    set: { val in model.updatePreferences { $0.autoUploadClipboardSilently = val } }
                ))
                .disabled(!model.document.preferences.watchClipboardImages)
            }

            Section("Typora 原生接入（偏好设置 → 图像 → 自定义命令）") {
                HStack {
                    Text(typoraCommand)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer()
                    Button("复制命令") {
                        SystemHelpers.copyToClipboard(typoraCommand)
                        model.showBanner("已复制 Typora 自定义上传命令", tone: .success)
                    }
                    .controlSize(.small)
                }
            }

            Section("Obsidian / PicGo 本地兼容服务（仅监听 127.0.0.1）") {
                Toggle("启动本地兼容上传接口（POST /upload）", isOn: Binding(
                    get: { model.document.preferences.picgoServerEnabled },
                    set: { val in model.updatePreferences { $0.picgoServerEnabled = val } }
                ))

                HStack {
                    Text("端点地址：http://127.0.0.1:\(model.document.preferences.picgoServerPort)/upload")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                    Spacer()
                    if model.compatServerRunning {
                        Label("运行中", systemImage: "circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    Button("复制地址") {
                        SystemHelpers.copyToClipboard("http://127.0.0.1:\(model.document.preferences.picgoServerPort)/upload")
                        model.showBanner("已复制本地上传接口地址", tone: .success)
                    }
                    .controlSize(.small)
                }

                if let err = model.compatServerError {
                    Text("服务启动异常：\(err)")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section("AI Agent MCP 服务（Antigravity / Claude Code / Codex / Cursor）") {
                HStack(alignment: .top) {
                    Text(mcpConfigJSON)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                    Spacer()
                    Button("复制 MCP JSON") {
                        SystemHelpers.copyToClipboard(mcpConfigJSON)
                        model.showBanner("已复制 MCP 配置 JSON", tone: .success)
                    }
                    .controlSize(.small)
                }
            }

            Section("本地数据导入与导出（脱敏备份，不含密钥）") {
                HStack(spacing: 10) {
                    Button("导出 JSON 备份…") { model.exportJSONBackup() }
                    Button("导入 JSON 备份…") { model.importJSONBackup() }
                    Button("导出 Markdown 图库…") { model.exportMarkdownReport() }
                    Button("导出 CSV 清单…") { model.exportCSVInventory() }
                }
            }
        }
        .formStyle(.grouped)
    }
}
