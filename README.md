<p align="center">
  <img src="docs/icon.png" width="112" alt="图床管家图标">
</p>

<h1 align="center">图床管家 · Shelf</h1>

<p align="center">
  专为 macOS 26 Liquid Glass 与阿里云 OSS 打造的纯 Swift 原生图床管家。<br>
  围绕「写 Markdown 秒传配图」与「做网站高性能出图」两大核心场景，融汇上传前硬件压图、云端目录浏览、阿里云 <code>x-oss-process</code> 样式调参、Markdown 文档批量迁移与 CLI/MCP 生态。<br>
  <sub>macOS 26+ · Apple Silicon (arm64) · Pure Swift 6 · 零第三方依赖 · 钥匙串安全存储</sub>
</p>

---

## 定位与三项约定

- **一句话定位**：专为阿里云 OSS 打造的 macOS 26 原生图床管家，让 Markdown 写作与网站配图的压缩上传、云端管理、文档迁移与多格式分发一气呵成。
- **开源 / 闭源**：开源（[MIT License](LICENSE)）。
- **分发方式**：GitHub Release 公证 DMG + Homebrew Cask（`woodti/homebrew-tap`）。
- **收费方式**：免费。

---

## 安装

### 方式一：Homebrew（推荐，同时自动安装 `shelf` 命令行）

```bash
brew install --cask woodti/tap/shelf
```

### 方式二：GitHub Release 安装包

前往 [Releases](https://github.com/woodti/shelf/releases/latest) 下载经 Apple Developer ID 签名与 Apple 公证的 `Shelf-<version>-arm64.dmg`，双击打开后拖入「应用程序」即可。

> 系统要求：macOS 26.0+ · Apple Silicon (`arm64`)。

---

## 核心能力

- **纯 Swift 阿里云 OSS Signature V4 (`OSS4-HMAC-SHA256`) 引擎**
  - 零第三方依赖，基于 `CryptoKit` + `URLSession` 原生实现 `PUT Object`、`ListObjectsV2`、`HEAD`、`DELETE` / 批量删除、`CopyObject`（云端重命名/移动）、新建目录与 **私有 Bucket V4 预签名 URL**。
  - 多方案（Profile）秒切：独立配置博客 Markdown、官网静态资源、私有草稿等不同 Bucket、自定义 CDN 域名、路径前缀与网站 `Cache-Control` 缓存策略。
  - `AccessKeySecret` 与可选 STS Token 仅存入 macOS 系统钥匙串（也支持 CLI 运行时读取 `~/.env`），绝不写入普通 JSON 配置文件或导出备份。
- **上传前 Apple Silicon 原生硬件优化**
  - 原生 `ImageIO` / `CoreGraphics` 支持原格式优化、**AVIF**、JPEG、PNG、HEIC 输出，支持限制最长边（绝不放大）、**目标体积上限（如 ≤ 300 KB）自动二分压缩**、方向归正与 GPS/EXIF 隐私擦除。
  - **SVG 矢量图与多帧 GIF 动图自动无损直通**；内置 **SHA-256 哈希去重秒传**，同一图片重复上传直接复用云端链接。
  - 灵活路径模板：`{year}/{month}/{slug}-{shortHash}.{ext}`，自动将中文与空格清洗为 URL 安全 Slug。
- **为「写 Markdown」与「做网站」量身定制**
  - **一键多格式代码直出（`⌘1`~`⌘5`）**：Markdown `![alt](url)`、防 CLS 抖动的 HTML `<img width height loading="lazy" decoding="async">`、结合阿里云 OSS 实时转码的多断点响应式 `<picture>`（AVIF + WebP `srcset`）、Next.js `<Image>`、CSS Background、OpenGraph Meta 与自定义模板。
  - **阿里云 `x-oss-process` 实时调参台**：右侧检视器可视化调整限宽、WebP/AVIF 云端转码、质量或命名样式（`style/xxx`），实时预览效果并一键复制。
  - **Markdown 文档一键迁移与回滚**：拖入单篇 `.md` 或整个博客目录，自动跳过围栏/行内代码块，批量上传本地图与第三方外链并原子替换链接，支持一键回滚原文档。
  - **菜单栏常驻 Liquid Glass 浮窗 + 剪贴板监听**：无需切出编辑器，拖拽或 `⇧⌘V` 秒传剪贴板截图，支持无感静默上传与历史点击即复制。
- **全生态接入：CLI · Typora · Obsidian · AI MCP**
  - 随包内置 `shelf` 命令行（`Shelf.app/Contents/Helpers/shelf`），与主应用共用 `ShelfCore`。
  - 原生兼容 **Typora** 自定义上传命令、**Obsidian** `Image Auto Upload` 本地 PicGo 兼容接口（`127.0.0.1:36677/upload`），以及标准 stdio **MCP Server**（`shelf mcp`）。

---

## 快速构建、签名与公证

```bash
# 1. 运行核心引擎全部单元测试
swift test

# 2. 编译 Apple Silicon macOS 26 Release，Developer ID 签名并打 DMG（产物位于 dist/）
VERSION=0.1.0 ./scripts/build-app.sh

# 3. 带 Apple Notarization 公证与 Stapling 打包（二选一凭证方式）
VERSION=0.1.0 NOTARIZE=1 NOTARY_PROFILE=notary ./scripts/build-app.sh
# 或使用 App Store Connect API Key（自动检测 ~/.appstoreconnect/private_keys/AuthKey_*.p8）
VERSION=0.1.0 NOTARIZE=1 ASC_ISSUER_ID=<issuer-uuid> ./scripts/build-app.sh
```

---

## 编辑器与 AI 集成

### Typora 自定义上传命令
打开 Typora → 偏好设置 → 图像 → 上传服务选择 **Custom Command**，填入：
```bash
/Applications/Shelf.app/Contents/Helpers/shelf upload
```

### Obsidian（Image Auto Upload 插件）
在「图床管家」设置 → 生态与备份中开启「本地兼容上传接口」，在插件中将上传地址指向：
```text
http://127.0.0.1:36677/upload
```

### AI Agent MCP 配置（Antigravity / Claude Code / Codex / Cursor）
```json
{
  "mcpServers": {
    "shelf": {
      "command": "/Applications/Shelf.app/Contents/Helpers/shelf",
      "args": ["mcp"]
    }
  }
}
```

更多竞品调研与架构细节请参阅 [docs/COMPETITIVE_DESIGN.md](docs/COMPETITIVE_DESIGN.md) 与 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。
