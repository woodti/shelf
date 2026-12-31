# 图床管家（Shelf）完整产品方案与竞品调研

## 1. 产品定位与三项约定

- **一句话定位**：专为 macOS 26 打造的阿里云 OSS 原生图床管家，打通「写 Markdown 顺滑配图」与「做网站高性能出图」的完整闭环。
- **目标平台**：macOS 26+ · Apple Silicon (`arm64`) · 纯 Swift 6 + SwiftUI（Liquid Glass）· 零第三方依赖。
- **开源 / 闭源**：开源（MIT License，GitHub 仓库 `woodti/shelf`）。
- **分发方式**：GitHub Release 公证 DMG（Apple Developer ID 签名 + Hardened Runtime + Apple Notarization & Stapling）+ Homebrew Cask（`woodti/homebrew-tap`）。
- **收费方式**：免费。

---

## 2. 开源与闭源竞品深度调研

我们横向对比了当前 macOS 生态中最具代表性的 6 款开源与闭源图床/资产工具，提炼出「应该吸收的精华」和「必须避开的坑」：

| 竞品 | 属性 | 突出优点（汲取） | 明显痛点（规避） |
| :--- | :--- | :--- | :--- |
| **PicGo** | 开源 (MIT) | 生态标准（Typora / Obsidian 插件协议）、路径模板、快捷复制 | Electron 内存占用高、界面与 macOS 割裂、依赖 Node 插件易崩溃、无原生云端目录管理 |
| **PicList** | 开源 (AGPL) | 补齐了云端 Bucket 目录浏览/删除、批量管理与上传前压缩 | 仍是 Electron 架构，界面繁杂，缺乏 Apple Silicon 原生性能与 Liquid Glass 一致性 |
| **uPic** | 开源/商店 | 纯 Swift 原生轻量、菜单栏拖拽/剪贴板上传快 | 缺少完整的云端空间管理、缺少面向网站的响应图/OSS 样式拼接与 Markdown 文档批量迁移 |
| **iPic** | 闭源商业 | 写 Markdown 体验极度顺滑、剪贴板自动识别上传、链接格式切换快 | 闭源不可扩展、不开放 CLI/MCP 给现代 AI 编辑器与工作流 |
| **Picsee** | 闭源商业 | 视觉化图库、检视器元信息直观、检索筛选高效 | 定位过重（本地相册+截图标注+素材库），偏离轻快纯粹的图床核心路径 |
| **Dropshare** | 闭源商业 | 多配置方案（Profile）、自定义 CDN 域名、系统 Keychain 凭证管理、专业缓存控制 | 偏向通用文件分发，未深度适配阿里云 OSS 图片处理（`x-oss-process`）与中文 Markdown 生态 |

---

## 3. 聚焦两大核心场景的差异化设计

### 场景一：写 Markdown（Typora / Obsidian / VS Code / Cursor / 公众号 / 博客）
1. **零切换摩擦**：菜单栏常驻 Liquid Glass 浮窗支持直接拖拽文件、一键上传剪贴板截图（`⇧⌘V`）、或开启「剪贴板监听」自动提示上传，上传完成自动将 Markdown 链接写入剪贴板。
2. **原生兼容 Typora 与 Obsidian**：
   - 内置 `shelf upload <file...>` 命令行，直接在 Typora 偏好设置中填为自定义上传命令即可实现粘贴即上传。
   - 内置轻量本地 HTTP 服务（`POST /upload`，兼容 PicGo Server 协议，默认 `127.0.0.1:36677`），Obsidian `Image Auto Upload` 等插件零改造直接接入。
3. **Markdown 文档一键迁移与回滚**：拖入单篇 `.md` 或整个文档文件夹，自动跳过代码块，精准识别本地相对/绝对路径图片与第三方外链图片，一键批量优化上传至阿里云 OSS 并原子替换文档链接，同时保留完整快照支持一键撤销回滚。

### 场景二：做网站（Next.js / Astro / Hugo / VitePress / 落地页）
1. **上传前硬件级压缩优化**：调用 Apple Silicon 原生 `ImageIO` / `CoreGraphics`，支持限最大边（如 `1920px` 不放大保护）、转 **AVIF** / JPEG / PNG / HEIC、**目标体积上限（如 ≤ 300 KB）自动二分压缩**、自动 EXIF 方向归正与 GPS 隐私擦除；SVG 矢量图与多帧 GIF 动图自动无损直通。
2. **防 CLS 与响应图代码直出**：上传后自动记录真实像素宽高，一键复制带 `width`/`height` + `loading="lazy" decoding="async"` 的 HTML `<img>`、结合阿里云 OSS `x-oss-process` 的多分辨率 `<picture>` 响应式代码（WebP/AVIF + 1x/2x `srcset`）、Next.js `<Image>` 与 `og:image` Meta。
3. **阿里云 OSS 深度能力原生化**：
   - 纯 Swift `CryptoKit` 实现 **OSS Signature V4 (`OSS4-HMAC-SHA256`)**，支持自定义 CDN 域名、长期缓存头（`Cache-Control: public, max-age=31536000, immutable`）、云端目录树管理（新建目录、移动重命名、批量删除）以及私有 Bucket V4 预签名临时预览/分享。
   - 可视化 **`x-oss-process` 图片处理样式构造器**，告别手写复杂参数串。
4. **AI 原生与自动化**：内置标准 stdio MCP Server（`shelf mcp`），让 AI 编程助手在写文档或开发网站时直接上传素材、查询云端图库、生成响应图标签与执行 Markdown 图床迁移。

---

## 4. 视觉与交互原则（macOS 26 Liquid Glass）

- **标准原生容器**：主窗口采用 `NavigationSplitView` + 侧边栏工作区 + 可折叠右侧检视器（`⌥⌘I`）+ 原生顶部 Toolbar。
- **Liquid Glass 分层**：底部操作条、状态徽章与 `⌘K` 命令面板使用 `GlassEffectContainer` 与 `.glassEffect(.regular, in: ...)`，交互按钮使用 `.buttonStyle(.glass)` / `.buttonStyle(.glassProminent)`。
- **克制色彩**：零自创渐变背景与装饰性色彩，完全使用系统强调色与语义层次，浅色/深色模式与辅助功能（高对比度、降低透明度）天然一致。
- **全键盘优先**：`⇧⌘V` 传剪贴板、`⌘O` 选文件、`⌘K` 命令面板、`⌘1`~`⌘5` 一键按不同格式复制、`⌥⌘I` 切换检视器、`⌘Z / ⇧⌘Z` 撤销重做。
