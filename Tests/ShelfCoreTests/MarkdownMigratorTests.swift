import Foundation
import Testing
@testable import ShelfCore

final class MockOSSClient: OSSClientProtocol, @unchecked Sendable {
    private let lock = NSLock()
    var uploadedKeys: [String] = []
    var deletedKeys: [String] = []
    var objects: [String: Data] = [:]

    func testConnection(profile: OSSProfile, credentials: OSSCredentials) async throws {}

    func putObject(
        profile: OSSProfile,
        credentials: OSSCredentials,
        key: String,
        data: Data,
        contentType: String,
        cacheControl: String?
    ) async throws -> OSSPutResult {
        let count = lock.withLock {
            uploadedKeys.append(key)
            objects[key] = data
            return uploadedKeys.count
        }
        let url = profile.publicURL(for: key)?.absoluteString ?? "https://cdn.example.com/\(key)"
        return OSSPutResult(objectKey: key, eTag: "mock-etag-\(count)", publicURL: url)
    }

    func listObjects(
        profile: OSSProfile,
        credentials: OSSCredentials,
        prefix: String,
        delimiter: String,
        maxKeys: Int,
        continuationToken: String?
    ) async throws -> CloudListResult {
        let items = lock.withLock {
            objects.keys.sorted().filter { $0.hasPrefix(prefix) }.map {
                CloudObjectItem(key: $0, isFolder: false, size: objects[$0]?.count ?? 0)
            }
        }
        return CloudListResult(prefix: prefix, folders: [], objects: items, isTruncated: false, nextContinuationToken: nil)
    }

    func headObject(profile: OSSProfile, credentials: OSSCredentials, key: String) async throws -> OSSObjectMetadata {
        let len = lock.withLock { objects[key]?.count ?? 0 }
        return OSSObjectMetadata(contentLength: len, contentType: "image/png", eTag: "mock", lastModified: nil)
    }

    func deleteObject(profile: OSSProfile, credentials: OSSCredentials, key: String) async throws {
        lock.withLock {
            deletedKeys.append(key)
            objects.removeValue(forKey: key)
        }
    }

    func deleteObjects(profile: OSSProfile, credentials: OSSCredentials, keys: [String]) async throws {
        for key in keys {
            try await deleteObject(profile: profile, credentials: credentials, key: key)
        }
    }

    func copyObject(profile: OSSProfile, credentials: OSSCredentials, sourceKey: String, destinationKey: String) async throws {
        lock.withLock {
            objects[destinationKey] = objects[sourceKey]
        }
    }

    func createFolder(profile: OSSProfile, credentials: OSSCredentials, folderKey: String) async throws {}

    func presignedGetURL(profile: OSSProfile, credentials: OSSCredentials, key: String, expiresIn: Int, process: OSSImageProcess) -> URL? {
        OSSSignatureV4.presignedURL(profile: profile, objectKey: key, credentials: credentials, expiresIn: expiresIn)
    }
}

@Suite("MarkdownMigrator Tests")
struct MarkdownMigratorTests {
    @Test("Scans Markdown and HTML images while ignoring fenced and inline code blocks")
    func scanSkipsCodeBlocks() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-md-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let imgURL = tmpDir.appendingPathComponent("diagram.svg")
        try Data("<svg><rect/></svg>".utf8).write(to: imgURL)

        let mdURL = tmpDir.appendingPathComponent("post.md")
        let markdown = """
        # Demo Post

        ![架构图](./diagram.svg)

        <img src="./diagram.svg" alt="HTML图" />

        ![外链](https://other.site/pic.png)

        ![已在OSS](https://cdn.example.com/blog/existing.png)

        ![丢失](./missing.png)

        Inline example: `![ignored](./diagram.svg)`

        ```markdown
        ![fenced](./diagram.svg)
        <img src="./diagram.svg" />
        ```
        """
        try markdown.write(to: mdURL, atomically: true, encoding: .utf8)

        let profile = OSSProfile(
            name: "Blog",
            region: "cn-hangzhou",
            bucket: "demo-bucket",
            accessKeyID: "AK",
            customDomain: "https://cdn.example.com",
            basePath: "blog",
            optimization: .losslessOriginal
        )

        let refs = MarkdownMigrator.scan(files: [mdURL], profile: profile)
        #expect(refs.count == 5)
        #expect(refs.filter { $0.kind == .localFile }.count == 2)
        #expect(refs.filter { $0.kind == .remoteExternal }.count == 1)
        #expect(refs.filter { $0.kind == .alreadyOnOSS }.count == 1)
        #expect(refs.filter { $0.kind == .missingLocalFile }.count == 1)
    }

    @Test("Migrates local images with deduplication and supports exact rollback")
    func migrateAndRollback() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-migrate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let imgURL = tmpDir.appendingPathComponent("chart.svg")
        try Data("<svg><circle r='5'/></svg>".utf8).write(to: imgURL)

        let mdURL = tmpDir.appendingPathComponent("article.md")
        let original = """
        First: ![Chart](./chart.svg)
        Second: <img src="./chart.svg" alt="Chart 2" />
        ```md
        ![DoNotTouch](./chart.svg)
        ```
        """
        try original.write(to: mdURL, atomically: true, encoding: .utf8)

        let profile = OSSProfile(
            name: "Blog",
            region: "cn-hangzhou",
            bucket: "demo-bucket",
            accessKeyID: "AK",
            customDomain: "https://cdn.example.com",
            basePath: "blog",
            optimization: .losslessOriginal
        )
        let creds = OSSCredentials(accessKeyID: "AK", accessKeySecret: "SK")
        let mockClient = MockOSSClient()
        let coordinator = UploadCoordinator(client: mockClient)

        let refs = MarkdownMigrator.scan(files: [mdURL], profile: profile)
        let report = await MarkdownMigrator.migrate(
            references: refs,
            profile: profile,
            credentials: creds,
            coordinator: coordinator,
            existingAssets: [],
            includeRemote: false,
            dryRun: false
        )

        #expect(report.failures.isEmpty)
        #expect(report.modifiedFiles == 1)
        #expect(report.replacedCount == 2)
        #expect(mockClient.uploadedKeys.count == 1)

        let updated = try String(contentsOf: mdURL, encoding: .utf8)
        #expect(updated.contains("![Chart](https://cdn.example.com/blog/"))
        #expect(updated.contains("src=\"https://cdn.example.com/blog/"))
        #expect(updated.contains("![DoNotTouch](./chart.svg)"))

        try MarkdownMigrator.rollback(report.rollbackEntries)
        let restored = try String(contentsOf: mdURL, encoding: .utf8)
        #expect(restored == original)
    }
}
