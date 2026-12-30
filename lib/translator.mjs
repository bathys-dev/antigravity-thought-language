import { makeCacheKey } from './cache.mjs';
import { resolveApiKey } from './config.mjs';

const GOOGLE_FREE_URL = 'https://translate.googleapis.com/translate_a/single';
const GOOGLE_429_COOLDOWN_MS = 5 * 60 * 1000;

let googleCooldownUntil = 0;

export function resetProviderCooldowns() {
  googleCooldownUntil = 0;
}

export function getGoogleCooldownRemainingMs() {
  return Math.max(0, googleCooldownUntil - Date.now());
}

/**
 * Detects whether text is already predominantly Chinese so we avoid unnecessary
 * translation round-trips when the source is already in Chinese.
 */
export function isMostlyChinese(text) {
  const s = String(text ?? '');
  const cjk = (s.match(/[\u4e00-\u9fff\u3400-\u4dbf]/g) || []).length;
  const latin = (s.match(/[A-Za-z]/g) || []).length;
  if (cjk === 0) return false;
  if (latin === 0) return true;
  return cjk / (cjk + latin) >= 0.45;
}

function stripCodeForMetrics(text) {
  return String(text ?? '')
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/`[^`\n]+`/g, ' ')
    .replace(/https?:\/\/[^\s)>"']+/g, ' ')
    .replace(/\b[A-Za-z]:\\[^\s"'`<>|]+/g, ' ');
}

/**
 * Rejects degraded/half-translated outputs (e.g., Google gtx returning raw English
 * paragraphs or leaving trailing sentences untranslated) so corrupted translations
 * are NEVER silently cached.
 */
export function validateTranslationQuality(original, translated) {
  const origClean = stripCodeForMetrics(original).trim();
  const transClean = stripCodeForMetrics(translated).trim();

  if (!transClean) {
    return { ok: false, reason: '翻譯結果為空' };
  }

  const origLatin = (origClean.match(/[A-Za-z]/g) || []).length;
  if (origLatin < 35) {
    return { ok: true };
  }

  const transCjk = (transClean.match(/[\u4e00-\u9fff\u3400-\u4dbf]/g) || []).length;
  const transLatin = (transClean.match(/[A-Za-z]/g) || []).length;

  // 1. Almost no Chinese characters despite substantial English input
  if (transCjk < 4 || (transLatin > 40 && transCjk / (transCjk + transLatin) < 0.15)) {
    return { ok: false, reason: '翻譯疑似未生效（中文比例過低）' };
  }

  // 2. Detects an entire untranslated English prose sentence (>= 8 consecutive words)
  const untranslatedRun = transClean.match(
    /\b[A-Za-z][A-Za-z'-]*(?:\s+[A-Za-z][A-Za-z'-]*){7,}\b/,
  );
  if (untranslatedRun) {
    return {
      ok: false,
      reason: `翻譯不完整（殘留未翻譯英文長句：${untranslatedRun[0].slice(0, 40)}…）`,
    };
  }

  return { ok: true };
}

/**
 * Protects fenced code, inline code, URLs, and absolute paths from being mangled
 * by non-LLM machine translators.
 */
export function protectCodeTokens(text) {
  const tokens = [];
  const stash = (match) => {
    const idx = tokens.length;
    tokens.push(match);
    return `ZXQ${idx}QXZ`;
  };

  let out = String(text ?? '');
  out = out.replace(/```[\s\S]*?```/g, stash);
  out = out.replace(/`[^`\n]+`/g, stash);
  out = out.replace(/https?:\/\/[^\s)>"']+/g, stash);
  out = out.replace(/\b[A-Za-z]:\\[^\s"'`<>|]+/g, stash);

  return { masked: out, tokens };
}

export function restoreCodeTokens(text, tokens) {
  if (!tokens.length) return String(text ?? '');
  return String(text ?? '').replace(/ZXQ\s*(\d+)\s*QXZ/gi, (whole, numStr) => {
    const idx = Number(numStr);
    return Number.isInteger(idx) && idx >= 0 && idx < tokens.length ? tokens[idx] : whole;
  });
}

export function splitIntoChunks(text, maxChars = 900) {
  const normalized = String(text ?? '').replace(/\r\n/g, '\n').trim();
  if (!normalized) return [];
  if (normalized.length <= maxChars) return [normalized];

  const paragraphs = normalized.split(/\n{2,}/);
  const chunks = [];
  let current = '';

  const flush = () => {
    if (current.trim()) chunks.push(current.trim());
    current = '';
  };

  for (const para of paragraphs) {
    if (para.length > maxChars) {
      flush();
      const sentences = para.split(/(?<=[.!?。！？])\s+/);
      for (const sent of sentences) {
        if (!sent) continue;
        if (sent.length > maxChars) {
          flush();
          for (let i = 0; i < sent.length; i += maxChars) {
            chunks.push(sent.slice(i, i + maxChars));
          }
        } else if ((current ? current.length + 1 : 0) + sent.length > maxChars) {
          flush();
          current = sent;
        } else {
          current = current ? `${current} ${sent}` : sent;
        }
      }
      flush();
    } else if ((current ? current.length + 2 : 0) + para.length > maxChars) {
      flush();
      current = para;
    } else {
      current = current ? `${current}\n\n${para}` : para;
    }
  }
  flush();
  return chunks;
}

export function buildSystemPrompt(targetLang, customPrompt = '') {
  const langLabel =
    targetLang === 'zh-CN' ? '簡體中文（中國大陸技術用語）' : '繁體中文（台灣技術用語）';
  const base = [
    `你是專業的軟體工程與 AI 代理思維鏈摘要翻譯助手。請將使用者提供的英文思維鏈摘要精準翻譯為自然、流暢的${langLabel}。`,
    '規則：',
    '1. 保留程式碼、檔案路徑、指令、工具名稱、API 與設定鍵名原文（例如 `hooks.json`、`PostInvocation`、`SidecarApp`），勿強行音譯。',
    '2. 維持原本的段落結構與邏輯順序，語氣簡潔客觀。',
    '3. 僅輸出翻譯後的中文內容，不要附加前言、解釋、標籤或外層引號。',
  ].join('\n');
  return customPrompt ? `${base}\n\n額外指示：\n${customPrompt}` : base;
}

async function fetchJsonWithTimeout(url, init, timeoutMs = 15000) {
  const controller = new AbortController();
  const timer = setTimeout(
    () => controller.abort(new Error(`Timeout after ${timeoutMs}ms`)),
    timeoutMs,
  );
  try {
    const res = await fetch(url, { ...init, signal: controller.signal });
    const raw = await res.text();
    if (!res.ok) {
      const err = new Error(`HTTP ${res.status}: ${raw.slice(0, 180)}`);
      err.status = res.status;
      throw err;
    }
    try {
      return JSON.parse(raw);
    } catch {
      const err = new Error(`Non-JSON response (HTTP ${res.status}): ${raw.slice(0, 120)}`);
      err.status = res.status;
      throw err;
    }
  } finally {
    clearTimeout(timer);
  }
}

export function parseGoogleFreeResponse(data) {
  if (!Array.isArray(data) || !Array.isArray(data[0])) {
    throw new Error('Unexpected Google Translate response shape');
  }
  return data[0]
    .map((seg) => (Array.isArray(seg) && typeof seg[0] === 'string' ? seg[0] : ''))
    .join('')
    .trim();
}

async function callGoogleSingle(chunk, sl, targetLang, timeoutMs) {
  const url = `${GOOGLE_FREE_URL}?client=gtx&sl=${encodeURIComponent(sl)}&tl=${encodeURIComponent(targetLang)}&dt=t`;
  const body = new URLSearchParams({ q: chunk }).toString();
  try {
    const data = await fetchJsonWithTimeout(
      url,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8',
          'User-Agent': 'Mozilla/5.0',
        },
        body,
      },
      timeoutMs,
    );
    return parseGoogleFreeResponse(data);
  } catch (err) {
    if (err?.status === 429 || /HTTP 429/i.test(String(err?.message))) {
      googleCooldownUntil = Date.now() + GOOGLE_429_COOLDOWN_MS;
    }
    throw err;
  }
}

export async function translateWithGoogleFree(text, targetLang = 'zh-TW', timeoutMs = 12000) {
  if (Date.now() < googleCooldownUntil) {
    const secs = Math.ceil((googleCooldownUntil - Date.now()) / 1000);
    const err = new Error(
      `Google 免費翻譯限流冷卻中（剩餘約 ${secs} 秒）；請稍候自動恢復，或於設定改用 Google Gemini API`,
    );
    err.status = 429;
    throw err;
  }

  const { masked, tokens } = protectCodeTokens(text);
  // Explicitly use sl=en for predominantly English input so gtx never misdetects language
  const sl = isMostlyChinese(masked) ? 'auto' : 'en';
  const chunks = splitIntoChunks(masked, 900);
  const translatedChunks = [];

  for (const chunk of chunks) {
    let out = await callGoogleSingle(chunk, sl, targetLang, timeoutMs);
    const check = validateTranslationQuality(chunk, out);

    // If gtx dropped a trailing sentence on a multi-sentence chunk, retry sentence-by-sentence
    if (!check.ok && chunk.includes('. ')) {
      const sentences = chunk.split(/(?<=[.!?])\s+/).filter(Boolean);
      if (sentences.length > 1) {
        const retried = [];
        for (const sent of sentences) {
          retried.push(await callGoogleSingle(sent, sl, targetLang, timeoutMs));
        }
        out = retried.join('');
      }
    }
    translatedChunks.push(out);
  }

  const restored = restoreCodeTokens(translatedChunks.join('\n\n'), tokens).trim();
  const finalCheck = validateTranslationQuality(text, restored);
  if (!finalCheck.ok) {
    throw new Error(`Google 翻譯品質異常：${finalCheck.reason}`);
  }
  return restored;
}

export async function translateWithGemini(text, cfg, timeoutMs = 15000) {
  const apiKey = resolveApiKey(cfg, 'gemini');
  if (!apiKey) {
    throw new Error('未設定 Gemini API Key（可在面板設定或設定環境變數 GEMINI_API_KEY）');
  }
  const model = cfg.gemini.model || 'gemini-2.5-flash-lite';
  const baseUrl = (cfg.gemini.baseUrl || 'https://generativelanguage.googleapis.com').replace(
    /\/+$/,
    '',
  );
  const url = `${baseUrl}/v1beta/models/${encodeURIComponent(model)}:generateContent`;

  const payload = {
    systemInstruction: {
      parts: [{ text: buildSystemPrompt(cfg.targetLang, cfg.customPrompt) }],
    },
    contents: [
      {
        role: 'user',
        parts: [{ text }],
      },
    ],
    generationConfig: {
      temperature: 0.1,
    },
  };

  const data = await fetchJsonWithTimeout(
    url,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': apiKey,
      },
      body: JSON.stringify(payload),
    },
    timeoutMs,
  );

  const parts = data?.candidates?.[0]?.content?.parts;
  const out = Array.isArray(parts)
    ? parts
        .map((p) => (typeof p?.text === 'string' ? p.text : ''))
        .join('')
        .trim()
    : '';
  if (!out) {
    throw new Error('Gemini API 回傳空白翻譯內容');
  }
  return out;
}

export async function translateWithOpenAI(text, cfg, timeoutMs = 15000) {
  const apiKey = resolveApiKey(cfg, 'openai');
  const baseUrl = (cfg.openai.baseUrl || 'https://api.openai.com/v1').replace(/\/+$/, '');
  const isLocal = /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(?::\d+)?/i.test(baseUrl);
  if (!apiKey && !isLocal) {
    throw new Error('未設定 OpenAI 相容 API Key（可在面板設定或設定環境變數 OPENAI_API_KEY）');
  }
  const model = cfg.openai.model || 'gpt-4o-mini';
  const url = `${baseUrl}/chat/completions`;

  const headers = { 'Content-Type': 'application/json' };
  if (apiKey) headers.Authorization = `Bearer ${apiKey}`;

  const data = await fetchJsonWithTimeout(
    url,
    {
      method: 'POST',
      headers,
      body: JSON.stringify({
        model,
        temperature: 0.1,
        messages: [
          { role: 'system', content: buildSystemPrompt(cfg.targetLang, cfg.customPrompt) },
          { role: 'user', content: text },
        ],
      }),
    },
    timeoutMs,
  );

  const out = data?.choices?.[0]?.message?.content?.trim() || '';
  if (!out) {
    throw new Error('OpenAI 相容 API 回傳空白翻譯內容');
  }
  return out;
}

export async function translateWithOllama(text, cfg, timeoutMs = 20000) {
  const baseUrl = (cfg.ollama.baseUrl || 'http://127.0.0.1:11434').replace(/\/+$/, '');
  const model = cfg.ollama.model || 'qwen2.5:7b';
  const url = `${baseUrl}/api/chat`;

  const data = await fetchJsonWithTimeout(
    url,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model,
        stream: false,
        options: { temperature: 0.1 },
        messages: [
          { role: 'system', content: buildSystemPrompt(cfg.targetLang, cfg.customPrompt) },
          { role: 'user', content: text },
        ],
      }),
    },
    timeoutMs,
  );

  const out = data?.message?.content?.trim() || '';
  if (!out) {
    throw new Error('Ollama 回傳空白翻譯內容');
  }
  return out;
}

export function activeModelForConfig(cfg) {
  if (cfg.provider === 'gemini') return cfg.gemini.model;
  if (cfg.provider === 'openai') return cfg.openai.model;
  if (cfg.provider === 'ollama') return cfg.ollama.model;
  return '';
}

export function cacheKeyForConfig(text, cfg) {
  return makeCacheKey({
    text,
    targetLang: cfg.targetLang,
    provider: cfg.provider,
    model: activeModelForConfig(cfg),
    customPrompt: cfg.customPrompt,
  });
}

/**
 * Translates an English thought summary into Chinese using ONLY Google or
 * user-explicitly-configured providers (zero third-party public services).
 * Validates translation completeness before caching.
 */
export async function translateThought(text, cfg, options = {}) {
  const {
    cache = null,
    force = false,
    timeoutMs = 15000,
    providerImpls = null,
  } = options;

  const clean = String(text ?? '').trim();
  if (!clean) {
    return { translated: '', provider: 'empty', cached: false };
  }

  if (!force && isMostlyChinese(clean)) {
    return {
      translated: clean,
      provider: 'passthrough',
      model: '',
      targetLang: cfg.targetLang,
      cached: false,
    };
  }

  const key = cacheKeyForConfig(clean, cfg);
  if (!force && cache) {
    const hit = cache.get(key);
    if (hit && validateTranslationQuality(clean, hit.translated).ok) {
      return { ...hit, cached: true };
    }
  }

  const impls = {
    google_free: (t, c, ms) => translateWithGoogleFree(t, c.targetLang, ms),
    gemini: (t, c, ms) => translateWithGemini(t, c, ms),
    openai: (t, c, ms) => translateWithOpenAI(t, c, ms),
    ollama: (t, c, ms) => translateWithOllama(t, c, ms),
    ...(providerImpls || {}),
  };

  const primary = cfg.provider || 'google_free';
  const primaryModel = activeModelForConfig(cfg);

  const attemptProvider = async (providerName) => {
    const fn = impls[providerName];
    if (!fn) throw new Error(`Unknown provider: ${providerName}`);
    const translated = await fn(clean, cfg, timeoutMs);
    const check = validateTranslationQuality(clean, translated);
    if (!check.ok) {
      throw new Error(check.reason);
    }
    return translated;
  };

  try {
    const translated = await attemptProvider(primary);
    const result = {
      translated,
      provider: primary,
      model: primaryModel,
      targetLang: cfg.targetLang,
      ts: Date.now(),
      fallbackFrom: '',
      cached: false,
    };
    if (cache) cache.set(key, result);
    return result;
  } catch (primaryErr) {
    // Only fall back from custom LLM providers to Google Free (never any third-party service)
    if (primary !== 'google_free' && cfg.fallbackToGoogleFree) {
      const translated = await attemptProvider('google_free');
      const result = {
        translated,
        provider: 'google_free',
        model: '',
        targetLang: cfg.targetLang,
        ts: Date.now(),
        fallbackFrom: primary,
        warning: primaryErr?.message || String(primaryErr),
        cached: false,
      };
      if (cache) {
        const fbKey = makeCacheKey({
          text: clean,
          targetLang: cfg.targetLang,
          provider: 'google_free',
        });
        cache.set(fbKey, result);
      }
      return result;
    }

    throw primaryErr;
  }
}
