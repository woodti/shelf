import Foundation

public struct UploadOutcome: Sendable, Equatable {
    public let asset: UploadAsset
    public let deduplicated: Bool

    public init(asset: UploadAsset, deduplicated: Bool) {
        self.asset = asset
        self.deduplicated = deduplicated
    }
}

/// 端到端上传协调器：预处理优化 -> 哈希去重 -> 路径模板生成 -> OSS 上传 -> 产出资产记录。
public struct UploadCoordinator: Sendable {
    public let client: any OSSClientProtocol

    public init(client: any OSSClientProtocol = AliyunOSSClient()) {
        self.client = client
    }

    public func uploadData(
        _ rawData: Data,
        fileName: String,
        altText: String = "",
        profile: OSSProfile,
        credentials: OSSCredentials,
        existingAssets: [UploadAsset] = [],
        overrideDirectory: String? = nil,
        source: UploadSource = .drop,
        date: Date = Date()
    ) async throws -> UploadOutcome {
        let payload = ImageOptimizer.optimize(
            data: rawData,
            originalFileName: fileName,
            config: profile.optimization
        )

        // 1. 哈希去重检查（同一 Profile + 相同 Bucket + 相同 SHA-256 且未指定覆盖目标目录）
        if profile.optimization.deduplicateByHash && overrideDirectory == nil {
            if let existing = existingAssets.first(where: {
                $0.profileID == profile.id &&
                $0.bucket == profile.bucket &&
                $0.sha256 == payload.sha256
            }) {
                return UploadOutcome(asset: existing, deduplicated: true)
            }
        }

        // 2. 渲染云端对象 Key
        let baseName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        let objectKey: String
        if let dir = overrideDirectory {
            let filePart = "\(PathTemplate.slugify(baseName))-\(String(payload.sha256.prefix(8))).\(payload.fileExtension)"
            objectKey = PathTemplate.joinObjectKey(basePath: dir, relativePath: filePart)
        } else {
            let ctx = PathTemplate.Context(
                originalBaseName: baseName,
                fileExtension: payload.fileExtension,
                contentHash: payload.sha256,
                date: date,
                width: payload.width,
                height: payload.height
            )
            objectKey = PathTemplate.render(
                basePath: profile.basePath,
                template: profile.pathTemplate,
                context: ctx
            )
        }

        // 3. 上传到阿里云 OSS
        let putResult = try await client.putObject(
            profile: profile,
            credentials: credentials,
            key: objectKey,
            data: payload.data,
            contentType: payload.mimeType,
            cacheControl: profile.cacheControl.isEmpty ? nil : profile.cacheControl
        )

        let asset = UploadAsset(
            profileID: profile.id,
            profileName: profile.name,
            bucket: profile.bucket,
            objectKey: putResult.objectKey,
            publicURL: putResult.publicURL,
            originalFileName: fileName,
            altText: altText.isEmpty ? baseName : altText,
            mimeType: payload.mimeType,
            width: payload.width,
            height: payload.height,
            originalBytes: payload.originalBytes,
            uploadedBytes: payload.optimizedBytes,
            sha256: payload.sha256,
            eTag: putResult.eTag,
            uploadedAt: date,
            tags: [],
            note: payload.passthroughReason ?? "",
            source: source
        )

        return UploadOutcome(asset: asset, deduplicated: false)
    }

    public func uploadFile(
        at fileURL: URL,
        altText: String = "",
        profile: OSSProfile,
        credentials: OSSCredentials,
        existingAssets: [UploadAsset] = [],
        overrideDirectory: String? = nil,
        source: UploadSource = .drop
    ) async throws -> UploadOutcome {
        let data = try Data(contentsOf: fileURL)
        return try await uploadData(
            data,
            fileName: fileURL.lastPathComponent,
            altText: altText,
            profile: profile,
            credentials: credentials,
            existingAssets: existingAssets,
            overrideDirectory: overrideDirectory,
            source: source
        )
    }
}
