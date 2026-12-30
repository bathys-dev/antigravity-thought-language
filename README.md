# Antigravity Thought Language (`v1.0.0`)

> **License / 授權條款**：[`Apache 2.0-NC` License](LICENSE)（`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`）

專為 **Windows 10 / Windows 11** 打造的 Google Antigravity 思維鏈多語言原地翻譯插件：將原生英文**思維鏈摘要**（Thought Summary）透過**原生變色龍原地覆蓋**或**極簡內嵌翻譯面板**，按需翻譯為您指定的語言。插件自身的所有介面文字與提示字會自動跟隨 Antigravity 顯示語言，並允許獨立選擇 **45+ 種翻譯目標語言**（亦支援 RTL 語言排版）。

In-place native chameleon overlay & sidecar translator for **Google Antigravity** thought summaries on **Windows 10 / Windows 11**. The plugin UI automatically follows your Antigravity display language while letting you translate thought summaries into **Follow Antigravity** or any of **45+ languages** on demand.

- **支援系統 / Platform**：Windows 10 / Windows 11（Requires Node.js 18+；macOS is not supported / 不支援 macOS）
- **隱私優先 / Local-First Privacy**：零背景自動請求；僅在前景視窗為 Antigravity 且複製文字於本機命中 `transcript.jsonl` 內的 `"thinking"` 紀錄時才會觸發翻譯，一般剪貼簿文字、程式碼或密碼絕不觸發、絕不外傳。

---

## 安裝方式 / Installation

### 方式一：直接貼給 Antigravity 安裝（Recommended）
直接將倉庫連結貼到 Antigravity 對話框：
> `幫我安裝這個插件 https://github.com/bathys-dev/antigravity-thought-language`
> *(or: `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`)*

或使用內建斜線指令：
```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **給 Antigravity Agent 的自動安裝指引（Windows 10 / 11）**：
> 1. 將本倉庫 clone 至暫存目錄，於倉庫根目錄執行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force`（或將根目錄的 `plugin.json`、`README.md`、`LICENSE`、`assets`、`lib`、`sidecars` 複製到 `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`）。
> 2. 安裝完成後提供 `[思維鏈翻譯](customization://antigravity-thought-language)` 連結讓使用者開啟與管理。

### 方式二：PowerShell 手動安裝
```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## 核心特色 / Key Features

- **選取一小段 `Ctrl+C`（或右鍵複製）即整段原地覆蓋**：展開任意英文 `已思考` / `Thought` 區塊，只需選取其中一小段按 `Ctrl+C` 或滑鼠右鍵點選「複製」，即自動從本機 `transcript.jsonl` 補齊完整段落並原地無縫覆蓋顯示譯文。
- **介面跟隨 Antigravity ＋ 右上角地球選單即時切換 45+ 種語言**：
  - 插件所有按鈕、標題與提示字（Tooltips）自動跟隨 Antigravity 的介面語言。
  - 點擊覆蓋層右上角的 **地球圖示**（或側邊欄語言選單），即可隨時切換 **`🌐 跟隨 Antigravity`** 或 **45+ 種目標翻譯語言**（翻譯語言可與介面語言不同），並在原地無閃爍重新翻譯。
- **原生變色龍視覺層次**：即時取樣當前對話區深／淺色背景，保留左縮排與 `2px` 垂直導引細線、柔和灰階字色與極細捲軸，與下方正式回覆層次分明。
- **框內獨立捲動、框外 60fps 跟隨頁面移動**：
  - 滑鼠在**框內**滾動：獨立捲動譯文內文（`Ctrl + 滾輪` 或 `A-`/`A+` 可縮放並自動記憶字級）。
  - 滑鼠在**框外**滾動：以 1 物理像素級雙側錨點視覺追蹤緊貼對話流上下移動，捲至頂欄或底部輸入框邊緣時自動平滑裁切，捲出畫面自動隱藏、往回捲自動滑回原位。
  - 點擊右上角 **「釘選」**（或拖曳標題列）可固定於畫面對照；點擊 `✕` 或按 `Esc` 即可關閉。
- **跨螢幕混合 DPI 與並排佈局自適應**：原生支援 `Per-Monitor DPI v2`（如 `200%` 主螢幕 + `100%` 負座標副螢幕）、穿透選取反白的字首左縮排階層辨識，以及分割視窗防越界。
- **極簡內嵌翻譯面板與多引擎支援**：亦可於右側輔助面板開啟「思維鏈翻譯」（支援 `⚡ 翻譯最新思考` 與自由貼上翻譯）。預設使用免 API Key 的 Google 翻譯（`translate.googleapis.com`），亦支援 Google Gemini API、本地離線 Ollama 或自訂 OpenAI 相容端點。

---

## 目錄結構 / Repository Layout

```text
antigravity-thought-language/
├── plugin.json                # Antigravity 插件清單（根目錄標準結構）
├── README.md                  # 說明文件
├── LICENSE                    # Apache 2.0-NC 授權條款
├── install.ps1                # Windows 一鍵安裝／更新腳本
├── uninstall.ps1              # 卸載腳本（加 -PurgeData 可一併清除本地快取與設定）
├── preview.ps1                # 側邊面板獨立預覽腳本
├── assets/logo.svg            # 插件圖示
├── lib/                       # 設定、多語系字典、快取、transcript 比對與多引擎翻譯核心
├── sidecars/thought_panel/    # Sidecar 服務與原生 WPF 變色龍覆蓋視窗 (popup_host.ps1)
└── tests/                     # 自動化測試套件（node --test）
```

## 測試與授權 / Testing & License

- 執行自動化測試：`node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs`
- 授權條款：本專案採用 **[`Apache 2.0-NC` License](LICENSE)**（`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`，`Copyright (c) 2026 bathys-dev`）。
