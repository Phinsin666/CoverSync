<div align="center">

<img src="assets/AppIcon.png" width="128" height="128" alt="CoverSync App Icon" />

# CoverSync

**Native macOS app that automatically matches HD album artwork and embeds it into your local MP3 ID3 tags.**

[English](README.md) · [简体中文](README.zh-CN.md)

![macOS](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-1DB954)

</div>

---

## Why CoverSync?

Many remixes, DJ edits, live sets, and regional tracks simply aren't available on Spotify. To listen to them across all devices, I download them into **OneDrive** and sync my local music library everywhere.

The problem? Downloaded MP3 files almost always come with **missing, blurry, or ugly album covers** — and my perfectionism refuses to stare at blank gray music icons in a player.

**CoverSync** was built to solve this cleanly: drop in your MP3 files or OneDrive music folder, let it search across multiple music platforms simultaneously, preview the crisp 1:1 HD artwork side by side, and embed it losslessly into the ID3 tags with one click.

---

## Features

- **Multi-Source HD Cover Search** — Searches across **Spotify**, **NetEase Cloud Music (网易云音乐)**, **QQ Music (QQ音乐)**, **Kugou Music (酷狗音乐)**, **Apple Music / iTunes**, and **MusicBrainz + Cover Art Archive**. Works out of the box without any API keys (Spotify credentials are optional).
- **Smart & Version-Aware Matching** — Automatically cleans messy filenames (`01. Artist - Song [FLAC] (320kbps).mp3`) and distinguishes track versions (`Remix`, `Live`, `DJ`, `Acoustic`, `Instrumental`, `Remastered`) so studio tracks aren't mismatched with remixes.
- **Perceptual Hash (pHash) Visual Fallback** — Computes a 64-bit 2D DCT perceptual hash for existing low-res embedded covers to find the visually closest HD official artwork when text metadata is incomplete.
- **Spotify-Grade 1:1 Artwork Processing** — Built on Apple `ImageIO` & `CoreGraphics` to enforce 1:1 square ratios, automatically trim solid letterbox borders, evaluate vibrancy, and prevent memory leaks during large batch runs.
- **Lossless Atomic ID3v2 Writer** — Pure-Swift ID3v2.3 / v2.4 parser & writer that updates only the `APIC` (Front Cover) frame while preserving all other metadata and audio frames untouched.
- **Native macOS Experience** — Built with Swift 6 & SwiftUI, full dark mode support, drag-and-drop for individual MP3 files or entire folders, candidate cover switcher, and pause/resume batch processing.

---

## Installation

### Option 1: Download Ready-to-Use App (Recommended)

1. Download the latest `CoverSync-v*-macOS.dmg` from [GitHub Releases](../../releases).
2. Open the `.dmg` and drag **CoverSync** into your **Applications** folder.
3. Launch **CoverSync** anytime from **Spotlight (`⌘Space`)**, **Launchpad**, or the **Dock**.

> **Note:** Since CoverSync is an open-source indie app without a paid Apple Developer notarization certificate, macOS may ask for confirmation on first launch. Right-click `CoverSync.app` → **Open**, or run `xattr -cr /Applications/CoverSync.app`.

### Option 2: Build & Install from Source

Requires macOS 14+ and Swift 6 (Xcode or Command Line Tools):

```bash
git clone https://github.com/Phinsin666/CoverSync.git
cd CoverSync
./scripts/build_app.sh --install
```

This compiles the release binary, bundles `CoverSync.app` with its icon, creates a `.dmg` in `dist/`, and installs it directly into `/Applications/CoverSync.app`.

---

## Quick Start

1. **Drag & drop** MP3 files or your music folder (e.g., your OneDrive music folder) onto the CoverSync window — or click **Import (`⌘O`)**.
2. Click **Smart Match (`⌘R`)** to search all enabled music sources concurrently.
3. Inspect the before/after artwork comparison in the right panel (click any alternative candidate to switch covers).
4. Click **Apply All** to embed the HD covers directly into your MP3 ID3 tags.

---

## Tech Stack

- **Language & UI:** Swift 6, SwiftUI (macOS 14+), zero third-party dependencies
- **Audio Tags:** Pure-Swift ID3v2.2 / v2.3 / v2.4 & ID3v1 parser + atomic ID3v2 `APIC` writer
- **Image & Vision:** `ImageIO`, `CoreGraphics`, custom 2D DCT 64-bit Perceptual Hash (pHash)
- **Concurrency:** Swift `TaskGroup` worker pool with cooperative `PauseGate` actor & HTTP 429 rate-limit backoff

---

## License

MIT © 2026 CoverSync Contributors. See [LICENSE](LICENSE) for details.
