<div align="center">

<img src="assets/AppIcon.png" width="128" height="128" alt="CoverSync 应用图标" />

# CoverSync

**原生 macOS 桌面应用：智能匹配多平台高清专辑封面，并一键无损写入本地 MP3 的 ID3 标签。**

[English](README.md) · [简体中文](README.zh-CN.md)

![macOS](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-1DB954)

</div>

---

## 为什么开发 CoverSync？

平时听歌时，很多官方冷门曲目、**Remix**、**DJ 版**或现场版在 Spotify 上根本搜不到，只能自己下载保存到 **OneDrive** 里，再同步到全平台播放器里收听。

但手动下载的 MP3 往往**没有封面**，或者封面模糊、带黑边。对于强迫症来说，播放列表里一片灰白默认图标实在无法忍受——**CoverSync** 就是为了解决这个问题而生的。

只需把 MP3 文件或 OneDrive 音乐文件夹直接拖进窗口，软件会自动聚合多个音乐平台匹配高清 1:1 封面，支持前后对比与手动切换候选，一键无损写入 MP3 的 ID3 标签，全平台同步立刻生效。

---

## 核心特性

- **六大封面数据源聚合**：同时支持 **Spotify**、**网易云音乐**、**QQ 音乐**、**酷狗音乐**、**Apple Music / iTunes** 与 **MusicBrainz + Cover Art Archive**。无需配置任何 API Key 即可开箱即用（Spotify 凭证可在设置中按需选填）。
- **智能文件名清洗与多版本区分**：自动去除前置编号与音质后缀（如 `01. 歌手 - 歌名 [FLAC] (320kbps).mp3`），识别 `Remix`、`Live`、`DJ`、`Acoustic`、`Instrumental`、`Remastered` 等版本标签，防止原版与 Remix 错配。
- **感知哈希（pHash）视觉模糊匹配**：内置 64 位 2D DCT 感知哈希算法，当文件名/元数据匹配度不高且本地已有旧封面时，通过视觉相似度自动找回对应的官方高清原图。
- **Spotify 风格 1:1 视觉规范**：基于原生 `ImageIO` + `CoreGraphics` 自动裁去纯色黑/白边、规范 1:1 正方形比例、评估色彩鲜艳度，并通过下采样缩略图与上限缓存避免批量处理时的内存泄漏。
- **纯 Swift 无损原子写入 ID3v2**：完整保留曲名、歌手、专辑、歌词等原有标签帧，仅替换或写入 `APIC`（Front Cover）封面帧，采用 `.atomic` 原子写入绝不损坏音频数据。
- **原生 macOS 流畅体验**：Swift 6 + SwiftUI 原生开发，完美适配深色模式，支持直接拖入单个/多个 MP3 或文件夹，支持批量暂停/恢复与多候选封面一键切换。

---

## 安装与使用

### 方式一：直接下载安装包（推荐，无需命令行）

1. 前往 [GitHub Releases](../../releases) 下载最新的 `CoverSync-v*-macOS.dmg`。
2. 双击打开 `.dmg`，将 **CoverSync** 拖入 **Applications（应用程序）** 文件夹。
3. 之后随时通过 **聚焦搜索（`⌘Space`）**、**启动台** 或 **程序坞（Dock）** 打开即可，无需打开终端。

> **首次打开提示**：由于开源项目未购买 Apple 付费开发者公证证书，macOS 首次打开可能会提示无法验证开发者。右键点击 `CoverSync.app` 选择「打开」，或在终端执行一次 `xattr -cr /Applications/CoverSync.app` 即可正常使用。

### 方式二：源码一键编译并安装到「应用程序」

环境要求：macOS 14+，已安装 Swift 6（Xcode 或 Command Line Tools）：

```bash
git clone https://github.com/Phinsin666/CoverSync.git
cd CoverSync
./scripts/build_app.sh --install
```

脚本会自动编译 Release 版本、打包带图标的 `CoverSync.app` 与 `.dmg` 安装镜像，并直接安装到 `/Applications/CoverSync.app`。

---

## 使用流程

1. 将单个/多个 MP3 文件或整个音乐文件夹（如 OneDrive 音乐目录）直接**拖入窗口**，或点击顶部「导入（`⌘O`）」。
2. 点击「智能匹配（`⌘R`）」，后台多源并发搜索并筛选最佳高清封面。
3. 在右侧详情面板对比「当前内嵌封面」与「匹配高清封面」，也可点击下方候选列表自由切换其他来源封面。
4. 点击「应用全部」或单曲「写入 MP3 ID3 标签」，完成后即可在全平台播放器看到高清封面。

---

## 技术栈

- **语言与界面**：Swift 6、SwiftUI（macOS 14+），零第三方依赖
- **音频标签**：纯 Swift ID3v2.2 / v2.3 / v2.4 & ID3v1 解析与原子化 `APIC` 写入
- **图像处理**：`ImageIO`、`CoreGraphics`、64-bit 2D DCT 感知哈希（pHash）
- **并发引擎**：Swift `TaskGroup` 并发池 + `PauseGate` 协作式暂停/恢复 + HTTP 429 限流退避

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
