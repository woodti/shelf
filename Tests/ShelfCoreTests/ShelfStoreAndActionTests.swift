import Foundation
import Testing
@testable import ShelfCore

@Suite("ShelfStore, PatchEngine, and UploadCoordinator Tests")
struct ShelfStoreAndActionTests {
    @Test("Atomic JSON store preserves schemaVersion, metadata, and built-in presets")
    func storeRoundTripAndExports() throws {
        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("shelf-store-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let store = ShelfStore(fileURL: tmpFile)
        var doc = ShelfDocument.makeDefault()
        doc.metadata["customFlag"] = .bool(true)
        let profile = try #require(doc.activeProfile)
        let asset = UploadAsset(
            profileID: profile.id,
            profileName: profile.name,
            bucket: "demo",
            objectKey: "blog/2026/a.avif",
            publicURL: "https://cdn.example.com/blog/2026/a.avif",
            originalFileName: "a.png",
            mimeType: "image/avif",
            width: 1200,
            height: 800,
            originalBytes: 400_000,
            uploadedBytes: 80_000,
            sha256: "deadbeef",
            tags: ["blog", "cover"],
            note: "Hero image"
        )
        doc.assets.append(asset)

        try store.save(doc)
        let loaded = try store.load()
        #expect(loaded.schemaVersion == 1)
        #expect(loaded.metadata["customFlag"] == .bool(true))
        #expect(loaded.assets.count == 1)
        #expect(loaded.assets[0].savedPercentage == 80.0)

        let md = ShelfStore.exportAssetsMarkdown(loaded.assets)
        #expect(md.contains("https://cdn.example.com/blog/2026/a.avif"))

        let csv = ShelfStore.exportAssetsCSV(loaded.assets)
        #expect(csv.contains("blog/2026/a.avif"))
        #expect(csv.contains("blog;cover"))
    }

    @Test("PatchEngine supports structured mutations with Undo and Redo")
    func patchEngineUndoRedo() throws {
        var doc = ShelfDocument.makeDefault()
        var engine = ShelfPatchEngine()
        let initialCount = doc.profiles.count

        let newProfile = OSSProfile(name: "文档备份", region: "cn-beijing", bucket: "backup-bucket")
        engine.apply(.upsertProfile(newProfile), to: &doc)
        #expect(doc.profiles.count == initialCount + 1)
        #expect(engine.canUndo)

        engine.apply(.setActiveProfile(id: newProfile.id), to: &doc)
        #expect(doc.activeProfileID == newProfile.id)

        _ = engine.undo(document: &doc)
        #expect(doc.activeProfileID != newProfile.id)
        #expect(engine.canRedo)

        _ = engine.undo(document: &doc)
        #expect(doc.profiles.count == initialCount)

        _ = engine.redo(document: &doc)
        #expect(doc.profiles.count == initialCount + 1)
    }

    @Test("UploadCoordinator deduplicates identical payloads by SHA-256")
    func coordinatorDeduplication() async throws {
        let mock = MockOSSClient()
        let coordinator = UploadCoordinator(client: mock)
        let profile = OSSProfile(
            name: "Blog",
            region: "cn-hangzhou",
            bucket: "demo",
            accessKeyID: "AK",
            customDomain: "https://cdn.example.com",
            optimization: .losslessOriginal
        )
        let creds = OSSCredentials(accessKeyID: "AK", accessKeySecret: "SK")
        let svgData = Data("<svg><path d='M0 0h10v10H0z'/></svg>".utf8)

        let first = try await coordinator.uploadData(
            svgData,
            fileName: "icon.svg",
            profile: profile,
            credentials: creds,
            existingAssets: []
        )
        #expect(first.deduplicated == false)
        #expect(mock.uploadedKeys.count == 1)

        let second = try await coordinator.uploadData(
            svgData,
            fileName: "icon-copy.svg",
            profile: profile,
            credentials: creds,
            existingAssets: [first.asset]
        )
        #expect(second.deduplicated == true)
        #expect(second.asset.id == first.asset.id)
        #expect(mock.uploadedKeys.count == 1)
    }

    @Test("EnvCredentialLoader parses .env syntax and Keychain fallback")
    func envAndSecretStore() throws {
        let parsed = EnvCredentialLoader.parseDotEnv(content: """
        # Aliyun OSS
        export ALIYUN_OSS_ACCESS_KEY_ID="LTAI5tDemo"
        ALIYUN_OSS_ACCESS_KEY_SECRET='SuperSecret'
        """)
        #expect(parsed["ALIYUN_OSS_ACCESS_KEY_ID"] == "LTAI5tDemo")
        #expect(parsed["ALIYUN_OSS_ACCESS_KEY_SECRET"] == "SuperSecret")

        let mem = InMemorySecretStore()
        let manager = ProfileCredentialManager(store: mem)
        let profile = OSSProfile(name: "Test", bucket: "b", accessKeyID: "AK123")
        try manager.save(accessKeySecret: "SK999", securityToken: "STS1", for: profile.id)
        let loaded = manager.loadCredentials(for: profile, allowEnvFallback: false)
        #expect(loaded.accessKeyID == "AK123")
        #expect(loaded.accessKeySecret == "SK999")
        #expect(loaded.securityToken == "STS1")
        #expect(manager.hasStoredSecret(for: profile.id) == true)
    }
}
