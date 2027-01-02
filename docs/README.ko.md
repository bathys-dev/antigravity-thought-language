# Antigravity Thought Language (`v1.1.0`)

[English](../README.md) | [繁體中文](README.zh-TW.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | **한국어** | [Español](README.es.md) | [Français](README.fr.md) | [Português (BR)](README.pt-BR.md) | [Русский](README.ru.md) | [العربية](README.ar.md)

> **라이선스**: [`Apache 2.0-NC` License](../LICENSE) (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`)

**Windows 10 / Windows 11** 전용으로 제작된 **Google Antigravity** 사고 체인 다국어 인플레이스 번역 플러그인(플러그인 표시 이름: **Thought Language**)입니다. 영어 **사고 요약**(Thought Summary)을 **네이티브 카멜레온 오버레이** 또는 **미니멀 내장 사이드카 번역 패널**을 통해 원하는 언어로 즉시 번역합니다. 실행 중 모든 UI 버튼과 툴팁은 Antigravity 표시 언어를 자동으로 따르며, **45개 이상의 번역 대상 언어**(RTL 오른쪽에서 왼쪽 레이아웃 완벽 지원)를 개별적으로 선택할 수 있습니다.

- **지원 플랫폼**: Windows 10 / Windows 11 (Node.js 18+ 필요; **macOS 미지원**)
- **로컬 우선 프라이버시(Local-First Privacy)**: 백그라운드 자동 요청 제로. 활성 전면 창이 Antigravity이고 복사한 텍스트가 로컬 `transcript.jsonl`의 `"thinking"` 기록과 메모리 내에서 일치할 때만 번역이 실행되며, 일반 클립보드 텍스트·소스 코드·비밀번호는 절대 팝업을 띄우거나 외부로 전송되지 않습니다.

---

## 설치 방법

### 방법 1: Antigravity 채팅에 붙여넣어 설치 (권장)

아래 프롬프트를 Antigravity 대화창에 그대로 붙여넣으세요:

> `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`

또는 내장 슬래시 명령어를 실행합니다:

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

> **Antigravity 에이전트용 자동 설치 안내 (Windows 10 / 11)**:
> 1. 이 저장소를 임시 디렉터리에 clone한 뒤 저장소 루트에서 `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force`를 실행하세요(또는 `plugin.json`, `README.md`, `LICENSE`, `docs`, `assets`, `lib`, `sidecars`를 `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`에 복사).
> 2. 설치 완료 후 사용자가 플러그인을 열고 관리할 수 있도록 `[Thought Language](customization://antigravity-thought-language)` 링크를 안내하세요.

### 방법 2: PowerShell 수동 설치

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

---

## 핵심 기능

- **`<60ms` 초고속 카멜레온 프리쇼 및 로컬 검증**:
  - 펼쳐진 영어 `생각함` / `Thought` 블록 안에서 짧은 구절(`10자 이상`)을 선택해 `Ctrl+C`(또는 우클릭 **복사**)를 누르면, 시각적 사고 블록 감지가 `<60ms` 내에 현재 다크/라이트 배경색을 샘플링하여 제자리에 오버레이를 띄우고 최대 24개의 동시 대화 및 `/swarm` 서브에이전트 `transcript.jsonl`을 로컬에서 빠르게 대조합니다(잘린 긴 사고 텍스트도 `transcript_full.jsonl` 끝부분에서 O(1)로 자동 복원).
  - **깔끔한 헤더와 일시적 진단 필 배지**: 정상 번역이 완료되면 상태 배지를 자동으로 숨겨 네이티브하고 정돈된 화면을 유지하며, 대조/번역 중이거나 사고 블록이 아직 스트리밍 기록 중일 때(`⏳ 사고 기록 작성 중`, 네트워크 요청 없이 자동으로 사라짐), 또는 사용자 지정 API 폴백/연결 오류 시에만 진단 배지를 표시합니다.
- **기본 활성 좌측 오로라 강조선 ＋ `0%–100%` X-Ray 투시 비교 슬라이더 (`↔`)**:
  - 오버레이가 열릴 때 기본적으로 왼쪽 가장자리에 섬세한 Gemini 오로라 그라데이션 라인과 `↔` 핸들(`0%` 위치)이 표시되어 번역된 사고 블록과 아래 모델 응답 본문을 한눈에 구분해 줍니다.
  - `↔` 핸들을 `0%`부터 `100%`까지(양쪽 끝 잔여 글자 없이 전체 폭 와이프) 부드럽게 드래그하면 실제 투명 유리를 통해 **바로 아래 원본 영어 텍스트를 실시간으로 투시 비교**할 수 있습니다. `↔` 더블클릭으로 `0%`와 `38%` 사이를 빠르게 전환하고, 잘리지 않는 우측 상단 플로팅 툴바의 **`원문`** 버튼으로 슬라이더를 켜고 끌 수 있습니다(화면에 고정한 뒤 다른 위치로 옮기면 왼쪽 영역에 저장된 영어 원문 언더레이가 자동 표시됨).
- **Antigravity 표시 언어 자동 추적 ＋ 우측 상단 지구본(`🌐`)으로 45+ 언어 즉시 전환**:
  - 오버레이와 사이드카의 모든 버튼, 제목, 툴팁은 Antigravity의 현재 UI 언어(한국어, 영어, 번체/간체 중국어, 일본어, 스페인어, 프랑스어, 독일어, 포르투갈어, 러시아어 등 15개 UI 로케일)를 자동으로 따릅니다.
  - 우측 상단 **지구본 아이콘(`🌐`)**을 클릭해 **`🌐 Antigravity 언어 따르기`** 또는 **45개 이상의 번역 대상 언어**(아랍어, 히브리어, 페르시아어, 우르두어 등 RTL 완벽 지원)로 깜빡임 없이 제자리에서 재번역할 수 있습니다.
- **Native VSync (144Hz / 165Hz / 240Hz+) 외부 및 Level-2 중첩 서브 스크롤러 추적 ＋ 멀티모니터 혼합 DPI**:
  - **오버레이 내부 휠 스크롤**: 번역 본문을 독립적으로 스크롤합니다(`Ctrl + 휠` 또는 `A-` / `A+`로 글꼴 크기 조절 및 자동 저장).
  - **오버레이 외부 휠 스크롤**: 전용 컴파일 C# `DwmFlush()` 하드웨어 VSync 스레드(`120Hz / 144Hz / 165Hz / 240Hz+`) 및 6-동심 앵커(Micro / Near / Far 및 모션 우선 모호성 해소)를 통해 **외부 메인 채팅**뿐만 아니라 펼쳐진 도구 그룹(`Explored files...`) 안의 **Level-2 중첩 서브 스크롤러**까지 물리 1픽셀 단위로 추적하며, 상단 바·서브 스크롤러 경계·하단 입력창에서 부드럽게 클리핑합니다.
  - **`고정`** 버튼(또는 헤더 드래그)으로 화면 고정, `Esc` 또는 `✕`로 닫기를 지원하며, **`Per-Monitor DPI v2`**로 혼합 DPI 멀티모니터(음수 좌표 보조 모니터 포함)를 네이티브 지원합니다.
- **미니멀 내장 번역 패널 및 다중 엔진 지원**:
  - Antigravity 우측 보조 패널에서 `+`를 눌러 **Thought Language**를 열면 원클릭 **`⚡ 최신 사고 번역`**과 자유 텍스트 붙여넣기 번역(`Ctrl + Enter`)을 사용할 수 있습니다.
  - 기본으로 API 키가 필요 없는 **Google 무료 번역**(`translate.googleapis.com`)을 사용하며, **Google Gemini API**, **100% 오프라인 로컬 Ollama**, **OpenAI 호환 엔드포인트**(LM Studio 등)와 오류 시 자동 폴백을 지원합니다.

---

## 디렉터리 구조

```text
antigravity-thought-language/
├── plugin.json                # Antigravity 플러그인 매니페스트 (영문 스토어 메타데이터)
├── README.md                  # 영문 기본 문서 (English)
├── docs/                      # 다국어 문서 (zh-TW, zh-CN, ja, ko, es, fr, pt-BR, ru, ar)
├── LICENSE                    # Apache 2.0-NC 라이선스
├── install.ps1                # Windows 10/11 원스텝 설치 및 업데이트 스크립트
├── uninstall.ps1              # 제거 스크립트 (-PurgeData 옵션으로 로컬 캐시·설정도 삭제)
├── preview.ps1                # 사이드카 단독 로컬 미리보기 스크립트
├── assets/logo.svg            # 플러그인 아이콘
├── lib/                       # 설정, 다국어 사전, 캐시, transcript 대조 및 다중 번역 엔진
├── sidecars/thought_panel/    # Sidecar 서비스 및 네이티브 WPF 카멜레온 오버레이 (popup_host.ps1)
└── tests/                     # 자동화 테스트 스위트 (node --test)
```

## 테스트 및 라이선스

- 자동화 테스트 실행:
  ```powershell
  node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
  ```
- 라이선스: 본 프로젝트는 **[`Apache 2.0-NC` License](../LICENSE)** (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`, `Copyright (c) 2026 bathys-dev`)를 따릅니다.
