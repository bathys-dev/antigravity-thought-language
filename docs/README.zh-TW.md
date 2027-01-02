# Antigravity Thought Language (`v1.1.0`)

[English](../README.md) | **繁體中文** | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Português (BR)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md)

> **授權條款**：[`Apache 2.0-NC` License](../LICENSE)（`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`）

專為 **Windows 10 / Windows 11** 打造的 **Google Antigravity** 思維鏈多語言原地翻譯外掛（外掛清單顯示名稱：**Thought Language**）：將原生英文**思維鏈摘要**（Thought Summary）透過**原生變色龍原地覆蓋**或**極簡內嵌翻譯面板**，按需翻譯為您指定的語言。外掛執行期的所有介面文字與提示字會自動跟隨 Antigravity 顯示語言，並允許獨立選擇 **45+ 種翻譯目標語言**（完整支援 RTL 由右至左語言排版）。

- **支援系統**：Windows 10 / Windows 11（需安裝 Node.js 18+；**不支援 macOS**）
- **本機隱私優先（Local-First Privacy）**：零背景自動請求；僅在前景視窗為 Antigravity 且複製文字於本機記憶體內命中 `transcript.jsonl` 的 `"thinking"` 紀錄時才會觸發翻譯，一般剪貼簿文字、程式碼或密碼絕不彈窗、絕不外傳。

---

## 安裝方式

### 方式一：直接貼給 Antigravity 安裝（推薦）

直接將以下指令貼到 Antigravity 對話框：

> `幫我安裝這個插件 https://github.com/bathys-dev/antigravity-thought-language`
> *(或英文：`Install this plugin https://github.com/bathys-dev/antigravity-thought-language`)*

或使用內建斜線指令：

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **給 Antigravity Agent 的自動安裝指引（Windows 10 / 11）**：
> 1. 將本倉庫 clone 至暫存目錄，於倉庫根目錄執行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force`（或將根目錄的 `plugin.json`、`README.md`、`LICENSE`、`docs`、`assets`、`lib`、`sidecars` 複製到 `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`）。
> 2. 安裝完成後提供 `[Thought Language](customization://antigravity-thought-language)` 連結讓使用者開啟與管理。

### 方式二：PowerShell 手動安裝

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## 核心特色

- **`<60ms` 極速變色龍原地預顯與本機驗證**：
  - 展開任意英文 `已思考` / `Thought` 區塊，只需選取其中一小段（`>= 10` 字元）按 `Ctrl+C` 或滑鼠右鍵點選「複製」，視覺思維鏈辨識即在 `<60ms` 內取樣當前深／淺色背景原地預顯，同時於本機快速檢索最多 24 個並行對話與 `/swarm` 子代理 `transcript.jsonl`（針對截斷長文自動以 O(1) 尾部讀取 `transcript_full.jsonl` 補齊完整段落）。
  - **極簡乾淨標題列與暫態診斷膠囊**：正常翻譯完成後自動隱藏狀態膠囊，保持原生無干擾視覺；僅在比對／翻譯中、思維鏈尚在串流寫入（`⏳ 思維鏈尚在寫入中`，零網路請求並自動淡出關閉），或自訂 API 降級／連線失敗時顯示診斷膠囊。
- **預設極左極光指示線 ＋ `0%–100%` X-Ray 透視分屏對照拉桿（`↔`）**：
  - 覆蓋層預設於左緣顯示細緻的 Gemini 極光漸層線與 `↔` 圓鈕（`0%` 擦除位置），一眼區分已翻譯思維鏈與下方模型正式回覆。
  - 隨時向右拖曳 `↔` 圓鈕（支援 `0%` 至 `100%` 全幅無殘留擦除）即可透過真實透明玻璃**直接透視對照底下原生英文原文**；雙擊 `↔` 可於 `0%` 與 `38%` 快速切換，點擊獨立懸浮不裁切工具列的 **`原文`** 按鈕則可隨時開關分屏拉桿（釘選並拖離原位時，左半部會自動切換顯示已保存的英文原文底層）。
- **執行期介面跟隨 Antigravity ＋ 右上角地球（`🌐`）即時切換 45+ 種目標語言**：
  - 覆蓋層與側邊面板的所有按鈕、標題與提示字（Tooltips）自動跟隨 Antigravity 當前介面語言（支援繁中、簡中、英、日、韓、西、法、德、葡、俄等 15 種介面語系）。
  - 點擊右上角 **地球圖示（`🌐`）** 即可隨時切換 **`🌐 跟隨 Antigravity`** 或 **45+ 種翻譯目標語言**（支援阿拉伯文、希伯來文、波斯文、烏都文等 RTL 排版），並於原地無閃爍重新翻譯。
- **Native VSync (144Hz / 165Hz / 240Hz+) 外層與巢狀子捲軸雙層跟隨 ＋ 跨螢幕混合 DPI**：
  - **滑鼠在框內滾動**：獨立捲動譯文內文（`Ctrl + 滾輪` 或 `A-` / `A+` 可無段縮放並自動記憶字級）。
  - **滑鼠在框外滾動**：以專屬編譯 C# `DwmFlush()` 硬體 VSync 執行緒（`120Hz / 144Hz / 165Hz / 240Hz+`）搭配 6 同心錨點（Micro / Near / Far 動態優先消歧）達成 1 物理像素級緊貼追蹤，無論捲動**外層主對話**或展開工具群組（`Explored files...`）內的 **Level-2 巢狀子捲軸**皆能即時跟隨，並於頂欄、子捲軸上下緣與底部輸入框自動平滑裁切。
  - 點擊 **「釘選」**（或拖曳標題列）可固定於畫面對照；按 `Esc` 或 `✕` 即可關閉；原生支援 **`Per-Monitor DPI v2`** 跨螢幕混合縮放（含負座標副螢幕）。
- **極簡內嵌翻譯面板與多引擎切換**：
  - 於 Antigravity 右側輔助面板按 `+` 開啟 **Thought Language**，支援一鍵 **`⚡ 翻譯最新思考`** 與自由貼上翻譯（`Ctrl + Enter`）。
  - 預設使用免 API Key 的 **Google 翻譯**（`translate.googleapis.com`），亦支援 **Google Gemini API**、**100% 離線本地 Ollama**，以及 **OpenAI 相容端點**（如 LM Studio），並提供失敗自動降級備援。

---

## 目錄結構

```text
antigravity-thought-language/
├── plugin.json                # Antigravity 外掛清單（國際化英文商城資訊）
├── README.md                  # 英文主說明文件 (English)
├── docs/                      # 多國語言說明文件 (zh-TW, zh-CN, ja, ko, es, fr, pt-BR, ru, ar)
├── LICENSE                    # Apache 2.0-NC 授權條款
├── install.ps1                # Windows 10/11 一鍵安裝／更新腳本
├── uninstall.ps1              # 卸載腳本（加 -PurgeData 可一併清除本機快取與設定）
├── preview.ps1                # 側邊面板本機獨立預覽腳本
├── assets/logo.svg            # 外掛圖示
├── lib/                       # 設定、多語系字典、快取、transcript 比對與多引擎翻譯核心
├── sidecars/thought_panel/    # Sidecar 服務與原生 WPF 變色龍覆蓋視窗 (popup_host.ps1)
└── tests/                     # 自動化測試套件（node --test）
```

## 測試與授權

- 執行自動化測試：
  ```powershell
  node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
  ```
- 授權條款：本專案採用 **[`Apache 2.0-NC` License](../LICENSE)**（`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`，`Copyright (c) 2026 bathys-dev`）。
