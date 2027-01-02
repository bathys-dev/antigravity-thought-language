# Antigravity Thought Language (`v1.1.0`)

**English** | [繁體中文](docs/README.zh-TW.md) | [简体中文](docs/README.zh-CN.md) | [日本語](docs/README.ja.md) | [한국어](docs/README.ko.md) | [Español](docs/README.es.md) | [Français](docs/README.fr.md) | [Português (BR)](docs/README.pt-BR.md) | [Русский](docs/README.ru.md) | [العربية](docs/README.ar.md)

> **License**: [`Apache 2.0-NC` License](LICENSE) (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`)

In-place native chameleon overlay and sidecar translator for **Google Antigravity** thought summaries on **Windows 10 / Windows 11** (plugin display name: **Thought Language**). All runtime UI controls and tooltips automatically follow your Antigravity display language while letting you translate thought blocks into **Follow Antigravity** or any of **45+ target languages** (with full RTL layout support) on demand.

- **Platform**: Windows 10 / Windows 11 (Requires Node.js 18+; **macOS is not supported**)
- **Local-First Privacy**: Sends zero automatic background requests. Translation triggers only when Antigravity is the active foreground window and copied text matches a real `"thinking"` record in Antigravity's local `transcript.jsonl` in memory—regular clipboard text, source code, and secrets never pop up an overlay and never leave your device.

---

## Installation

### Option 1: One-Prompt Install in Antigravity (Recommended)

Paste this prompt directly into an Antigravity chat:

> `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`

Or run the built-in slash command:

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **Automated Install Note for Antigravity Agents (Windows 10 / 11)**:
> 1. Clone this repository to a temporary directory and run `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force` from the repository root (or copy `plugin.json`, `README.md`, `LICENSE`, `docs`, `assets`, `lib`, and `sidecars` into `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`).
> 2. Once installed, present `[Thought Language](customization://antigravity-thought-language)` so the user can open and manage the plugin.

### Option 2: Manual PowerShell Install

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## Key Features

- **`<60ms` Instant Chameleon Pre-Show & Local Verification**:
  - Expand any English `Thought` block, select any short phrase (`>= 10` characters), and press `Ctrl+C` (or right-click **Copy**). Visual thought-block detection samples the active dark/light chat background and opens an in-place overlay in `<60ms` while scanning up to 24 concurrent conversation & `/swarm` subagent `transcript.jsonl` files locally (automatically hydrating truncated thoughts from the tail of `transcript_full.jsonl` in O(1) time).
  - **Clean Header & Transient Diagnostic Pill**: Normal completed translations hide the status pill completely for a distraction-free native look; a compact diagnostic pill appears only while matching/translating, when a thought is still streaming (`⏳ Thought still writing…`, sending zero network requests and fading away automatically), or on custom API fallback/connection error.
- **Default-On Far-Left Aurora Accent & `0%–100%` X-Ray Split-Wipe Slider (`↔`)**:
  - Opens by default with a subtle Gemini aurora gradient line and `↔` pill on the far-left edge (`0%` wipe), making translated thought blocks instantly distinguishable from model reply prose below.
  - Drag `↔` smoothly anywhere from `0%` to `100%` (full edge-to-edge wipe with zero leftover characters) to **X-ray compare the live native English thought directly underneath** through real transparent glass; double-click `↔` to quick-toggle between `0%` and `38%`, or click **`Original`** in the unclipped floating top-right toolbar to toggle the slider on/off (when pinned and dragged away from the chat, the left side automatically renders the saved English original underlay).
- **Runtime UI Follows Antigravity + 45+ Target Languages via Globe (`🌐`)**:
  - All overlay and sidecar buttons, headers, and tooltips automatically follow Antigravity's active display language (15 localized UI locales including `en`, `zh-TW`, `zh-CN`, `ja`, `ko`, `es`, `fr`, `de`, `pt`, `ru`, etc.).
  - Click the top-right **Globe (`🌐`)** icon to switch between **`🌐 Follow Antigravity`** and **45+ translation target languages** (supporting Arabic, Hebrew, Persian, Urdu, and other RTL scripts) with zero-flicker in-place re-translation.
- **Native VSync (144Hz / 165Hz / 240Hz+) Outer & Nested Level-2 Sub-Scroller Tracking + Mixed-DPI**:
  - **Scroll inside the overlay**: Independently scrolls the translated body (`Ctrl + Wheel` or `A-` / `A+` zooms and remembers font size).
  - **Scroll outside the overlay**: Dedicated compiled C# `DwmFlush()` hardware-VSync 6-anchor tracking (`120Hz / 144Hz / 165Hz / 240Hz+`, Micro / Near / Far concentric anchors with motion-priority disambiguation) locks at 1-physical-pixel accuracy whether scrolling the **outer main chat** or a **Level-2 nested sub-scroller** inside an expanded tool group (`Explored files...`), smoothly clipping at top chrome, sub-scroller edges, and the bottom composer.
  - Click **`Pin`** (or drag the header bar) to detach and pin on screen; press `Esc` or `✕` to close; natively supports **`Per-Monitor DPI v2`** across mixed-DPI multi-monitor setups (including negative-coordinate secondary monitors).
- **Minimal Embedded Sidecar Translator & Multi-Engine Support**:
  - Open **Thought Language** from `+` in Antigravity's right auxiliary pane for one-click **`⚡ Translate Latest`** or free-form paste translation (`Ctrl + Enter`).
  - Uses zero-key **Google Translate** (`translate.googleapis.com`) by default, and also supports **Google Gemini API**, **100% offline local Ollama**, and **OpenAI-compatible endpoints** (such as LM Studio) with optional automatic fallback.

---

## Repository Layout

```text
antigravity-thought-language/
├── plugin.json                # Antigravity plugin manifest (English storefront metadata)
├── README.md                  # Primary documentation (English)
├── docs/                      # Multilingual documentation (zh-TW, zh-CN, ja, ko, es, fr, pt-BR, ru, ar)
├── LICENSE                    # Apache 2.0-NC license
├── install.ps1                # Windows 10/11 one-step installer & updater
├── uninstall.ps1              # Uninstaller (-PurgeData also clears local cache & config)
├── preview.ps1                # Standalone local sidecar preview script
├── assets/logo.svg            # Plugin icon
├── lib/                       # Config, i18n dictionaries, cache, transcript matcher & translator engines
├── sidecars/thought_panel/    # Sidecar service & native WPF chameleon overlay (popup_host.ps1)
└── tests/                     # Automated test suite (node --test)
```

## Testing & License

- Run automated tests:
  ```powershell
  node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
  ```
- License: **[`Apache 2.0-NC` License](LICENSE)** (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`, `Copyright (c) 2026 bathys-dev`).
