# Antigravity Thought Language (`v1.1.0`)

[English](../README.md) | [繁體中文](README.zh-TW.md) | [简体中文](README.zh-CN.md) | **日本語** | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Português (BR)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md)

> **ライセンス**：[`Apache 2.0-NC` License](../LICENSE)（`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`）

**Windows 10 / Windows 11** 専用の **Google Antigravity** 思考チェーン多言語インプレース翻訳プラグイン（プラグイン表示名：**Thought Language**）です。英語の**思考サマリー**（Thought Summary）を、**ネイティブ・カメレオン・オーバーレイ**または**ミニマル埋め込みサイドカー翻訳パネル**で、必要なときだけ指定の言語へ翻訳します。実行時の UI ラベルやツールチップは Antigravity の表示言語に自動追従し、翻訳先として **45 以上の言語**（RTL 右横書きレイアウト対応）を個別に選択できます。

- **対応 OS**：Windows 10 / Windows 11（Node.js 18 以上が必要・**macOS は非対応**）
- **ローカル優先プライバシー（Local-First Privacy）**：バックグラウンドの自動通信はゼロ。Antigravity が最前面ウィンドウであり、コピーした文字列がローカルの `transcript.jsonl` 内の `"thinking"` レコードとメモリ上で一致した場合のみ翻訳を実行します。通常のクリップボード文字列、ソースコード、パスワードや秘密鍵でポップアップが開いたり外部へ送信されたりすることは一切ありません。

---

## インストール方法

### 方法 1：Antigravity のチャットに貼り付けてインストール（推奨）

以下のプロンプトを Antigravity のチャット欄にそのまま貼り付けてください：

> `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`

または組み込みのスラッシュコマンドを実行します：

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **Antigravity エージェント向け自動インストール手順（Windows 10 / 11）**：
> 1. 本リポジトリを一時フォルダへ clone し、ルートディレクトリで `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force` を実行してください（または `plugin.json`, `README.md`, `LICENSE`, `docs`, `assets`, `lib`, `sidecars` を `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\` にコピー）。
> 2. インストール完了後、ユーザーがプラグインを開いて管理できるよう `[Thought Language](customization://antigravity-thought-language)` リンクを提示してください。

### 方法 2：PowerShell で手動インストール

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## 主な特徴

- **`<60ms` 高速カメレオン・プリ表示 ＆ ローカル照合**：
  - 展開された英語の `思考済み` / `Thought` ブロック内の短いフレーズ（`10 文字以上`）を選択して `Ctrl+C`（または右クリック「コピー」）を押すだけ。視覚的思考ブロック判定により `<60ms` でダーク／ライト背景色をサンプリングしてその場にオーバーレイを表示し、最大 24 個の並行会話および `/swarm` サブエージェントの `transcript.jsonl` をローカル照合します（切り詰められた長文思考も `transcript_full.jsonl` 末尾から O(1) で自動復元）。
  - **すっきりしたヘッダーと一時診断ピル**：通常の翻訳完了時はステータスピルを自動で非表示にし、ネイティブで邪魔にならない外観を維持します。照合中／翻訳中、思考がまだストリーミング出力中の場合（`⏳ 思考ログ書込中` — 通信ゼロのまま自動でフェードアウト）、またはカスタム API のフォールバック／接続失敗時のみ診断ピルを表示します。
- **標準オンの左端オーロラ・アクセントライン ＋ `0%–100%` X-Ray 透視比較スライダー（`↔`）**：
  - 初期表示では左端に繊細な Gemini オーロラグラデーションラインと `↔` ハンドル（`0%` 位置）が表示され、翻訳済みの思考ブロックと下のモデル回答本文を一目で区別できます。
  - `↔` ハンドルを `0%` から `100%` まで（左右端に文字残りのない完全ワイプ）ドラッグすると、本物の透明ガラス越しに**真下の英語原文をリアルタイムで透視比較**できます。`↔` のダブルクリックで `0%` と `38%` を素早く切り替えられ、水平クリップされない右上フローティングツールバーの **`原文`** ボタンでスライダーの表示／非表示を切り替えられます（画面に固定して元の位置から移動した場合は、左側に保存済み英語原文アンダーレイを自動描画）。
- **Antigravity の表示言語に自動追従 ＋ 右上の地球アイコン（`🌐`）で 45+ 言語へ即時切替**：
  - オーバーレイとサイドカーの全ボタン・見出し・ツールチップは Antigravity の表示言語（日本語、英語、繁体字／簡体字中国語、韓国語、スペイン語、フランス語、ドイツ語、ポルトガル語、ロシア語など 15 ロケール）に自動追従します。
  - 右上の **地球アイコン（`🌐`）** から **`🌐 Antigravity に従う`** または **45 以上の翻訳先言語**（アラビア語・ヘブライ語・ペルシア語・ウルドゥー語などの RTL 対応）へちらつきなしでその場再翻訳できます。
- **Native VSync (144Hz / 165Hz / 240Hz+) 外側チャット ＆ Level-2 ネストされたサブスクローラー追従 ＋ マルチモニター混合 DPI**：
  - **オーバーレイ内でホイール回転**：翻訳本文を個別にスクロール（`Ctrl + ホイール` または `A-` / `A+` で文字サイズを無段階調整・自動保存）。
  - **オーバーレイ外でホイール回転**：専用コンパイル済み C# `DwmFlush()` ハードウェア VSync スレッド（`120Hz / 144Hz / 165Hz / 240Hz+`）と 6 同心アンカー（Micro / Near / Far ＋ モーション優先曖昧さ解消）により、**外側のメインチャット**でもツールグループ展開内（`Explored files...`）の **Level-2 サブスクローラー**でも 1 物理ピクセル精度で追従し、上部バー・サブスクローラー上下端・下部入力欄で滑らかにクリッピングします。
  - **`固定`** ボタン（またはヘッダードラッグ）で画面固定、`Esc` または `✕` で閉じる操作に対応。**`Per-Monitor DPI v2`** により混合 DPI マルチモニター環境（負座標のサブモニター含む）へネイティブ対応します。
- **ミニマル埋め込み翻訳パネル ＆ マルチエンジン対応**：
  - Antigravity 右補助ペインの `+` から **Thought Language** を開くと、ワンクリック **`⚡ 最新の思考を翻訳`** や自由テキスト貼り付け翻訳（`Ctrl + Enter`）を利用できます。
  - デフォルトは API キー不要の **Google 翻訳**（`translate.googleapis.com`）。さらに **Google Gemini API**、**100% オフラインのローカル Ollama**、**OpenAI 互換エンドポイント**（LM Studio など）およびエラー時の自動フォールバックに対応しています。

---

## ディレクトリ構成

```text
antigravity-thought-language/
├── plugin.json                # Antigravity プラグインマニフェスト（英語ストアメタデータ）
├── README.md                  # 英語メインドキュメント (English)
├── docs/                      # 多言語ドキュメント (zh-TW, zh-CN, ja, ko, es, fr, pt-BR, ru, ar)
├── LICENSE                    # Apache 2.0-NC ライセンス
├── install.ps1                # Windows 10/11 ワンステップインストーラー／アップデーター
├── uninstall.ps1              # アンインストーラー（-PurgeData でローカルキャッシュ・設定も削除）
├── preview.ps1                # サイドカー単体ローカルプレビュースクリプト
├── assets/logo.svg            # プラグインアイコン
├── lib/                       # 設定、多言語辞書、キャッシュ、transcript 照合、翻訳エンジン
├── sidecars/thought_panel/    # Sidecar サービス ＆ ネイティブ WPF オーバーレイ (popup_host.ps1)
└── tests/                     # 自動テストスイート（node --test）
```

## テストとライセンス

- 自動テストの実行：
  ```powershell
  node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
  ```
- ライセンス：本プロジェクトは **[`Apache 2.0-NC` License](../LICENSE)**（`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`, `Copyright (c) 2026 bathys-dev`）の下で提供されています。
