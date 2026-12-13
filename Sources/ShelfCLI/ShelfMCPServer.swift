import Foundation
import ShelfCore

/// 标准 stdio JSON-RPC 2.0 MCP 服务（供 Antigravity / Claude Code / Codex / Cursor 等 AI Agent 调用）。
struct ShelfMCPServer {
    func run() async {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let data = trimmed.data(using: .utf8),
                  let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                continue
            }

            let id = req["id"]
            let method = req["method"] as? String ?? ""
            let params = req["params"] as? [String: Any] ?? [:]

            if method.hasPrefix("notifications/") {
                continue
            }

            let response: [String: Any]
            switch method {
            case "initialize":
                response = makeResult(id: id, result: [
                    "protocolVersion": "2024-11-05",
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "shelf", "version": ShelfCLI.version],
                ])
            case "tools/list":
                response = makeResult(id: id, result: ["tools": toolSchemas()])
            case "tools/call":
                let name = params["name"] as? String ?? ""
                let arguments = params["arguments"] as? [String: Any] ?? [:]
                response = await handleToolCall(id: id, name: name, args: arguments)
            case "ping":
                response = makeResult(id: id, result: [:])
            default:
                response = makeError(id: id, code: -32601, message: "Method not found: \(method)")
            }

            if let outData = try? JSONSerialization.data(withJSONObject: response),
               let outStr = String(data: outData, encoding: .utf8)
            {
                print(outStr)
                fflush(stdout)
            }
        }
    }

    private func handleToolCall(id: Any?, name: String, args: [String: Any]) async -> [String: Any] {
        do {
            let text: String
            switch name {
            case "shelf_list_profiles":
                let doc = try ShelfStore().load()
                let items = doc.profiles.map { p -> [String: Any] in
                    [
                        "id": p.id.uuidString,
                        "name": p.name,
                        "bucket": p.bucket,
                        "region": p.normalizedRegion,
                        "customDomain": p.customDomain,
                        "basePath": p.basePath,
                        "isActive": p.id == doc.activeProfile?.id,
                        "isPrivateBucket": p.isPrivateBucket,
                    ]
                }
                text = toJSONString(items)

            case "shelf_upload_file":
                guard let path = args["path"] as? String, !path.isEmpty else {
                    throw OSSClientError.incompleteConfiguration("Missing required parameter 'path'")
                }
                let store = ShelfStore()
                var doc = try store.load()
                let profile = try ShelfCLI.resolveProfile(in: doc, named: args["profile"] as? String)
                let creds = ProfileCredentialManager().loadCredentials(for: profile)
                let style = ShelfCLI.resolveStyle(in: doc, named: args["style"] as? String, profile: profile)
                let formatKind = ShelfCLI.parseLinkFormat(args["format"] as? String) ?? profile.defaultLinkFormat

                let outcome = try await UploadCoordinator(client: AliyunOSSClient()).uploadFile(
                    at: URL(fileURLWithPath: path),
                    altText: args["alt"] as? String ?? "",
                    profile: profile,
                    credentials: creds,
                    existingAssets: doc.assets,
                    overrideDirectory: args["directory"] as? String,
                    source: .mcp
                )
                if !outcome.deduplicated {
                    doc.assets.insert(outcome.asset, at: 0)
                    try store.save(doc)
                }

                let formatted = LinkFormatter.format(
                    asset: outcome.asset,
                    format: formatKind,
                    process: style,
                    customTemplate: doc.preferences.customLinkTemplate
                )
                text = toJSONString([
                    "url": outcome.asset.publicURL,
                    "processedUrl": style.applying(to: outcome.asset.publicURL),
                    "formatted": formatted,
                    "markdown": LinkFormatter.format(asset: outcome.asset, format: .markdown, process: style),
                    "htmlImage": LinkFormatter.format(asset: outcome.asset, format: .htmlImage, process: style),
                    "htmlPicture": LinkFormatter.format(asset: outcome.asset, format: .htmlPicture, process: style),
                    "objectKey": outcome.asset.objectKey,
                    "width": outcome.asset.width as Any,
                    "height": outcome.asset.height as Any,
                    "uploadedBytes": outcome.asset.uploadedBytes,
                    "deduplicated": outcome.deduplicated,
                ])

            case "shelf_list_cloud":
                let doc = try ShelfStore().load()
                let profile = try ShelfCLI.resolveProfile(in: doc, named: args["profile"] as? String)
                let creds = ProfileCredentialManager().loadCredentials(for: profile)
                let prefix = args["prefix"] as? String ?? ""
                let limit = args["limit"] as? Int ?? 50
                let res = try await AliyunOSSClient().listObjects(
                    profile: profile,
                    credentials: creds,
                    prefix: prefix,
                    delimiter: "/",
                    maxKeys: limit
                )
                text = toJSONString([
                    "prefix": res.prefix,
                    "folders": res.folders.map(\.key),
                    "objects": res.objects.map { [
                        "key": $0.key,
                        "size": $0.size,
                        "url": profile.publicURL(for: $0.key)?.absoluteString ?? "",
                    ] },
                ])

            case "shelf_list_history":
                let doc = try ShelfStore().load()
                let query = (args["query"] as? String ?? "").lowercased()
                let limit = args["limit"] as? Int ?? 20
                let filtered = doc.assets.filter { asset in
                    query.isEmpty ||
                    asset.originalFileName.lowercased().contains(query) ||
                    asset.altText.lowercased().contains(query) ||
                    asset.objectKey.lowercased().contains(query)
                }.prefix(limit)
                text = toJSONString(filtered.map { [
                    "id": $0.id.uuidString,
                    "fileName": $0.originalFileName,
                    "objectKey": $0.objectKey,
                    "url": $0.publicURL,
                    "width": $0.width as Any,
                    "height": $0.height as Any,
                    "uploadedBytes": $0.uploadedBytes,
                ] })

            case "shelf_format_link":
                guard let url = args["url"] as? String, !url.isEmpty else {
                    throw OSSClientError.incompleteConfiguration("Missing required parameter 'url'")
                }
                let alt = args["alt"] as? String ?? "image"
                let width = args["width"] as? Int
                let height = args["height"] as? Int
                let formatKind = ShelfCLI.parseLinkFormat(args["format"] as? String) ?? .markdown
                let process: OSSImageProcess = (args["style"] as? String).map { .namedStyle($0) } ?? .none
                let snippet = LinkFormatter.format(
                    url: url,
                    alt: alt,
                    filename: alt,
                    width: width,
                    height: height,
                    format: formatKind,
                    process: process
                )
                text = snippet

            case "shelf_migrate_markdown":
                guard let targetPath = args["path"] as? String, !targetPath.isEmpty else {
                    throw OSSClientError.incompleteConfiguration("Missing required parameter 'path'")
                }
                let store = ShelfStore()
                var doc = try store.load()
                let profile = try ShelfCLI.resolveProfile(in: doc, named: args["profile"] as? String)
                let creds = ProfileCredentialManager().loadCredentials(for: profile)
                let dryRun = args["dryRun"] as? Bool ?? true
                let includeRemote = args["includeRemote"] as? Bool ?? false
                let files = MarkdownMigrator.collectMarkdownFiles(at: [URL(fileURLWithPath: targetPath)])
                let refs = MarkdownMigrator.scan(files: files, profile: profile)
                let report = await MarkdownMigrator.migrate(
                    references: refs,
                    profile: profile,
                    credentials: creds,
                    coordinator: UploadCoordinator(client: AliyunOSSClient()),
                    existingAssets: doc.assets,
                    includeRemote: includeRemote,
                    dryRun: dryRun
                )
                if !dryRun && !report.uploadedAssets.isEmpty {
                    for asset in report.uploadedAssets { doc.assets.insert(asset, at: 0) }
                    try store.save(doc)
                }
                text = toJSONString([
                    "scannedFiles": files.count,
                    "referencesFound": refs.count,
                    "modifiedFiles": report.modifiedFiles,
                    "replacedCount": report.replacedCount,
                    "uploadedCount": report.uploadedAssets.count,
                    "dryRun": dryRun,
                    "failures": report.failures,
                ])

            case "shelf_delete_object":
                guard let key = args["key"] as? String, !key.isEmpty else {
                    throw OSSClientError.incompleteConfiguration("Missing required parameter 'key'")
                }
                let doc = try ShelfStore().load()
                let profile = try ShelfCLI.resolveProfile(in: doc, named: args["profile"] as? String)
                let creds = ProfileCredentialManager().loadCredentials(for: profile)
                try await AliyunOSSClient().deleteObject(profile: profile, credentials: creds, key: key)
                text = "Deleted \(key) from Aliyun OSS bucket \(profile.bucket)."

            default:
                return makeError(id: id, code: -32602, message: "Unknown tool: \(name)")
            }

            return makeResult(id: id, result: [
                "content": [["type": "text", "text": text]],
            ])
        } catch {
            return makeResult(id: id, result: [
                "isError": true,
                "content": [["type": "text", "text": error.localizedDescription]],
            ])
        }
    }

    private func toolSchemas() -> [[String: Any]] {
        [
            [
                "name": "shelf_list_profiles",
                "description": "List configured Aliyun OSS profiles in Shelf (sanitized, without secrets).",
                "inputSchema": ["type": "object", "properties": [:]],
            ],
            [
                "name": "shelf_upload_file",
                "description": "Optimize and upload a local image file to Aliyun OSS, returning Markdown, HTML <img>, responsive <picture>, and processed URLs.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Absolute local file path to the image"],
                        "alt": ["type": "string", "description": "Optional alt text for Markdown/HTML"],
                        "profile": ["type": "string", "description": "Optional profile name"],
                        "format": ["type": "string", "description": "url, markdown, html, picture, jsx, css"],
                        "style": ["type": "string", "description": "Optional OSS style preset name or x-oss-process value"],
                        "directory": ["type": "string", "description": "Optional override OSS directory prefix"],
                    ],
                    "required": ["path"],
                ],
            ],
            [
                "name": "shelf_list_cloud",
                "description": "List folders and objects inside the configured Aliyun OSS bucket.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "prefix": ["type": "string", "description": "Directory prefix (e.g. blog/2026/)"],
                        "limit": ["type": "integer", "description": "Max objects to return (default 50)"],
                        "profile": ["type": "string", "description": "Optional profile name"],
                    ],
                ],
            ],
            [
                "name": "shelf_list_history",
                "description": "Search local upload history in Shelf.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Optional search keyword"],
                        "limit": ["type": "integer", "description": "Max records (default 20)"],
                    ],
                ],
            ],
            [
                "name": "shelf_format_link",
                "description": "Format an OSS image URL into Markdown, CLS-safe HTML <img>, responsive <picture>, or JSX.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string"],
                        "alt": ["type": "string"],
                        "width": ["type": "integer"],
                        "height": ["type": "integer"],
                        "format": ["type": "string"],
                        "style": ["type": "string"],
                    ],
                    "required": ["url"],
                ],
            ],
            [
                "name": "shelf_migrate_markdown",
                "description": "Scan or migrate local/external image references in a Markdown file or folder to Aliyun OSS.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Path to a .md file or directory"],
                        "dryRun": ["type": "boolean", "description": "Default true; set false to upload and rewrite files"],
                        "includeRemote": ["type": "boolean", "description": "Also re-host third-party remote URLs"],
                        "profile": ["type": "string"],
                    ],
                    "required": ["path"],
                ],
            ],
            [
                "name": "shelf_delete_object",
                "description": "Delete a specific object key from the configured Aliyun OSS bucket.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "key": ["type": "string", "description": "Exact OSS object key to delete"],
                        "profile": ["type": "string"],
                    ],
                    "required": ["key"],
                ],
            ],
        ]
    }

    private func makeResult(id: Any?, result: Any) -> [String: Any] {
        var payload: [String: Any] = ["jsonrpc": "2.0", "result": result]
        if let id { payload["id"] = id }
        return payload
    }

    private func makeError(id: Any?, code: Int, message: String) -> [String: Any] {
        var payload: [String: Any] = [
            "jsonrpc": "2.0",
            "error": ["code": code, "message": message],
        ]
        if let id { payload["id"] = id }
        return payload
    }

    private func toJSONString(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8)
        else {
            return "{}"
        }
        return str
    }
}
