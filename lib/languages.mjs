import { existsSync, readFileSync, statSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';

/**
 * Major Google Translate languages shown in the dropdown picker.
 * Any other valid ISO-639 / BCP-47 language code supported by Google Translate
 * is also accepted by normalizeTargetLang().
 */
export const SUPPORTED_LANGUAGES = Object.freeze([
  { code: 'zh-TW', nativeName: '繁體中文', enName: 'Traditional Chinese' },
  { code: 'zh-CN', nativeName: '简体中文', enName: 'Simplified Chinese' },
  { code: 'en', nativeName: 'English', enName: 'English' },
  { code: 'ja', nativeName: '日本語', enName: 'Japanese' },
  { code: 'ko', nativeName: '한국어', enName: 'Korean' },
  { code: 'es', nativeName: 'Español', enName: 'Spanish' },
  { code: 'fr', nativeName: 'Français', enName: 'French' },
  { code: 'de', nativeName: 'Deutsch', enName: 'German' },
  { code: 'pt', nativeName: 'Português', enName: 'Portuguese' },
  { code: 'ru', nativeName: 'Русский', enName: 'Russian' },
  { code: 'it', nativeName: 'Italiano', enName: 'Italian' },
  { code: 'vi', nativeName: 'Tiếng Việt', enName: 'Vietnamese' },
  { code: 'th', nativeName: 'ไทย', enName: 'Thai' },
  { code: 'id', nativeName: 'Bahasa Indonesia', enName: 'Indonesian' },
  { code: 'ms', nativeName: 'Bahasa Melayu', enName: 'Malay' },
  { code: 'tr', nativeName: 'Türkçe', enName: 'Turkish' },
  { code: 'ar', nativeName: 'العربية', enName: 'Arabic', rtl: true },
  { code: 'hi', nativeName: 'हिन्दी', enName: 'Hindi' },
  { code: 'bn', nativeName: 'বাংলা', enName: 'Bengali' },
  { code: 'nl', nativeName: 'Nederlands', enName: 'Dutch' },
  { code: 'pl', nativeName: 'Polski', enName: 'Polish' },
  { code: 'uk', nativeName: 'Українська', enName: 'Ukrainian' },
  { code: 'sv', nativeName: 'Svenska', enName: 'Swedish' },
  { code: 'da', nativeName: 'Dansk', enName: 'Danish' },
  { code: 'fi', nativeName: 'Suomi', enName: 'Finnish' },
  { code: 'no', nativeName: 'Norsk', enName: 'Norwegian' },
  { code: 'cs', nativeName: 'Čeština', enName: 'Czech' },
  { code: 'el', nativeName: 'Ελληνικά', enName: 'Greek' },
  { code: 'he', nativeName: 'עברית', enName: 'Hebrew', rtl: true },
  { code: 'fa', nativeName: 'فارسی', enName: 'Persian', rtl: true },
  { code: 'ro', nativeName: 'Română', enName: 'Romanian' },
  { code: 'hu', nativeName: 'Magyar', enName: 'Hungarian' },
  { code: 'tl', nativeName: 'Filipino', enName: 'Filipino' },
  { code: 'ca', nativeName: 'Català', enName: 'Catalan' },
  { code: 'bg', nativeName: 'Български', enName: 'Bulgarian' },
  { code: 'hr', nativeName: 'Hrvatski', enName: 'Croatian' },
  { code: 'sk', nativeName: 'Slovenčina', enName: 'Slovak' },
  { code: 'sl', nativeName: 'Slovenščina', enName: 'Slovenian' },
  { code: 'lt', nativeName: 'Lietuvių', enName: 'Lithuanian' },
  { code: 'lv', nativeName: 'Latviešu', enName: 'Latvian' },
  { code: 'et', nativeName: 'Eesti', enName: 'Estonian' },
  { code: 'sr', nativeName: 'Српски', enName: 'Serbian' },
  { code: 'ta', nativeName: 'தமிழ்', enName: 'Tamil' },
  { code: 'te', nativeName: 'తెలుగు', enName: 'Telugu' },
  { code: 'ur', nativeName: 'اردو', enName: 'Urdu', rtl: true },
]);

const LANG_BY_LOWER = new Map(
  SUPPORTED_LANGUAGES.map((item) => [item.code.toLowerCase(), item]),
);

const RTL_CODES = new Set(['ar', 'he', 'iw', 'fa', 'ur', 'ps', 'yi']);

/**
 * Normalizes an OS, browser, or Antigravity BCP-47 locale tag into a clean
 * Google Translate language code (e.g. 'zh-Hant-HK' -> 'zh-TW', 'ja-JP' -> 'ja').
 * Returns '' if raw is empty or not a valid language tag.
 */
export function normalizeLocaleCode(raw) {
  if (typeof raw !== 'string') return '';
  const cleaned = raw.trim().replace(/_/g, '-').split('.')[0].split('@')[0];
  if (!cleaned) return '';

  const lower = cleaned.toLowerCase();
  if (lower === 'auto' || lower === 'system' || lower === 'default' || lower === 'c' || lower === 'posix') {
    return '';
  }

  // Chinese script / region disambiguation
  if (lower.startsWith('zh')) {
    if (
      lower.includes('hant') ||
      lower.includes('-tw') ||
      lower.includes('-hk') ||
      lower.includes('-mo')
    ) {
      return 'zh-TW';
    }
    return 'zh-CN';
  }

  // Legacy / alias language codes
  if (lower === 'iw' || lower.startsWith('he-')) return 'he';
  if (lower === 'in' || lower.startsWith('id-')) return 'id';
  if (lower === 'fil' || lower.startsWith('fil-') || lower.startsWith('tl-')) return 'tl';
  if (lower === 'nb' || lower === 'nn' || lower.startsWith('nb-') || lower.startsWith('nn-') || lower.startsWith('no-')) {
    return 'no';
  }
  if (lower.startsWith('pt')) return 'pt';

  if (LANG_BY_LOWER.has(lower)) {
    return LANG_BY_LOWER.get(lower).code;
  }

  const primary = lower.split('-')[0];
  if (LANG_BY_LOWER.has(primary)) {
    return LANG_BY_LOWER.get(primary).code;
  }

  // Accept any standard 2-3 letter ISO-639 code (with optional script/region) supported by Google Translate
  if (/^[a-z]{2,3}(?:-[a-z0-9]{2,8})?$/i.test(cleaned)) {
    return primary.length >= 2 && primary.length <= 3 ? primary : '';
  }
  return '';
}

/**
 * Normalizes user-configured targetLang ('auto' or a valid language code).
 */
export function normalizeTargetLang(raw, fallback = 'auto') {
  if (typeof raw !== 'string') return fallback;
  const trimmed = raw.trim();
  if (!trimmed || trimmed.toLowerCase() === 'auto') return 'auto';
  return normalizeLocaleCode(trimmed) || fallback;
}

export function isRtlLanguage(langCode) {
  const norm = normalizeLocaleCode(langCode) || String(langCode || '').toLowerCase();
  return RTL_CODES.has(norm.split('-')[0].toLowerCase());
}

export function getLanguageInfo(langCode) {
  const norm = normalizeLocaleCode(langCode);
  if (norm && LANG_BY_LOWER.has(norm.toLowerCase())) {
    return LANG_BY_LOWER.get(norm.toLowerCase());
  }
  const code = norm || String(langCode || 'zh-TW');
  return { code, nativeName: code, enName: code, rtl: isRtlLanguage(code) };
}

export function getTargetLanguagePromptLabel(langCode) {
  const info = getLanguageInfo(langCode);
  if (info.code === 'zh-TW') {
    return 'Traditional Chinese (繁體中文, idiomatic Traditional Chinese software engineering terminology, zh-TW)';
  }
  if (info.code === 'zh-CN') {
    return 'Simplified Chinese (简体中文, idiomatic Simplified Chinese software engineering terminology, zh-CN)';
  }
  if (info.nativeName !== info.enName) {
    return `${info.enName} (${info.nativeName}, ${info.code})`;
  }
  return `${info.enName} (${info.code})`;
}

// Cached app_storage.json reader so polling costs 0 disk parses when unchanged
let cachedStoragePath = '';
let cachedStorageMtime = -1;
let cachedStorageLocale = '';

function getDefaultAntigravityStoragePath() {
  if (process.platform === 'win32') {
    const appData = process.env.APPDATA || join(homedir(), 'AppData', 'Roaming');
    return join(appData, 'Antigravity', 'app_storage.json');
  }
  if (process.platform === 'darwin') {
    return join(homedir(), 'Library', 'Application Support', 'Antigravity', 'app_storage.json');
  }
  const cfgHome = process.env.XDG_CONFIG_HOME || join(homedir(), '.config');
  return join(cfgHome, 'Antigravity', 'app_storage.json');
}

function readExplicitLocaleFromAppStorage(customPath = '') {
  const filePath = customPath || getDefaultAntigravityStoragePath();
  try {
    if (!filePath || !existsSync(filePath)) return '';
    const st = statSync(filePath);
    if (filePath === cachedStoragePath && st.mtimeMs === cachedStorageMtime) {
      return cachedStorageLocale;
    }

    const parsed = JSON.parse(readFileSync(filePath, 'utf-8'));
    let found = '';
    if (parsed && typeof parsed === 'object') {
      const candidateKeys = [
        'agy.i18n.locale',
        'agy.i18n.language',
        'agy.i18n.selectedLocale',
        'agy.i18n.userLocale',
        'agy.locale',
        'agy.language',
        'locale',
        'language',
        'uiLocale',
      ];
      for (const k of candidateKeys) {
        if (typeof parsed[k] === 'string') {
          const norm = normalizeLocaleCode(parsed[k]);
          if (norm) {
            found = norm;
            break;
          }
        }
      }
      if (!found) {
        for (const [k, v] of Object.entries(parsed)) {
          if (/i18n.*(locale|lang)/i.test(k) && typeof v === 'string' && v !== 'true' && v !== 'false') {
            const norm = normalizeLocaleCode(v);
            if (norm) {
              found = norm;
              break;
            }
          }
        }
      }
    }

    cachedStoragePath = filePath;
    cachedStorageMtime = st.mtimeMs;
    cachedStorageLocale = found;
    return found;
  } catch {
    return '';
  }
}

function readEnvLocale() {
  if (process.env.ANTIGRAVITY_LOCALE) {
    const norm = normalizeLocaleCode(process.env.ANTIGRAVITY_LOCALE);
    if (norm) return norm;
  }
  if (process.env.VSCODE_NLS_CONFIG) {
    try {
      const nls = JSON.parse(process.env.VSCODE_NLS_CONFIG);
      const norm = normalizeLocaleCode(nls?.locale || nls?.osLocale || '');
      if (norm) return norm;
    } catch {
      // ignore malformed VSCODE_NLS_CONFIG
    }
  }
  return '';
}

function readSystemIntlLocale() {
  try {
    const resolved = Intl.DateTimeFormat().resolvedOptions().locale || '';
    const norm = normalizeLocaleCode(resolved);
    if (norm) return norm;
  } catch {
    // ignore
  }
  const envLang = process.env.LC_ALL || process.env.LC_MESSAGES || process.env.LANG || '';
  return normalizeLocaleCode(envLang);
}

/**
 * Detects Antigravity's active UI display language.
 * Priority:
 *  1. Explicit user language saved in Antigravity's app_storage.json
 *  2. Explicit ANTIGRAVITY_LOCALE / VSCODE_NLS_CONFIG env var
 *  3. System regional / UI locale (matching Antigravity's System Default auto-locale)
 *  4. Webview clientLocale (navigator.language)
 *  5. 'en'
 */
export function detectAntigravityLocale(options = {}) {
  const { clientLocale = '', appStoragePath = '', systemLocaleOverride = '' } = options;

  const fromStorage = readExplicitLocaleFromAppStorage(appStoragePath);
  if (fromStorage) return fromStorage;

  const fromEnv = readEnvLocale();
  if (fromEnv) return fromEnv;

  const sysNorm = systemLocaleOverride
    ? normalizeLocaleCode(systemLocaleOverride)
    : readSystemIntlLocale();
  const clientNorm = normalizeLocaleCode(clientLocale);

  // On Windows machines with English base OS + regional language pack (e.g. zh-Hant-HK),
  // Antigravity's auto-locale follows the user regional/preferred language (sysNorm),
  // whereas if sysNorm is 'en' and the webview explicitly reports a non-English locale, prefer clientNorm.
  if (sysNorm && sysNorm !== 'en') return sysNorm;
  if (clientNorm && clientNorm !== 'en') return clientNorm;
  return sysNorm || clientNorm || 'en';
}

export function resolveTargetLang(configuredTargetLang, detectedUiLocale) {
  const normCfg = normalizeTargetLang(configuredTargetLang, 'auto');
  if (normCfg !== 'auto') return normCfg;
  return normalizeLocaleCode(detectedUiLocale) || 'zh-TW';
}

// ---------- Full Plugin UI Localization (Follows Antigravity's Display Language) ----------

const UI_DICTIONARIES = {
  'zh-TW': {
    appTitle: '思維鏈翻譯',
    thoughtWord: '已思考',
    translatingShort: '翻譯中…',
    translatingInto: (lang) => `正在翻譯為 ${lang}…`,
    failedPrefix: '翻譯失敗：',
    btnOrig: '原文',
    btnCopy: '複製',
    btnCopied: '已複製',
    btnPin: '釘選',
    btnPinned: '已釘選',
    tipFontDown: '縮小字體 (Ctrl+滾輪)',
    tipFontUp: '放大字體 (Ctrl+滾輪)',
    tipOrig: '顯示／隱藏原文對照',
    tipCopy: '複製譯文',
    tipPin: '釘選固定於畫面（不隨外層對話捲動）',
    tipLang: '選擇翻譯語言',
    tipClose: '關閉 (Esc)',
    popupOn: '覆蓋已啟用',
    popupOff: '覆蓋已關閉',
    tipPopupBadge: '選取「已思考」按 Ctrl+C 或滑鼠右鍵複製時，自動原地覆蓋顯示譯文',
    btnLatest: '⚡ 翻譯最新思考',
    tipLatest: '一鍵抓取並翻譯目前對話最新一步思維鏈',
    tipSettings: '設定',
    followAgOption: (lang) => `🌐 跟隨 Antigravity（${lang}）`,
    btnCopyOut: '複製譯文',
    placeholderBody:
      '在對話中選取一小段「已思考」按 Ctrl+C（或滑鼠右鍵複製），即會自動原地覆蓋顯示譯文並同步於此；也可點右上角「⚡ 翻譯最新思考」，或在下方直接貼上文字翻譯。',
    sourceTitle: '原文（可自由輸入或貼上）',
    btnClear: '清空',
    inputPlaceholder: '貼上或輸入原文內容（按 Ctrl + Enter 立即翻譯）…',
    shortcutHint: 'Ctrl + Enter 快速翻譯',
    btnTranslate: '翻譯',
    settingsTitle: '設定',
    btnClose: '關閉',
    cfgPopupLabel: '複製「已思考」時（Ctrl+C 或滑鼠右鍵複製），自動原地覆蓋顯示譯文',
    cfgPopupHint:
      '僅在本機比對對話紀錄 transcript.jsonl 確認屬於思維鏈才觸發；一般文字或密碼不會觸發也不會外傳。',
    cfgTargetLangLabel: '翻譯目標語言（可與插件介面語言不同）',
    cfgProviderLabel: '翻譯引擎',
    providerOptGoogle: 'Google 免費翻譯（免 API Key）',
    providerOptGemini: 'Google Gemini API（精準技術翻譯）',
    providerOptOpenai: 'OpenAI 相容 API（自訂端點 / LM Studio）',
    providerOptOllama: '本地 Ollama 模型（完全離線）',
    providerBadgeGoogle: 'Google 免費',
    providerBadgeGemini: 'Gemini API',
    providerBadgeOpenai: 'OpenAI 相容',
    providerBadgeOllama: '本地 Ollama',
    providerBadgePassthrough: '原文直出',
    providerFallbackSuffix: ' · 降級',
    lblModel: '模型',
    lblGeminiKey: 'Gemini API Key',
    lblApiKey: 'API Key',
    lblApiBaseUrl: 'API Base URL',
    lblOllamaUrl: 'Ollama URL',
    lblClearKey: '清除',
    keySavedMask: (m) => `已儲存：${m}（留空維持不變）`,
    keyInputPlaceholder: '輸入 API Key',
    envKeyDetected: '已偵測到環境變數 GEMINI_API_KEY。',
    envOpenaiKeyDetected: '已偵測到環境變數 OPENAI_API_KEY。',
    cfgFallbackLabel: 'API 失敗時自動退回 Google 免費翻譯',
    btnTest: '測試連線',
    btnClearCache: '清除快取',
    btnSave: '儲存',
    toastEmptyInput: '請先貼上或輸入內容',
    toastReqFailed: '翻譯請求失敗：',
    toastNoTranslation: '目前尚無可複製的譯文',
    toastCopied: '已複製譯文',
    toastCopyManual: '請直接選取譯文複製',
    toastNoThought: '目前沒有可翻譯的思維鏈',
    toastLatestFailed: '讀取最新思考失敗',
    toastReadCfgFailed: '讀取設定失敗',
    toastKeyClearedSave: '將於按下「儲存」後清除已存金鑰',
    toastSaved: '設定已儲存',
    toastSaveFailed: '儲存失敗：',
    toastCacheCleared: '已清除翻譯快取',
    toastClearFailed: '清除快取失敗',
    testRunning: '正在測試翻譯連線…',
    testSuccess: (p, ms, fb) => `測試成功（${p}${fb ? ' · 自動降級' : ''}，${ms} ms）：`,
    testFailed: '測試失敗：',
  },

  'zh-CN': {
    appTitle: '思维链翻译',
    thoughtWord: '已思考',
    translatingShort: '翻译中…',
    translatingInto: (lang) => `正在翻译为 ${lang}…`,
    failedPrefix: '翻译失败：',
    btnOrig: '原文',
    btnCopy: '复制',
    btnCopied: '已复制',
    btnPin: '钉选',
    btnPinned: '已钉选',
    tipFontDown: '缩小字体 (Ctrl+滚轮)',
    tipFontUp: '放大字体 (Ctrl+滚轮)',
    tipOrig: '显示／隐藏原文对照',
    tipCopy: '复制译文',
    tipPin: '钉选固定于画面（不随外层对话滚动）',
    tipLang: '选择翻译语言',
    tipClose: '关闭 (Esc)',
    popupOn: '覆盖已启用',
    popupOff: '覆盖已关闭',
    tipPopupBadge: '选取“已思考”按 Ctrl+C 或鼠标右键复制时，自动原地覆盖显示译文',
    btnLatest: '⚡ 翻译最新思考',
    tipLatest: '一键抓取并翻译当前对话最新一步思维链',
    tipSettings: '设置',
    followAgOption: (lang) => `🌐 跟随 Antigravity（${lang}）`,
    btnCopyOut: '复制译文',
    placeholderBody:
      '在对话中选取一小段“已思考”按 Ctrl+C（或鼠标右键复制），即会自动原地覆盖显示译文并同步于此；也可点右上角“⚡ 翻译最新思考”，或在下方直接粘贴文字翻译。',
    sourceTitle: '原文（可自由输入或粘贴）',
    btnClear: '清空',
    inputPlaceholder: '粘贴或输入原文内容（按 Ctrl + Enter 立即翻译）…',
    shortcutHint: 'Ctrl + Enter 快速翻译',
    btnTranslate: '翻译',
    settingsTitle: '设置',
    btnClose: '关闭',
    cfgPopupLabel: '复制“已思考”时（Ctrl+C 或鼠标右键复制），自动原地覆盖显示译文',
    cfgPopupHint:
      '仅在本机比对对话记录 transcript.jsonl 确认属于思维链才触发；普通文字或密码不会触发也不会外传。',
    cfgTargetLangLabel: '翻译目标语言（可与插件界面语言不同）',
    cfgProviderLabel: '翻译引擎',
    providerOptGoogle: 'Google 免费翻译（免 API Key）',
    providerOptGemini: 'Google Gemini API（精准技术翻译）',
    providerOptOpenai: 'OpenAI 兼容 API（自定义端点 / LM Studio）',
    providerOptOllama: '本地 Ollama 模型（完全离线）',
    providerBadgeGoogle: 'Google 免费',
    providerBadgeGemini: 'Gemini API',
    providerBadgeOpenai: 'OpenAI 兼容',
    providerBadgeOllama: '本地 Ollama',
    providerBadgePassthrough: '原文直出',
    providerFallbackSuffix: ' · 降级',
    lblModel: '模型',
    lblGeminiKey: 'Gemini API Key',
    lblApiKey: 'API Key',
    lblApiBaseUrl: 'API Base URL',
    lblOllamaUrl: 'Ollama URL',
    lblClearKey: '清除',
    keySavedMask: (m) => `已保存：${m}（留空保持不变）`,
    keyInputPlaceholder: '输入 API Key',
    envKeyDetected: '已检测到环境变量 GEMINI_API_KEY。',
    envOpenaiKeyDetected: '已检测到环境变量 OPENAI_API_KEY。',
    cfgFallbackLabel: 'API 失败时自动退回 Google 免费翻译',
    btnTest: '测试连接',
    btnClearCache: '清除缓存',
    btnSave: '保存',
    toastEmptyInput: '请先粘贴或输入内容',
    toastReqFailed: '翻译请求失败：',
    toastNoTranslation: '当前暂无可复制的译文',
    toastCopied: '已复制译文',
    toastCopyManual: '请直接选中译文复制',
    toastNoThought: '当前没有可翻译的思维链',
    toastLatestFailed: '读取最新思考失败',
    toastReadCfgFailed: '读取设置失败',
    toastKeyClearedSave: '将在点击“保存”后清除已存密钥',
    toastSaved: '设置已保存',
    toastSaveFailed: '保存失败：',
    toastCacheCleared: '已清除翻译缓存',
    toastClearFailed: '清除缓存失败',
    testRunning: '正在测试翻译连接…',
    testSuccess: (p, ms, fb) => `测试成功（${p}${fb ? ' · 自动降级' : ''}，${ms} ms）：`,
    testFailed: '测试失败：',
  },

  en: {
    appTitle: 'Thought Translator',
    thoughtWord: 'Thought',
    translatingShort: 'Translating…',
    translatingInto: (lang) => `Translating into ${lang}…`,
    failedPrefix: 'Translation failed: ',
    btnOrig: 'Original',
    btnCopy: 'Copy',
    btnCopied: 'Copied',
    btnPin: 'Pin',
    btnPinned: 'Pinned',
    tipFontDown: 'Decrease font size (Ctrl+Wheel)',
    tipFontUp: 'Increase font size (Ctrl+Wheel)',
    tipOrig: 'Show / hide original text',
    tipCopy: 'Copy translation',
    tipPin: 'Pin overlay on screen (detach from chat scrolling)',
    tipLang: 'Select translation language',
    tipClose: 'Close (Esc)',
    popupOn: 'Overlay On',
    popupOff: 'Overlay Off',
    tipPopupBadge:
      'Automatically overlay translation when copying a thought snippet (Ctrl+C or right-click Copy)',
    btnLatest: '⚡ Translate Latest',
    tipLatest: 'Grab and translate the latest thought block in this conversation',
    tipSettings: 'Settings',
    followAgOption: (lang) => `🌐 Follow Antigravity (${lang})`,
    btnCopyOut: 'Copy',
    placeholderBody:
      'Select any short snippet inside an expanded Thought block and press Ctrl+C (or right-click Copy) to overlay its translation in place; or click "⚡ Translate Latest" above, or paste text below.',
    sourceTitle: 'Source Text (paste or type freely)',
    btnClear: 'Clear',
    inputPlaceholder: 'Paste or type source text (press Ctrl + Enter to translate)…',
    shortcutHint: 'Ctrl + Enter to translate',
    btnTranslate: 'Translate',
    settingsTitle: 'Settings',
    btnClose: 'Close',
    cfgPopupLabel: 'Automatically overlay translation when copying Thought snippets (Ctrl+C or Copy)',
    cfgPopupHint:
      'Verified locally against transcript.jsonl first; regular clipboard items and secrets never trigger or leave your device.',
    cfgTargetLangLabel: 'Translation Target Language (can differ from UI language)',
    cfgProviderLabel: 'Translation Engine',
    providerOptGoogle: 'Google Translate (Free, no API key)',
    providerOptGemini: 'Google Gemini API (High-precision technical)',
    providerOptOpenai: 'OpenAI-Compatible API (Custom / LM Studio)',
    providerOptOllama: 'Local Ollama Model (100% Offline)',
    providerBadgeGoogle: 'Google Free',
    providerBadgeGemini: 'Gemini API',
    providerBadgeOpenai: 'OpenAI API',
    providerBadgeOllama: 'Local Ollama',
    providerBadgePassthrough: 'Original',
    providerFallbackSuffix: ' · Fallback',
    lblModel: 'Model',
    lblGeminiKey: 'Gemini API Key',
    lblApiKey: 'API Key',
    lblApiBaseUrl: 'API Base URL',
    lblOllamaUrl: 'Ollama URL',
    lblClearKey: 'Clear',
    keySavedMask: (m) => `Saved: ${m} (leave blank to keep)`,
    keyInputPlaceholder: 'Enter API Key',
    envKeyDetected: 'Environment variable GEMINI_API_KEY detected.',
    envOpenaiKeyDetected: 'Environment variable OPENAI_API_KEY detected.',
    cfgFallbackLabel: 'Fall back to Google Translate if custom API fails',
    btnTest: 'Test Connection',
    btnClearCache: 'Clear Cache',
    btnSave: 'Save',
    toastEmptyInput: 'Please paste or enter text first',
    toastReqFailed: 'Translation request failed: ',
    toastNoTranslation: 'No translation to copy yet',
    toastCopied: 'Translation copied',
    toastCopyManual: 'Please select and copy manually',
    toastNoThought: 'No thought block found in current conversation',
    toastLatestFailed: 'Failed to read latest thought',
    toastReadCfgFailed: 'Failed to load settings',
    toastKeyClearedSave: 'Saved key will be cleared when you click Save',
    toastSaved: 'Settings saved',
    toastSaveFailed: 'Save failed: ',
    toastCacheCleared: 'Translation cache cleared',
    toastClearFailed: 'Failed to clear cache',
    testRunning: 'Testing translation connection…',
    testSuccess: (p, ms, fb) => `Success (${p}${fb ? ' · Fallback' : ''}, ${ms} ms): `,
    testFailed: 'Test failed: ',
  },

  ja: {
    appTitle: '思考チェーン翻訳',
    thoughtWord: '思考済み',
    translatingShort: '翻訳中…',
    translatingInto: (lang) => `${lang} に翻訳中…`,
    failedPrefix: '翻訳失敗：',
    btnOrig: '原文',
    btnCopy: 'コピー',
    btnCopied: 'コピー済',
    btnPin: '固定',
    btnPinned: '固定中',
    tipFontDown: '文字を縮小 (Ctrl+ホイール)',
    tipFontUp: '文字を拡大 (Ctrl+ホイール)',
    tipOrig: '原文の表示／非表示',
    tipCopy: '翻訳をコピー',
    tipPin: '画面に固定（チャットのスクロール追従を解除）',
    tipLang: '翻訳先の言語を選択',
    tipClose: '閉じる (Esc)',
    popupOn: 'オーバーレイ有効',
    popupOff: 'オーバーレイ無効',
    tipPopupBadge:
      '思考ブロックをコピー（Ctrl+C または右クリックコピー）するとその場に翻訳を重ねて表示',
    btnLatest: '⚡ 最新の思考を翻訳',
    tipLatest: '現在の会話の最新思考ブロックをワンクリック翻訳',
    tipSettings: '設定',
    followAgOption: (lang) => `🌐 Antigravity に従う（${lang}）`,
    btnCopyOut: '翻訳をコピー',
    placeholderBody:
      '展開された思考ブロックの一部を選択して Ctrl+C（または右クリックコピー）すると、その場に翻訳がオーバーレイ表示されます。右上の「⚡ 最新の思考を翻訳」または下の入力欄も利用できます。',
    sourceTitle: '原文（自由に入力・貼り付け）',
    btnClear: 'クリア',
    inputPlaceholder: '原文を貼り付けまたは入力（Ctrl + Enter で翻訳）…',
    shortcutHint: 'Ctrl + Enter で翻訳',
    btnTranslate: '翻訳',
    settingsTitle: '設定',
    btnClose: '閉じる',
    cfgPopupLabel: '思考ブロックのコピー時（Ctrl+C または右クリック）にその場で翻訳を表示',
    cfgPopupHint:
      'ローカルの transcript.jsonl と照合して一致した場合のみ動作します。通常のコピーや機密情報は外部へ送信されません。',
    cfgTargetLangLabel: '翻訳先の言語（UI言語と別に設定可能）',
    cfgProviderLabel: '翻訳エンジン',
    providerOptGoogle: 'Google 翻訳（無料・APIキー不要）',
    providerOptGemini: 'Google Gemini API（高精度技術翻訳）',
    providerOptOpenai: 'OpenAI 互換 API（カスタム / LM Studio）',
    providerOptOllama: 'ローカル Ollama（完全オフライン）',
    providerBadgeGoogle: 'Google 無料',
    providerBadgeGemini: 'Gemini API',
    providerBadgeOpenai: 'OpenAI 互換',
    providerBadgeOllama: 'Ollama',
    providerBadgePassthrough: '原文',
    providerFallbackSuffix: ' · 代替',
    lblModel: 'モデル',
    lblGeminiKey: 'Gemini API キー',
    lblApiKey: 'API キー',
    lblApiBaseUrl: 'API ベース URL',
    lblOllamaUrl: 'Ollama URL',
    lblClearKey: '削除',
    keySavedMask: (m) => `保存済み：${m}（空欄で維持）`,
    keyInputPlaceholder: 'APIキーを入力',
    envKeyDetected: '環境変数 GEMINI_API_KEY を検出しました。',
    envOpenaiKeyDetected: '環境変数 OPENAI_API_KEY を検出しました。',
    cfgFallbackLabel: 'APIエラー時に Google 無料翻訳へフォールバック',
    btnTest: '接続テスト',
    btnClearCache: 'キャッシュ消去',
    btnSave: '保存',
    toastEmptyInput: 'テキストを入力してください',
    toastReqFailed: 'リクエスト失敗：',
    toastNoTranslation: 'コピーできる翻訳がありません',
    toastCopied: '翻訳をコピーしました',
    toastCopyManual: '手動で選択してコピーしてください',
    toastNoThought: '翻訳可能な思考ブロックが見つかりません',
    toastLatestFailed: '最新の思考の取得に失敗しました',
    toastReadCfgFailed: '設定の読み込みに失敗しました',
    toastKeyClearedSave: '「保存」を押すとキーが削除されます',
    toastSaved: '設定を保存しました',
    toastSaveFailed: '保存失敗：',
    toastCacheCleared: 'キャッシュを消去しました',
    toastClearFailed: 'キャッシュ消去に失敗しました',
    testRunning: '接続テスト中…',
    testSuccess: (p, ms, fb) => `テスト成功（${p}${fb ? ' · 代替' : ''}、${ms} ms）：`,
    testFailed: 'テスト失敗：',
  },

  ko: {
    appTitle: '사고 체인 번역',
    thoughtWord: '생각함',
    translatingShort: '번역 중…',
    translatingInto: (lang) => `${lang}(으)로 번역 중…`,
    failedPrefix: '번역 실패: ',
    btnOrig: '원문',
    btnCopy: '복사',
    btnCopied: '복사됨',
    btnPin: '고정',
    btnPinned: '고정됨',
    tipFontDown: '글꼴 축소 (Ctrl+휠)',
    tipFontUp: '글꼴 확대 (Ctrl+휠)',
    tipOrig: '원문 표시 / 숨기기',
    tipCopy: '번역 복사',
    tipPin: '화면에 고정 (채팅 스크롤 추적 해제)',
    tipLang: '번역 언어 선택',
    tipClose: '닫기 (Esc)',
    popupOn: '오버레이 켜짐',
    popupOff: '오버레이 꺼짐',
    tipPopupBadge:
      '사고 블록 복사 시 (Ctrl+C 또는 우클릭 복사) 제자리에 번역 오버레이 표시',
    btnLatest: '⚡ 최신 사고 번역',
    tipLatest: '현재 대화의 최신 사고 블록을 즉시 번역',
    tipSettings: '설정',
    followAgOption: (lang) => `🌐 Antigravity 언어 따르기 (${lang})`,
    btnCopyOut: '번역 복사',
    placeholderBody:
      '펼쳐진 사고 블록의 일부를 선택해 Ctrl+C(또는 우클릭 복사)를 실행하면 제자리에 번역이 덮어씌워집니다. 우측 상단 "⚡ 최신 사고 번역"이나 아래 입력창을 사용할 수도 있습니다.',
    sourceTitle: '원문 (자유롭게 입력 또는 붙여넣기)',
    btnClear: '지우기',
    inputPlaceholder: '원문을 붙여넣거나 입력하세요 (Ctrl + Enter로 번역)…',
    shortcutHint: 'Ctrl + Enter로 번역',
    btnTranslate: '번역',
    settingsTitle: '설정',
    btnClose: '닫기',
    cfgPopupLabel: '사고 블록 복사 시 (Ctrl+C 또는 우클릭 복사) 제자리 번역 오버레이 표시',
    cfgPopupHint:
      '로컬 transcript.jsonl과 일치하는 사고 체인만 번역하며, 일반 클립보드 텍스트나 비밀번호는 절대 외부로 전송되지 않습니다.',
    cfgTargetLangLabel: '번역 대상 언어 (플러그인 UI 언어와 다르게 설정 가능)',
    cfgProviderLabel: '번역 엔진',
    providerOptGoogle: 'Google 무료 번역 (API 키 불필요)',
    providerOptGemini: 'Google Gemini API (정밀 기술 번역)',
    providerOptOpenai: 'OpenAI 호환 API (커스텀 / LM Studio)',
    providerOptOllama: '로컬 Ollama 모델 (완전 오프라인)',
    providerBadgeGoogle: 'Google 무료',
    providerBadgeGemini: 'Gemini API',
    providerBadgeOpenai: 'OpenAI 호환',
    providerBadgeOllama: '로컬 Ollama',
    providerBadgePassthrough: '원문',
    providerFallbackSuffix: ' · 대체',
    lblModel: '모델',
    lblGeminiKey: 'Gemini API 키',
    lblApiKey: 'API 키',
    lblApiBaseUrl: 'API 기본 URL',
    lblOllamaUrl: 'Ollama URL',
    lblClearKey: '지우기',
    keySavedMask: (m) => `저장됨: ${m} (비워두면 유지)`,
    keyInputPlaceholder: 'API 키 입력',
    envKeyDetected: '환경 변수 GEMINI_API_KEY가 감지되었습니다.',
    envOpenaiKeyDetected: '환경 변수 OPENAI_API_KEY가 감지되었습니다.',
    cfgFallbackLabel: 'API 실패 시 Google 무료 번역으로 자동 전환',
    btnTest: '연결 테스트',
    btnClearCache: '캐시 삭제',
    btnSave: '저장',
    toastEmptyInput: '먼저 텍스트를 입력하세요',
    toastReqFailed: '번역 요청 실패: ',
    toastNoTranslation: '복사할 번역이 없습니다',
    toastCopied: '번역이 복사되었습니다',
    toastCopyManual: '직접 선택하여 복사해 주세요',
    toastNoThought: '번역할 사고 블록이 없습니다',
    toastLatestFailed: '최신 사고를 불러오지 못했습니다',
    toastReadCfgFailed: '설정을 불러오지 못했습니다',
    toastKeyClearedSave: '"저장"을 누르면 저장된 키가 삭제됩니다',
    toastSaved: '설정이 저장되었습니다',
    toastSaveFailed: '저장 실패: ',
    toastCacheCleared: '번역 캐시가 삭제되었습니다',
    toastClearFailed: '캐시 삭제 실패',
    testRunning: '연결 테스트 중…',
    testSuccess: (p, ms, fb) => `테스트 성공 (${p}${fb ? ' · 대체' : ''}, ${ms} ms): `,
    testFailed: '테스트 실패: ',
  },
};

// Compact overlay + essential UI overrides for additional major Antigravity UI locales (inheriting remaining keys from English)
const COMPACT_UI_OVERRIDES = {
  es: {
    appTitle: 'Traductor de Pensamiento',
    thoughtWord: 'Pensamiento',
    translatingShort: 'Traduciendo…',
    translatingInto: (lang) => `Traduciendo a ${lang}…`,
    failedPrefix: 'Error de traducción: ',
    btnOrig: 'Original',
    btnCopy: 'Copiar',
    btnCopied: 'Copiado',
    btnPin: 'Fijar',
    btnPinned: 'Fijado',
    popupOn: 'Superposición activa',
    popupOff: 'Superposición inactiva',
    btnLatest: '⚡ Traducir último',
    followAgOption: (lang) => `🌐 Seguir Antigravity (${lang})`,
    btnCopyOut: 'Copiar',
    btnClear: 'Limpiar',
    btnTranslate: 'Traducir',
    settingsTitle: 'Ajustes',
    tipSettings: 'Ajustes',
    tipLang: 'Seleccionar idioma de traducción',
    btnClose: 'Cerrar',
    tipClose: 'Cerrar (Esc)',
    tipOrig: 'Mostrar / ocultar original',
    tipCopy: 'Copiar traducción',
    tipPin: 'Fijar en pantalla',
    cfgTargetLangLabel: 'Idioma de destino (puede diferir del idioma de la interfaz)',
    cfgProviderLabel: 'Motor de traducción',
    btnSave: 'Guardar',
  },
  fr: {
    appTitle: 'Traducteur de Pensée',
    thoughtWord: 'Réflexion',
    translatingShort: 'Traduction…',
    translatingInto: (lang) => `Traduction vers ${lang}…`,
    failedPrefix: 'Échec de traduction : ',
    btnOrig: 'Original',
    btnCopy: 'Copier',
    btnCopied: 'Copié',
    btnPin: 'Épingler',
    btnPinned: 'Épinglé',
    popupOn: 'Superposition active',
    popupOff: 'Superposition inactive',
    btnLatest: '⚡ Traduire la dernière',
    followAgOption: (lang) => `🌐 Suivre Antigravity (${lang})`,
    btnCopyOut: 'Copier',
    btnClear: 'Effacer',
    btnTranslate: 'Traduire',
    settingsTitle: 'Paramètres',
    tipSettings: 'Paramètres',
    tipLang: 'Choisir la langue de traduction',
    btnClose: 'Fermer',
    tipClose: 'Fermer (Esc)',
    tipOrig: 'Afficher / masquer l’original',
    tipCopy: 'Copier la traduction',
    tipPin: 'Épingler à l’écran',
    cfgTargetLangLabel: 'Langue cible de traduction (indépendante de l’interface)',
    cfgProviderLabel: 'Moteur de traduction',
    btnSave: 'Enregistrer',
  },
  de: {
    appTitle: 'Gedanken-Übersetzer',
    thoughtWord: 'Gedanken',
    translatingShort: 'Übersetze…',
    translatingInto: (lang) => `Übersetze ins ${lang}…`,
    failedPrefix: 'Übersetzung fehlgeschlagen: ',
    btnOrig: 'Original',
    btnCopy: 'Kopieren',
    btnCopied: 'Kopiert',
    btnPin: 'Anheften',
    btnPinned: 'Angeheftet',
    popupOn: 'Overlay aktiv',
    popupOff: 'Overlay aus',
    btnLatest: '⚡ Neueste übersetzen',
    followAgOption: (lang) => `🌐 Antigravity folgen (${lang})`,
    btnCopyOut: 'Kopieren',
    btnClear: 'Leeren',
    btnTranslate: 'Übersetzen',
    settingsTitle: 'Einstellungen',
    tipSettings: 'Einstellungen',
    tipLang: 'Übersetzungssprache wählen',
    btnClose: 'Schließen',
    tipClose: 'Schließen (Esc)',
    tipOrig: 'Original ein-/ausblenden',
    tipCopy: 'Übersetzung kopieren',
    tipPin: 'Auf dem Bildschirm anheften',
    cfgTargetLangLabel: 'Zielsprache der Übersetzung (unabhängig von der UI-Sprache)',
    cfgProviderLabel: 'Übersetzungs-Engine',
    btnSave: 'Speichern',
  },
  pt: {
    appTitle: 'Tradutor de Pensamento',
    thoughtWord: 'Pensamento',
    translatingShort: 'Traduzindo…',
    translatingInto: (lang) => `Traduzindo para ${lang}…`,
    failedPrefix: 'Falha na tradução: ',
    btnOrig: 'Original',
    btnCopy: 'Copiar',
    btnCopied: 'Copiado',
    btnPin: 'Fixar',
    btnPinned: 'Fixado',
    popupOn: 'Sobreposição ativa',
    popupOff: 'Sobreposição inativa',
    btnLatest: '⚡ Traduzir último',
    followAgOption: (lang) => `🌐 Seguir Antigravity (${lang})`,
    btnCopyOut: 'Copiar',
    btnClear: 'Limpar',
    btnTranslate: 'Traduzir',
    settingsTitle: 'Configurações',
    tipSettings: 'Configurações',
    tipLang: 'Selecionar idioma de tradução',
    btnClose: 'Fechar',
    tipClose: 'Fechar (Esc)',
    tipOrig: 'Mostrar / ocultar original',
    tipCopy: 'Copiar tradução',
    tipPin: 'Fixar na tela',
    cfgTargetLangLabel: 'Idioma de destino (pode diferir do idioma da interface)',
    cfgProviderLabel: 'Motor de tradução',
    btnSave: 'Salvar',
  },
  ru: {
    appTitle: 'Переводчик мыслей',
    thoughtWord: 'Размышление',
    translatingShort: 'Перевод…',
    translatingInto: (lang) => `Перевод на ${lang}…`,
    failedPrefix: 'Ошибка перевода: ',
    btnOrig: 'Оригинал',
    btnCopy: 'Копировать',
    btnCopied: 'Скопировано',
    btnPin: 'Закрепить',
    btnPinned: 'Закреплено',
    popupOn: 'Оверлей вкл.',
    popupOff: 'Оверлей выкл.',
    btnLatest: '⚡ Перевести последнюю',
    followAgOption: (lang) => `🌐 Язык Antigravity (${lang})`,
    btnCopyOut: 'Копировать',
    btnClear: 'Очистить',
    btnTranslate: 'Перевести',
    settingsTitle: 'Настройки',
    tipSettings: 'Настройки',
    tipLang: 'Выбрать язык перевода',
    btnClose: 'Закрыть',
    tipClose: 'Закрыть (Esc)',
    tipOrig: 'Показать / скрыть оригинал',
    tipCopy: 'Копировать перевод',
    tipPin: 'Закрепить на экране',
    cfgTargetLangLabel: 'Язык перевода (может отличаться от языка интерфейса)',
    cfgProviderLabel: 'Движок перевода',
    btnSave: 'Сохранить',
  },
  it: {
    appTitle: 'Traduttore Pensieri',
    thoughtWord: 'Pensiero',
    translatingShort: 'Traduzione…',
    btnOrig: 'Originale',
    btnCopy: 'Copia',
    btnCopied: 'Copiato',
    btnPin: 'Fissa',
    btnPinned: 'Fissato',
    btnLatest: '⚡ Traduci ultimo',
    followAgOption: (lang) => `🌐 Segui Antigravity (${lang})`,
    btnTranslate: 'Traduci',
    settingsTitle: 'Impostazioni',
    tipSettings: 'Impostazioni',
    tipLang: 'Seleziona lingua di traduzione',
    btnClose: 'Chiudi',
    tipClose: 'Chiudi (Esc)',
    btnSave: 'Salva',
  },
  vi: {
    appTitle: 'Dịch Luồng Suy Nghĩ',
    thoughtWord: 'Đã suy nghĩ',
    translatingShort: 'Đang dịch…',
    btnOrig: 'Nguyên bản',
    btnCopy: 'Sao chép',
    btnCopied: 'Đã chép',
    btnPin: 'Ghim',
    btnPinned: 'Đã ghim',
    btnLatest: '⚡ Dịch suy nghĩ mới nhất',
    followAgOption: (lang) => `🌐 Theo ngôn ngữ Antigravity (${lang})`,
    btnTranslate: 'Dịch',
    settingsTitle: 'Cài đặt',
    tipSettings: 'Cài đặt',
    tipLang: 'Chọn ngôn ngữ dịch',
    btnClose: 'Đóng',
    tipClose: 'Đóng (Esc)',
    btnSave: 'Lưu',
  },
  th: {
    appTitle: 'แปลกระบวนการคิด',
    thoughtWord: 'คิดแล้ว',
    translatingShort: 'กำลังแปล…',
    btnOrig: 'ต้นฉบับ',
    btnCopy: 'คัดลอก',
    btnCopied: 'คัดลอกแล้ว',
    btnPin: 'ปักหมุด',
    btnPinned: 'ปักหมุดแล้ว',
    btnLatest: '⚡ แปลความคิดล่าสุด',
    followAgOption: (lang) => `🌐 ตามภาษา Antigravity (${lang})`,
    btnTranslate: 'แปล',
    settingsTitle: 'การตั้งค่า',
    tipSettings: 'การตั้งค่า',
    tipLang: 'เลือกภาษาแปล',
    btnClose: 'ปิด',
    tipClose: 'ปิด (Esc)',
    btnSave: 'บันทึก',
  },
  id: {
    appTitle: 'Penerjemah Pikiran',
    thoughtWord: 'Pemikiran',
    translatingShort: 'Menerjemahkan…',
    btnOrig: 'Asli',
    btnCopy: 'Salin',
    btnCopied: 'Disalin',
    btnPin: 'Sematkan',
    btnPinned: 'Disematkan',
    btnLatest: '⚡ Terjemahkan terbaru',
    followAgOption: (lang) => `🌐 Ikuti Antigravity (${lang})`,
    btnTranslate: 'Terjemahkan',
    settingsTitle: 'Pengaturan',
    tipSettings: 'Pengaturan',
    tipLang: 'Pilih bahasa terjemahan',
    btnClose: 'Tutup',
    tipClose: 'Tutup (Esc)',
    btnSave: 'Simpan',
  },
  tr: {
    appTitle: 'Düşünce Çevirmeni',
    thoughtWord: 'Düşünce',
    translatingShort: 'Çevriliyor…',
    btnOrig: 'Orijinal',
    btnCopy: 'Kopyala',
    btnCopied: 'Kopyalandı',
    btnPin: 'Sabitle',
    btnPinned: 'Sabitlendi',
    btnLatest: '⚡ Son düşünceyi çevir',
    followAgOption: (lang) => `🌐 Antigravity dilini izle (${lang})`,
    btnTranslate: 'Çevir',
    settingsTitle: 'Ayarlar',
    tipSettings: 'Ayarlar',
    tipLang: 'Çeviri dilini seç',
    btnClose: 'Kapat',
    tipClose: 'Kapat (Esc)',
    btnSave: 'Kaydet',
  },
};

export function getUiDictionary(uiLocale) {
  const norm = normalizeLocaleCode(uiLocale) || 'en';
  if (UI_DICTIONARIES[norm]) return UI_DICTIONARIES[norm];
  const primary = norm.split('-')[0];
  if (UI_DICTIONARIES[primary]) return UI_DICTIONARIES[primary];
  if (COMPACT_UI_OVERRIDES[norm]) {
    return { ...UI_DICTIONARIES.en, ...COMPACT_UI_OVERRIDES[norm] };
  }
  if (COMPACT_UI_OVERRIDES[primary]) {
    return { ...UI_DICTIONARIES.en, ...COMPACT_UI_OVERRIDES[primary] };
  }
  return UI_DICTIONARIES.en;
}

export function formatOverlayHeaderTitle(uiLocale, resolvedTargetLang) {
  const dict = getUiDictionary(uiLocale);
  const targetInfo = getLanguageInfo(resolvedTargetLang);
  const useFullWidthParens = /^(zh|ja)\b/i.test(normalizeLocaleCode(uiLocale) || '');
  return useFullWidthParens
    ? `${dict.thoughtWord}（${targetInfo.nativeName}）`
    : `${dict.thoughtWord} (${targetInfo.nativeName})`;
}

/**
 * Produces serializable UI strings for both the web sidecar panel and the native WPF overlay.
 */
export function buildResolvedUiBundle(uiLocale, resolvedTargetLang) {
  const normUi = normalizeLocaleCode(uiLocale) || 'en';
  const normTarget = normalizeLocaleCode(resolvedTargetLang) || 'zh-TW';
  const dict = getUiDictionary(normUi);
  const detectedLangInfo = getLanguageInfo(normUi);
  const targetLangInfo = getLanguageInfo(normTarget);
  const headerTitle = formatOverlayHeaderTitle(normUi, normTarget);
  const followAgLabel = dict.followAgOption(detectedLangInfo.nativeName);

  return {
    uiLocale: normUi,
    uiLanguageName: detectedLangInfo.nativeName,
    resolvedTargetLang: normTarget,
    targetLanguageName: targetLangInfo.nativeName,
    targetIsRtl: isRtlLanguage(normTarget),
    overlay: {
      headerTitle,
      followAgLabel,
      translatingShort: dict.translatingShort,
      translatingBody: dict.translatingInto(targetLangInfo.nativeName),
      failedPrefix: dict.failedPrefix,
      btnOrig: dict.btnOrig,
      btnCopy: dict.btnCopy,
      btnCopied: dict.btnCopied,
      btnPin: dict.btnPin,
      btnPinned: dict.btnPinned,
      tipFontDown: dict.tipFontDown,
      tipFontUp: dict.tipFontUp,
      tipOrig: dict.tipOrig,
      tipCopy: dict.tipCopy,
      tipPin: dict.tipPin,
      tipLang: dict.tipLang,
      tipClose: dict.tipClose || dict.btnClose,
      rtl: isRtlLanguage(normTarget),
    },
    panel: {
      appTitle: dict.appTitle,
      popupOn: dict.popupOn,
      popupOff: dict.popupOff,
      tipPopupBadge: dict.tipPopupBadge,
      btnLatest: dict.btnLatest,
      tipLatest: dict.tipLatest,
      tipSettings: dict.tipSettings,
      followAgLabel,
      btnCopyOut: dict.btnCopyOut,
      placeholderBody: dict.placeholderBody,
      translatingBody: dict.translatingInto(targetLangInfo.nativeName),
      failedPrefix: dict.failedPrefix,
      sourceTitle: dict.sourceTitle,
      btnClear: dict.btnClear,
      inputPlaceholder: dict.inputPlaceholder,
      shortcutHint: dict.shortcutHint,
      btnTranslate: dict.btnTranslate,
      settingsTitle: dict.settingsTitle,
      btnClose: dict.btnClose,
      cfgPopupLabel: dict.cfgPopupLabel,
      cfgPopupHint: dict.cfgPopupHint,
      cfgTargetLangLabel: dict.cfgTargetLangLabel,
      cfgProviderLabel: dict.cfgProviderLabel,
      providerOptGoogle: dict.providerOptGoogle,
      providerOptGemini: dict.providerOptGemini,
      providerOptOpenai: dict.providerOptOpenai,
      providerOptOllama: dict.providerOptOllama,
      providerBadges: {
        google_free: dict.providerBadgeGoogle,
        gemini: dict.providerBadgeGemini,
        openai: dict.providerBadgeOpenai,
        ollama: dict.providerBadgeOllama,
        passthrough: dict.providerBadgePassthrough,
      },
      providerFallbackSuffix: dict.providerFallbackSuffix,
      lblModel: dict.lblModel,
      lblGeminiKey: dict.lblGeminiKey,
      lblApiKey: dict.lblApiKey,
      lblApiBaseUrl: dict.lblApiBaseUrl,
      lblOllamaUrl: dict.lblOllamaUrl,
      lblClearKey: dict.lblClearKey,
      keySavedMaskSample: dict.keySavedMask('••••'),
      keyInputPlaceholder: dict.keyInputPlaceholder,
      envKeyDetected: dict.envKeyDetected,
      envOpenaiKeyDetected: dict.envOpenaiKeyDetected,
      cfgFallbackLabel: dict.cfgFallbackLabel,
      btnTest: dict.btnTest,
      btnClearCache: dict.btnClearCache,
      btnSave: dict.btnSave,
      toastEmptyInput: dict.toastEmptyInput,
      toastReqFailed: dict.toastReqFailed,
      toastNoTranslation: dict.toastNoTranslation,
      toastCopied: dict.toastCopied,
      toastCopyManual: dict.toastCopyManual,
      toastNoThought: dict.toastNoThought,
      toastLatestFailed: dict.toastLatestFailed,
      toastReadCfgFailed: dict.toastReadCfgFailed,
      toastKeyClearedSave: dict.toastKeyClearedSave,
      toastSaved: dict.toastSaved,
      toastSaveFailed: dict.toastSaveFailed,
      toastCacheCleared: dict.toastCacheCleared,
      toastClearFailed: dict.toastClearFailed,
      testRunning: dict.testRunning,
      testFailed: dict.testFailed,
    },
  };
}
