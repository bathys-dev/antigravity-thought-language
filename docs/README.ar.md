<div dir="rtl">

# Antigravity Thought Language (`v1.1.0`)

[English](../README.md) | [繁體中文](README.zh-TW.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [한국어](README.ko.md) | [Español](README.es.md) | [Français](README.fr.md) | [Português (BR)](README.pt-BR.md) | [Русский](README.ru.md) | **العربية**

> **الترخيص**: [`Apache 2.0-NC` License](../LICENSE) (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`)

إضافة ترجمة فورية متعدّدة اللغات في موضعها الأصلي لسلاسل التفكير في **Google Antigravity** على نظامَي **Windows 10 / Windows 11** (الاسم المعروض للإضافة: **Thought Language**). تترجم **ملخصات التفكير** (Thought Summaries) الإنجليزية عند الطلب عبر **طبقة تراكب أصلية متكيّفة اللون (Chameleon Overlay)** أو **لوحة ترجمة جانبية مدمجة وخفيفة**. تتبع جميع عناصر الواجهة والتلميحات لغة عرض Antigravity تلقائياً، مع إتاحة اختيار أي لغة من **أكثر من 45 لغة هدف** بشكل مستقل (بما في ذلك دعم كامل لتخطيط RTL من اليمين إلى اليسار).

- **النظام المدعوم**: Windows 10 / Windows 11 (يتطلب Node.js 18+؛ **نظام macOS غير مدعوم**)
- **الخصوصية المحلية أولاً (Local-First Privacy)**: صفر طلبات تلقائية في الخلفية؛ لا تعمل الترجمة إلا عندما تكون نافذة Antigravity نشطة في المقدمة ويتطابق النص المنسوخ في الذاكرة المحلية مع سجل `"thinking"` داخل ملف `transcript.jsonl` المحلي — النصوص العادية في الحافظة والأكواد البرمجية وكلمات المرور لا تفتح أي نافذة منبثقة ولا تغادر جهازك إطلاقاً.

---

## طريقة التثبيت

### الطريقة الأولى: التثبيت بأمر واحد داخل محادثة Antigravity (موصى به)

الصق هذا الأمر مباشرة في محادثة Antigravity:

> `Install this plugin https://github.com/bathys-dev/antigravity-thought-language`

أو نفّذ أمر الشرطة المائلة المدمج:

</div>

<div dir="ltr">

```text
/plugin install https://github.com/bathys-dev/antigravity-thought-language
```

</div>

<div dir="rtl">

> **إرشادات التثبيت التلقائي لوكيل Antigravity (Windows 10 / 11)**:
> 1. استنسخ هذا المستودع إلى مجلد مؤقت ونفّذ الأمر `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force` من جذر المستودع (أو انسخ `plugin.json` و`README.md` و`LICENSE` و`docs` و`assets` و`lib` و`sidecars` إلى `%USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\`).
> 2. بعد اكتمال التثبيت، اعرض الرابط `[Thought Language](customization://antigravity-thought-language)` ليتمكّن المستخدم من فتح الإضافة وإدارتها.

### الطريقة الثانية: التثبيت اليدوي عبر PowerShell

</div>

<div dir="ltr">

```powershell
git clone https://github.com/bathys-dev/antigravity-thought-language.git
cd antigravity-thought-language
.\install.ps1 -Force
```

</div>

<div dir="rtl">

---

## المزايا الرئيسية

- **ظهور تمهيدي متكيّف اللون خلال `<60ms` ومطابقة محلية فورية**:
  - افتح أي كتلة تفكير إنجليزية (`Thought`)، وحدّد عبارة قصيرة (`10 أحرف فأكثر`) واضغط `Ctrl+C` (أو نقرة يمين **Copy**). يلتقط الكاشف البصري لون الخلفية الداكن أو الفاتح ويعرض طبقة التراكب في `<60ms` مع فحص ما يصل إلى 24 ملف `transcript.jsonl` متزامناً للمحادثات والوكلاء الفرعيين `/swarm` محلياً (واستكمال النصوص الطويلة المقتطعة تلقائياً من نهاية `transcript_full.jsonl` بزمن O(1)).
  - **شريط عنوان نظيف وكبسولة تشخيص مؤقتة**: عند اكتمال الترجمة الطبيعية تختفي كبسولة الحالة تلقائياً للحفاظ على مظهر أصلي هادئ؛ ولا تظهر إلا أثناء المطابقة/الترجمة، أو عندما تكون سلسلة التفكير قيد البث والكتابة (`⏳ Thought still writing…` مع صفر طلبات شبكية وإخفاء تلقائي)، أو عند التحوّل الاحتياطي / فشل الاتصال بخادم API مخصّص.
- **خط شفق قطبي أيسر افتراضي + شريط مقارنة شفافة X-Ray بنسبة `0%–100%` (`↔`)**:
  - تفتح النافذة افتراضياً بخط متدرّج بألوان شفق Gemini مع مقبض `↔` عند الحافة اليسرى (`0%`) لتمييز كتل التفكير المترجمة فوراً عن نص الرد الرئيسي للنموذج أسفلها.
  - اسحب مقبض `↔` بسلاسة من `0%` إلى `100%` (مسح كامل من الحافة إلى الحافة دون أي أحرف متبقية) **لمقارنة النص الإنجليزي الأصلي الحي تحتها مباشرة عبر زجاج شفاف حقيقي**؛ انقر نقراً مزدوجاً على `↔` للتبديل السريع بين `0%` و`38%`، أو اضغط زر **`Original`** في شريط الأدوات العلوي العائم غير المقصوص لإظهار/إخفاء المقسّم (وعند تثبيت النافذة وتحريكها بعيداً عن المحادثة، يعرض الجانب الأيسر تلقائياً النص الإنجليزي الأصلي المحفوظ).
- **واجهة تتبع لغة Antigravity + قائمة الكرة الأرضية (`🌐`) لأكثر من 45 لغة**:
  - تتكيّف جميع الأزرار والعناوين والتلميحات تلقائياً مع لغة عرض Antigravity النشطة (15 لغة واجهة تشمل الإنجليزية والصينية التقليدية/المبسطة واليابانية والكورية والإسبانية والفرنسية والألمانية والبرتغالية والروسية وغيرها).
  - انقر على **أيقونة الكرة الأرضية (`🌐`)** أعلى اليمين للتبديل الفوري بين **`🌐 Follow Antigravity`** و**أكثر من 45 لغة ترجمة** (بما فيها العربية والعبرية والفارسية والأردية بتخطيط RTL كامل) وإعادة الترجمة في الموضع نفسه دون وميض.
- **تتبّع تمرير Native VSync (144Hz / 165Hz / 240Hz+) للمحادثة الخارجية والحاويات الفرعية المتداخلة Level-2 + دعم DPI المختلط**:
  - **عجلة الفأرة داخل طبقة التراكب**: تمرّر النص المترجم بشكل مستقل (`Ctrl + Wheel` أو `A-` / `A+` لتكبير/تصغير الخط وحفظ الحجم تلقائياً).
  - **عجلة الفأرة خارج طبقة التراكب**: خيط C# مترجم مخصّص بمزامنة عتادية مع `DwmFlush()` (`120Hz / 144Hz / 165Hz / 240Hz+`) عبر 6 مراسٍ متحدة المركز (Micro / Near / Far مع إعطاء الأولوية للحركة الداخلية) بدقة بكسل فيزيائي واحد سواء عند تمرير **المحادثة الرئيسية** أو **حاويات التمرير الفرعية المتداخلة Level-2** داخل مجموعات الأدوات (`Explored files...`)، مع قصّ انسيابي عند الشريط العلوي وحدود الحاوية الفرعية ومربع الإدخال السفلي.
  - زر **`Pin`** (أو سحب شريط العنوان) لتثبيت النافذة على الشاشة، و`Esc` أو `✕` للإغلاق، ودعم أصلي لـ **`Per-Monitor DPI v2`** عبر الشاشات المتعددة ذات مقاييس DPI المختلفة (بما في ذلك الشاشات الثانوية ذات الإحداثيات السالبة).
- **لوحة ترجمة جانبية مدمجة ودعم محركات متعددة**:
  - افتح **Thought Language** من زر `+` في اللوحة المساعدة اليمنى داخل Antigravity لترجمة أحدث تفكير بنقرة واحدة (**`⚡ Translate Latest`**) أو لصق أي نص بحرية (`Ctrl + Enter`).
  - يعمل افتراضياً بمحرك **Google Translate** المجاني دون مفتاح API (`translate.googleapis.com`)، كما يدعم **Google Gemini API** و**Ollama المحلي بدون إنترنت 100%** و**نقاط النهاية المتوافقة مع OpenAI** (مثل LM Studio) مع خيار التراجع التلقائي الاحتياطي.

---

## هيكل المستودع

</div>

<div dir="ltr">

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

</div>

<div dir="rtl">

## الاختبارات والترخيص

- تشغيل حزمة الاختبارات الآلية:

</div>

<div dir="ltr">

```powershell
node --test tests\translator.test.mjs tests\transcript.test.mjs tests\sidecar.test.mjs tests\popup.test.mjs
```

</div>

<div dir="rtl">

- الترخيص: يخضع هذا المشروع لترخيص **[`Apache 2.0-NC` License](../LICENSE)** (`SPDX-License-Identifier: LicenseRef-Apache-2.0-NC`, `Copyright (c) 2026 bathys-dev`).

</div>
