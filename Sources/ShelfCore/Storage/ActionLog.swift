import Foundation

/// AI 原生结构化操作补丁（GUI、CLI、MCP 共用同一套可撤销修改接口）。
public enum ShelfPatch: Sendable, Codable, Equatable {
    case upsertProfile(OSSProfile)
    case deleteProfile(id: UUID)
    case setActiveProfile(id: UUID)
    case addAsset(UploadAsset)
    case updateAssetMeta(id: UUID, altText: String, tags: [String], note: String)
    case deleteAssets(ids: [UUID])
    case upsertStylePreset(OSSStylePreset)
    case deleteStylePreset(id: UUID)
    case updatePreferences(ShelfPreferences)

    public var summary: String {
        switch self {
        case .upsertProfile(let p): "保存配置方案「\(p.name)」"
        case .deleteProfile: "删除配置方案"
        case .setActiveProfile: "切换当前配置方案"
        case .addAsset(let a): "记录资产「\(a.originalFileName)」"
        case .updateAssetMeta: "更新图片元信息"
        case .deleteAssets(let ids): "移除 \(ids.count) 条历史记录"
        case .upsertStylePreset(let s): "保存样式预设「\(s.name)」"
        case .deleteStylePreset: "删除样式预设"
        case .updatePreferences: "更新应用偏好设置"
        }
    }
}

/// 可撤销补丁引擎：将每次结构化修改映射为纯函数变换并维护 Undo/Redo 栈。
public struct ShelfPatchEngine: Sendable {
    public struct HistoryEntry: Sendable, Equatable {
        public let patch: ShelfPatch
        public let previousDocument: ShelfDocument
    }

    public private(set) var undoStack: [HistoryEntry] = []
    public private(set) var redoStack: [HistoryEntry] = []
    public let maxHistory: Int

    public init(maxHistory: Int = 50) {
        self.maxHistory = maxHistory
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoSummary: String? { undoStack.last?.patch.summary }
    public var redoSummary: String? { redoStack.last?.patch.summary }

    public mutating func apply(_ patch: ShelfPatch, to document: inout ShelfDocument) {
        let snapshot = document
        Self.reduce(patch: patch, document: &document)
        guard document != snapshot else { return }
        undoStack.append(HistoryEntry(patch: patch, previousDocument: snapshot))
        if undoStack.count > maxHistory {
            undoStack.removeFirst(undoStack.count - maxHistory)
        }
        redoStack.removeAll()
    }

    @discardableResult
    public mutating func undo(document: inout ShelfDocument) -> String? {
        guard let last = undoStack.popLast() else { return nil }
        let currentSnapshot = document
        document = last.previousDocument
        redoStack.append(HistoryEntry(patch: last.patch, previousDocument: currentSnapshot))
        return last.patch.summary
    }

    @discardableResult
    public mutating func redo(document: inout ShelfDocument) -> String? {
        guard let next = redoStack.popLast() else { return nil }
        let currentSnapshot = document
        document = next.previousDocument
        undoStack.append(HistoryEntry(patch: next.patch, previousDocument: currentSnapshot))
        return next.patch.summary
    }

    public static func reduce(patch: ShelfPatch, document: inout ShelfDocument) {
        switch patch {
        case .upsertProfile(let profile):
            if let idx = document.profiles.firstIndex(where: { $0.id == profile.id }) {
                document.profiles[idx] = profile
            } else {
                document.profiles.append(profile)
            }
            if document.activeProfileID == nil {
                document.activeProfileID = profile.id
            }

        case .deleteProfile(let id):
            document.profiles.removeAll { $0.id == id }
            if document.activeProfileID == id {
                document.activeProfileID = document.profiles.first?.id
            }

        case .setActiveProfile(let id):
            if document.profiles.contains(where: { $0.id == id }) {
                document.activeProfileID = id
            }

        case .addAsset(let asset):
            document.assets.removeAll { $0.id == asset.id }
            document.assets.insert(asset, at: 0)

        case .updateAssetMeta(let id, let altText, let tags, let note):
            if let idx = document.assets.firstIndex(where: { $0.id == id }) {
                document.assets[idx].altText = altText
                document.assets[idx].tags = tags
                document.assets[idx].note = note
            }

        case .deleteAssets(let ids):
            let set = Set(ids)
            document.assets.removeAll { set.contains($0.id) }

        case .upsertStylePreset(let preset):
            if let idx = document.stylePresets.firstIndex(where: { $0.id == preset.id }) {
                document.stylePresets[idx] = preset
            } else {
                document.stylePresets.append(preset)
            }

        case .deleteStylePreset(let id):
            document.stylePresets.removeAll { $0.id == id && !$0.isBuiltIn }

        case .updatePreferences(let prefs):
            document.preferences = prefs
        }
    }
}
