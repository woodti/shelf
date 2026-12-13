# Shelf（图床管家）技术架构说明

## 1. 模块分层

工程基于 SwiftPM（Swift 6.2+ / macOS 26+ / Apple Silicon `arm64`），零第三方依赖，分为三层：

- **`Sources/ShelfCore`**（纯 Swift 核心库，不依赖 SwiftUI / AppKit）
  - `Models/`：数据模型（`OSSProfile`、`UploadAsset`、`LinkFormat`、`OptimizationConfig`、`PathTemplate`、`JSONValue`），统一带 `schemaVersion` 与 `metadata` 扩展字段。
  - `Security/`：`KeychainStore`（基于 `Security.framework` 读写 `AccessKeySecret` / STS Token）与 `EnvCredentialLoader`（支持 `~/.env` 与 `./.env` 运行时回退）。
  - `OSS/`：`OSSSignatureV4`（纯 `CryptoKit` HMAC-SHA256 V4 签名与预签名 URL）、`OSSXMLParser`（ListObjectsV2 / Delete / Error XML 解析）、`AliyunOSSClient`（基于 `URLSession` 的 `actor` 客户端）。
  - `Pipeline/`：`ImageOptimizer`（原生 `ImageIO` / `CoreGraphics` 缩放、格式转换、二分体积逼近、EXIF 剥离、GIF/SVG 直通）、`UploadCoordinator`（去重 + 压缩 + 路径渲染 + 上传 + 入库）、`MarkdownMigrator`（Markdown/HTML 图片扫描、跳过围栏代码块、批量上云、原子替换与回滚快照）。
  - `Storage/`：`ShelfStore`（原子写入 JSON 持久化 + JSON/Markdown/CSV 导入导出）、`ActionLog`（结构化补丁与撤销重做引擎）。
  - `Server/`：`PicGoCompatServer`（基于 `Network.framework` 的轻量本地 HTTP 上传兼容服务）。
- **`Sources/Shelf`**（SwiftUI + AppKit 原生 macOS 26 界面层，只依赖 `ShelfCore`）
  - 主工作台窗口（快速上传、上传历史、云端空间、Markdown 迁移 + 右侧检视器）
  - 菜单栏常驻浮窗（`MenuBarExtra` `.window`）
  - `⌘K` 聚焦风格命令面板
  - 原生 `Settings` 偏好设置窗口
- **`Sources/ShelfCLI`**（命令行与 MCP 服务，只依赖 `ShelfCore`）
  - `shelf upload / list / delete / migrate / profiles / history / server / mcp`
  - 与 `.app` 同捆在 `Shelf.app/Contents/Helpers/shelf`。

## 2. 数据持久化与安全规范

- **本地数据目录**：`~/Library/Application Support/Shelf/`
  - `store.json`：`schemaVersion = 1`，包含 `profiles`（不含密钥）、`assets`（上传历史）、`stylePresets`、`preferences` 及预留 `metadata: [String: JSONValue]`。
  - `migrations/`：Markdown 迁移前的原子回滚快照。
  - 全部文件通过临时文件 + `FileManager.replaceItemAt` 原子写入，防止崩溃损毁。
- **凭证安全**：
  - `AccessKeySecret` 与可选 `SecurityToken` 仅保存在 macOS 系统钥匙串（Service: `app.shelf.mac.oss`），绝不写入 `store.json`、日志或导出备份中。
  - 导出 JSON 备份时仅导出 Profile 结构与上传记录，天然脱敏。

## 3. 阿里云 OSS Signature V4 实现细节

- 规范请求：`HTTPVerb \n CanonicalURI \n CanonicalQueryString \n CanonicalHeaders \n AdditionalHeaders \n HashedPayload`
- `CanonicalURI` 遵循 OSS V4 规范，始终包含 Bucket 前缀（如 `/<bucket>/<encoded-key>`，列举 Bucket 时为 `/<bucket>/`）。
- 默认签名头包括 `content-type`、`content-md5` 与全部 `x-oss-*`（含 `x-oss-date` 与 `x-oss-content-sha256: UNSIGNED-PAYLOAD`），`host` 作为 `AdditionalHeaders=host` 显式参与签名。
- 密钥派生链：`HMAC-SHA256("aliyun_v4" + secret, YYYYMMDD) -> region -> "oss" -> "aliyun_v4_request"`，自动将 `oss-cn-hangzhou` 规范化为 `cn-hangzhou`。
- 支持 V4 Query 预签名 URL（`x-oss-signature-version=OSS4-HMAC-SHA256`），用于私有 Bucket 安全预览与限时分享。
