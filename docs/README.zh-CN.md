# Antigravity Thought Language (`v1.1.0`)

[English](../README.md) | [繁體中文](README.zh-TW.md) | **简体中文** | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Português (BR)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md)

> **授权条款**：[`Apache 2.0-NC` License](../LICENSE)（`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`）

专为 **Windows 10 / Windows 11** 打造的 **Google Antigravity** 思维链多语言原地翻译插件（插件清单显示名称：**Thought Language**）：将原生英文**思维链摘要**（Thought Summary）通过**原生变色龙原地覆盖**或**极简内嵌翻译面板**，按需翻译为您指定的语言。插件运行时的所有界面文字与提示词会自动跟随 Antigravity 显示语言，并允许独立选择 **45+ 种翻译目标语言**（完整支持 RTL 从右至左语言排版）。

- **支持系统**：Windows 10 / Windows 11（需安装 Node.js 18+；**不支持 macOS**）
- **本机隐私优先（Local-First Privacy）**：零后台自动请求；仅在前台窗口为 Antigravity 且复制文本在本机内存中命中 `transcript.jsonl` 的 `"thinking"` 记录时才会触发翻译，普通剪贴板文本、代码或密码绝不弹窗、绝不外传。

---

## 安装方式

### 方式一：直接发给 Antigravity 安装（推荐）

直接将以下指令粘贴到 Antigravity 对话框：

> `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`
> *(或中文：`帮我安装这个插件 https://github.com/bathys-dev/antigravity-thought-language`)*

或使用内置斜杠指令：

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **给 Antigravity Agent 的自动安装指引（Windows 10 / 11）**：
> 1. 将本仓库 clone 至临时目录，在仓库根目录执行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force`（或将根目录的 `plugin.json`、`README.md`、`LICENSE`、`docs`、`assets`、`lib`、`sidecars` 复制到 `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`）。
> 2. 安装完成后提供 `[Thought Language](customization://antigravity-thought-language)` 链接供用户打开与管理。

### 方式二：PowerShell 手动安装

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## 核心特色

- **`<60ms` 极速变色龙原地预显与本机验证**：
  - 展开任意英文 `已思考` / `Thought` 区块，只需选中其中一小段（`>= 10` 字符）按 `Ctrl+C` 或鼠标右键点击“复制”，视觉思维链识别即在 `<60ms` 内采样当前深／浅色背景原地预显，同时在本机快速检索最多 24 个并行对话与 `/swarm` 子代理 `transcript.jsonl`（针对截断长文自动以 O(1) 尾部读取 `transcript_full.jsonl` 补齐完整段落）。
  - **极简干净标题栏与暂态诊断胶囊**：正常翻译完成后自动隐藏状态胶囊，保持原生无干扰视觉；仅在比对／翻译中、思维链尚在流式写入（`⏳ 思维链尚在写入中`，零网络请求并自动淡出关闭），或自定义 API 降级／连接失败时显示诊断胶囊。
- **默认极左极光指示线 ＋ `0%–100%` X-Ray 透视分屏对照拉杆（`↔`）**：
  - 覆盖层默认在左缘显示细腻的 Gemini 极光渐变线与 `↔` 圆钮（`0%` 擦除位置），一眼区分已翻译思维链与下方模型正式回复。
  - 随时向右拖拽 `↔` 圆钮（支持 `0%` 至 `100%` 全幅无残留擦除）即可透过真实透明玻璃**直接透视对照底下原生英文原文**；双击 `↔` 可在 `0%` 与 `38%` 间快速切换，点击独立悬浮不裁切工具栏的 **`原文`** 按钮则可随时开关分屏拉杆（钉选并拖离原位时，左半部会自动切换显示已保存的英文原文底层）。
- **运行时界面跟随 Antigravity ＋ 右上角地球（`🌐`）即时切换 45+ 种目标语言**：
  - 覆盖层与侧边面板的所有按钮、标题与提示词（Tooltips）自动跟随 Antigravity 当前界面语言（支持简中、繁中、英、日、韩、西、法、德、葡、俄等 15 种界面语系）。
  - 点击右上角 **地球图标（`🌐`）** 即可随时切换 **`🌐 跟随 Antigravity`** 或 **45+ 种翻译目标语言**（支持阿拉伯语、希伯来语、波斯语、乌尔都语等 RTL 排版），并在原地无闪烁重新翻译。
- **Native VSync (144Hz / 165Hz / 240Hz+) 外层与嵌套子滚动条双层跟随 ＋ 跨屏幕混合 DPI**：
  - **鼠标在框内滚动**：独立滚动译文正文（`Ctrl + 滚轮` 或 `A-` / `A+` 可无级缩放并自动记忆字号）。
  - **鼠标在框外滚动**：以专属编译 C# `DwmFlush()` 硬件 VSync 线程（`120Hz / 144Hz / 165Hz / 240Hz+`）搭配 6 同心锚点（Micro / Near / Far 动态优先消歧）达成 1 物理像素级紧贴追踪，无论滚动**外层主对话**或展开工具组（`Explored files...`）内的 **Level-2 嵌套子滚动条**皆能即时跟随，并在顶栏、子滚动条上下缘与底部输入框自动平滑裁切。
  - 点击 **“钉选”**（或拖拽标题栏）可固定于屏幕对照；按 `Esc` 或 `✕` 即可关闭；原生支持 **`Per-Monitor DPI v2`** 跨屏幕混合缩放（含负坐标副屏幕）。
- **极简内嵌翻译面板与多引擎切换**：
  - 在 Antigravity 右侧辅助面板按 `+` 打开 **Thought Language**，支持一键 **`⚡ 翻译最新思考`** 与自由粘贴翻译（`Ctrl + Enter`）。
  - 默认使用免 API Key 的 **Google 翻译**（`translate.googleapis.com`），亦支持 **Google Gemini API**、**100% 离线本地 Ollama**，以及 **OpenAI 兼容端点**（如 LM Studio），并提供失败自动降级备援。

---

## 目录结构

```text
antigravity-thought-language/
├── plugin.json                # Antigravity 插件清单（国际化英文商城信息）
├── README.md                  # 英文主说明文档 (English)
├── docs/                      # 多语言说明文档 (zh-TW, zh-CN, ja, ko, es, fr, pt-BR, ru, ar)
├── LICENSE                    # Apache 2.0-NC 授权条款
├── install.ps1                # Windows 10/11 一键安装／更新脚本
├── uninstall.ps1              # 卸载脚本（加 -PurgeData 可一并清除本机缓存与设置）
├── preview.ps1                # 侧边面板本机独立预览脚本
├── assets/logo.svg            # 插件图标
├── lib/                       # 设置、多语系字典、缓存、transcript 比对与多引擎翻译核心
├── sidecars/thought_panel/    # Sidecar 服务与原生 WPF 变色龙覆盖窗口 (popup_host.ps1)
└── tests/                     # 自动化测试套件（node --test）
```

## 测试与授权

- 运行自动化测试：
  ```powershell
  node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
  ```
- 授权条款：本项目采用 **[`Apache 2.0-NC` License](../LICENSE)**（`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`，`Copyright (c) 2026 bathys-dev`）。
