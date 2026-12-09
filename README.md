# Q3 Code

A lightweight, native macOS SwiftUI client for local coding agents (built for **Qwen4** via **Pi** RPC & Splash), inspired by [T3 Code](https://github.com/pingdotgg/t3code).

> **Attribution:** Q3 Code is a fork of [pingdotgg/t3code](https://github.com/pingdotgg/t3code) (MIT License, Copyright © 2026 T3 Tools Inc.), reimplemented from scratch in native SwiftUI & AppKit for minimal memory footprint (~50 MB RAM) and 120Hz fluidity on Apple Silicon while intentionally omitting cloud/multi-user features not needed for local inference.

## Features

- **Native macOS performance**: Pure SwiftUI + AppKit (`@Observable`, zero Electron/WebView overhead, ~50 MB physical footprint, coalesced streaming, instant cached thread switching).
- **T3-style workflow**:
  - **New Thread Project Picker (`⌘N`)** with colored project badges, `⌘1`–`⌘9` quick jump, `⌥⌘N` (*No project*), and inline **Create new project folder** (`⇧⌘N`) directly on your Mac.
  - **Command Palette (`⌘K`)** for projects, recent threads, and quick actions.
  - **Model & Reasoning Picker** with local model switching (Qwen4 35B-A3B / sandbox VM abliterated mode), reasoning effort (`Off` → `Max`), context length (`32K` / `64K` / `128K`), and Vision toggle.
  - **Native `NSTextView` Composer** with `/` slash commands, drag-and-drop files/images, and direct `⌘V` screenshot pasting.
  - **Cached Native Markdown Renderer** with syntax-highlighted code blocks, copy buttons, tables, lists, and collapsible tool execution & thinking steps.
  - **Live Telemetry Card (`⌘I`)** showing live tok/s, speculative decoding acceptance rate, context usage, CPU, Memory, and Disk.
  - **Optional Remote CDP Browser Panel (`⇧⌘B`)** over `127.0.0.1:9333`.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘N` | New thread (Projects picker) |
| `⌥⌘N` | New thread (No project) |
| `⇧⌘N` | Create new project folder |
| `⌘K` | Command Palette |
| `⌘F` | Search threads |
| `⌘B` | Toggle sidebar |
| `⌘I` | Toggle telemetry info card |
| `⇧⌘B` | Toggle remote CDP browser panel |
| `⇧⌘1` / `⇧⌘2` | Switch between Qwen4 & Qwen4 abliterated (VM) |

## Requirements

- macOS 14+ (Apple Silicon recommended) with Xcode Command Line Tools (`swiftc`)
- [`pi`](https://github.com/mariozechner/pi-coding-agent) available in `PATH` (`pi --mode rpc`)
- Optional local Splash / OpenAI-compatible server on `127.0.0.1:8002`

## Build & Install

```bash
./build.sh
```

Compiles `Sources/*.swift` with `-O`, bundles `~/Applications/Q3 Code.app`, ad-hoc signs it, and launches it.

## License

MIT — see [LICENSE](LICENSE). Built with inspiration and design credit to [T3 Code](https://github.com/pingdotgg/t3code) by T3 Tools Inc.
