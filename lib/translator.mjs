import { makeCacheKey } from './cache.mjs';
import { resolveApiKey } from './config.mjs';
import {
  detectAntigravityLocale,
  getTargetLanguagePromptLabel,
  normalizeLocaleCode,
  resolveTargetLang,
} from './languages.mjs';

const GOOGLE_FREE_URL = 'https://translate.googleapis.com/translate_a/single';

export function resetProviderCooldowns() {
  // No artificial software cooldown lockouts in pure manual on-demand mode
}

export function getGoogleCooldownRemainingMs() {
  return 0;
}

/**
 * Detects whether text is already predominantly Chinese.
 */
export function isMostlyChinese(text) {
  const s = String(text ?? '');
  const cjk = (s.match(/[\u4e00-\u9fff\u3400-\u4dbf]/g) || []).length;
  const latin = (s.match(/[A-Za-z]/g) || []).length;
  if (cjk === 0) return false;
  if (latin === 0) return true;
  return cjk / (cjk + latin) >= 0.45;
}

export function isMostlyEnglishAscii(text) {
  const s = stripCodeForMetrics(text);
  const latin = (s.match(/[A-Za-z]/g) || []).length;
  const nonAscii = (s.match(/[^\x00-\x7F]/g) || []).length;
  if (latin === 0) return false;
  return latin / (latin + nonAscii) >= 0.88;
}

export function isAlreadyInTargetLang(text, targetLang) {
  const norm = normalizeLocaleCode(targetLang) || 'zh-TW';
  const s = stripCodeForMetrics(text);
  const latin = (s.match(/[A-Za-z]/g) || []).length;

  if (norm === 'en') {
    return isMostlyEnglishAscii(s);
  }
  if (norm === 'zh-TW') {
    const kana = (s.match(/[\u3040-\u30ff]/g) || []).length;
    return kana === 0 && isMostlyChinese(s);
  }
  if (norm === 'ja') {
    const kana = (s.match(/[\u3040-\u30ff]/g) || []).length;
    const jp = (s.match(/[\u3040-\u30ff\u4e00-\u9fff]/g) || []).length;
    return kana >= 4 && jp / Math.max(1, jp + latin) >= 0.45;
  }
  if (norm === 'ko') {
    const hangul = (s.match(/[\uac00-\ud7af]/g) || []).length;
    return hangul >= 4 && hangul / Math.max(1, hangul + latin) >= 0.45;
  }
  return false;
}

function stripCodeForMetrics(text) {
  return String(text ?? '')
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/`[^`\n]+`/g, ' ')
    .replace(/https?:\/\/[^\s)>"']+/g, ' ')
    .replace(/\b[A-Za-z]:\\[^\s"'`<>|]+/g, ' ');
}

const NON_LATIN_SCRIPT_REGEX = {
  zh: /[\u4e00-\u9fff\u3400-\u4dbf]/g,
  ja: /[\u3040-\u30ff\u4e00-\u9fff]/g,
  ko: /[\uac00-\ud7af\u3130-\u318f\u4e00-\u9fff]/g,
  ru: /[\u0400-\u04ff]/g,
  uk: /[\u0400-\u04ff]/g,
  bg: /[\u0400-\u04ff]/g,
  sr: /[\u0400-\u04ff]/g,
  ar: /[\u0600-\u06ff]/g,
  fa: /[\u0600-\u06ff]/g,
  ur: /[\u0600-\u06ff]/g,
  he: /[\u0590-\u05ff]/g,
  th: /[\u0e00-\u0e7f]/g,
  hi: /[\u0900-\u097f]/g,
  bn: /[\u0980-\u09ff]/g,
  ta: /[\u0b80-\u0bff]/g,
  te: /[\u0c00-\u0c7f]/g,
  el: /[\u0370-\u03ff]/g,
};

/**
 * Multi-language translation completeness validator.
 * Rejects empty, untranslated, or half-translated outputs across all scripts
 * (CJK, Japanese, Korean, Cyrillic, Arabic, Indic, Thai, Greek, and Latin languages)
 * so degraded responses are NEVER cached.
 */
export function validateTranslationQuality(original, translated, targetLang = 'zh-TW') {
  const origClean = stripCodeForMetrics(original).trim();
  const transClean = stripCodeForMetrics(translated).trim();

  if (!transClean) {
    return { ok: false, reason: '翻譯結果為空 (Empty translation)' };
  }

  const normLang = normalizeLocaleCode(targetLang) || 'zh-TW';
  if (normLang === 'en') {
    return { ok: true };
  }

  const origLatin = (origClean.match(/[A-Za-z]/g) || []).length;
  if (origLatin < 35) {
    return { ok: true };
  }

  // 1. Non-Latin target script presence check
  const primaryLang = normLang.split('-')[0].toLowerCase();
  const scriptRe = NON_LATIN_SCRIPT_REGEX[primaryLang];
  if (scriptRe) {
    const scriptHits = (transClean.match(scriptRe) || []).length;
    const transLatin = (transClean.match(/[A-Za-z]/g) || []).length;
    if (scriptHits < 4 || (transLatin > 45 && scriptHits / (scriptHits + transLatin) < 0.14)) {
      return { ok: false, reason: '翻譯疑似未生效（目標語言字元比例過低）' };
    }
  } else {
    // Latin-script target language (es, fr, de, pt, it, vi, id, tr, nl, pl, etc.):
    // reject if >= 68% of >=4-letter English source words remained identical,
    // or if high-frequency uniquely-English stopwords dominate the output.
    const origWords = origClean.toLowerCase().match(/\b[a-z]{4,}\b/g) || [];
    if (origWords.length >= 10) {
      const transWordSet = new Set(transClean.toLowerCase().match(/\b[a-z]{4,}\b/g) || []);
      let sameCount = 0;
      for (const w of origWords) {
        if (transWordSet.has(w)) sameCount += 1;
      }
      if (sameCount / origWords.length >= 0.68) {
        return { ok: false, reason: '翻譯疑似未生效（原文未轉換為目標語言）' };
      }
    }
    const enStopHits = (
      transClean.match(
        /\b(the|and|with|without|across|before|after|whether|through|against|between)\b/gi,
      ) || []
    ).length;
    if (enStopHits >= 3) {
      return { ok: false, reason: '翻譯疑似未生效（輸出仍為英文語句）' };
    }
  }

  // 2. Universal half-translation detector: checks if any 8-word contiguous English run
  // from the original text leaked verbatim into the translated output.
  const normTrans = transClean.toLowerCase().replace(/\s+/g, ' ');
  const origTokens = origClean.match(/[A-Za-z][A-Za-z'-]*/g) || [];
  if (origTokens.length >= 8) {
    const origNorm = origClean.toLowerCase().replace(/\s+/g, ' ');
    const runRe = /\b[a-z][a-z'-]*(?:\s+[a-z][a-z'-]*){7}\b/g;
    let m = runRe.exec(origNorm);
    while (m) {
      const phrase = m[0];
      if (normTrans.includes(phrase)) {
        return {
          ok: false,
          reason: `翻譯不完整（殘留未翻譯英文長句：${phrase.slice(0, 40)}…）`,
        };
      }
      // Step forward by ~3 words to scan the whole text efficiently
      runRe.lastIndex = m.index + Math.max(4, phrase.indexOf(' ') + 1);
      m = runRe.exec(origNorm);
    }
  }

  // For non-Latin scripts, also catch any newly hallucinated/untranslated >=8-word raw English sentence
  if (scriptRe) {
    const rawEnRun = transClean.match(
      /\b[A-Za-z][A-Za-z'-]*(?:\s+[A-Za-z][A-Za-z'-]*){7,}\b/,
    );
    if (rawEnRun) {
      return {
        ok: false,
        reason: `翻譯不完整（殘留未翻譯英文長句：${rawEnRun[0].slice(0, 40)}…）`,
      };
    }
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
  const langLabel = getTargetLanguagePromptLabel(targetLang);
  const base = [
    `You are an expert software engineering and AI agent reasoning translator. Translate the user's thought summary accurately into natural, fluent ${langLabel}.`,
    'Rules:',
    '1. Preserve inline code, code blocks, file paths, CLI commands, tool names, API identifiers, and config keys verbatim (e.g. `hooks.json`, `PostInvocation`, `SidecarApp`).',
    '2. Keep the original paragraph structure, logical sequence, and concise objective technical tone.',
    '3. Output ONLY the translated content with no preamble, explanation, labels, or surrounding quotes.',
  ].join('\n');
  return customPrompt ? `${base}\n\nAdditional instructions:\n${customPrompt}` : base;
}

function sanitizeHttpErrorSnippet(status, raw, uiLocale = '') {
  const isZhTw = /^zh-(tw|hk|mo|hant)/i.test(uiLocale);
  const isZh = /^zh/i.test(uiLocale);
  if (status === 429) {
    if (isZhTw) {
      return 'HTTP 429：Google 免費翻譯短時間內請求次數達上限，請稍候幾秒再試（或於側邊欄設定改用 Gemini API / 本地 Ollama）。';
    }
    if (isZh) {
      return 'HTTP 429：Google 免费翻译短时间内请求次数达上限，请稍候几秒再试（或于侧边栏设置改用 Gemini API / 本地 Ollama）。';
    }
    return 'HTTP 429: Google Translate rate limit reached. Please wait a few seconds and try again (or configure Gemini API / local Ollama in Settings).';
  }
  const stripped = String(raw ?? '')
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<script[\s\S]*?<\/script>/gi, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  return `HTTP ${status}: ${(stripped || 'Request failed').slice(0, 160)}`;
}

async function fetchJsonWithTimeout(url, init, timeoutMs = 15000, uiLocale = '') {
  const controller = new AbortController();
  const timer = setTimeout(
    () => controller.abort(new Error(`Timeout after ${timeoutMs}ms`)),
    timeoutMs,
  );
  try {
    const res = await fetch(url, { ...init, signal: controller.signal });
    const raw = await res.text();
    if (!res.ok) {
      const err = new Error(sanitizeHttpErrorSnippet(res.status, raw, uiLocale));
      err.status = res.status;
      throw err;
    }
    try {
      return JSON.parse(raw);
    } catch {
      const err = new Error(`Non-JSON response (HTTP ${res.status})`);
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

async function sleepMs(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function callGoogleSingle(chunk, sl, targetLang, timeoutMs, uiLocale = '') {
  const url = `${GOOGLE_FREE_URL}?client=gtx&sl=${encodeURIComponent(sl)}&tl=${encodeURIComponent(targetLang)}&dt=t`;
  const body = new URLSearchParams({ q: chunk }).toString();
  const data = await fetchJsonWithTimeout(
    url,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded;charset=UTF-8',
        'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      },
      body,
    },
    timeoutMs,
    uiLocale,
  );
  return parseGoogleFreeResponse(data);
}

export async function translateWithGoogleFree(
  text,
  targetLang = 'zh-TW',
  timeoutMs = 12000,
  uiLocale = '',
) {
  const resolvedTl = normalizeLocaleCode(targetLang) || 'zh-TW';
  const { masked, tokens } = protectCodeTokens(text);
  // Explicitly use sl=en for predominantly English ASCII input so gtx never misdetects language
  const sl = isMostlyEnglishAscii(masked) && resolvedTl !== 'en' ? 'en' : 'auto';
  // POST supports large bodies (~3600 chars per request), avoiding multi-chunk request bursts that trigger HTTP 429
  const chunks = splitIntoChunks(masked, 3600);
  const translatedChunks = [];
  const sentenceJoinSep = /^(zh|ja|th)\b/i.test(resolvedTl) ? '' : ' ';

  for (let i = 0; i < chunks.length; i += 1) {
    if (i > 0) {
      await sleepMs(180);
    }
    const chunk = chunks[i];
    let out = await callGoogleSingle(chunk, sl, resolvedTl, timeoutMs, uiLocale);
    const check = validateTranslationQuality(chunk, out, resolvedTl);

    // If a very long chunk dropped a trailing paragraph/sentence, retry in at most 2 halves (never an N-sentence burst)
    if (!check.ok && chunk.length > 600) {
      const halves = splitIntoChunks(chunk, Math.ceil(chunk.length / 2) + 80);
      if (halves.length > 1 && halves.length <= 3) {
        const retried = [];
        for (const half of halves) {
          await sleepMs(180);
          retried.push(await callGoogleSingle(half, sl, resolvedTl, timeoutMs, uiLocale));
        }
        out = retried.join(sentenceJoinSep);
      }
    }
    translatedChunks.push(out);
  }

  const restored = restoreCodeTokens(translatedChunks.join('\n\n'), tokens).trim();
  const finalCheck = validateTranslationQuality(text, restored, resolvedTl);
  if (!finalCheck.ok) {
    throw new Error(`Google Translate quality check failed: ${finalCheck.reason}`);
  }
  return restored;
}

export async function translateWithGemini(text, cfg, timeoutMs = 15000, uiLocale = '') {
  const apiKey = resolveApiKey(cfg, 'gemini');
  const isZh = /^zh/i.test(uiLocale || cfg?.targetLang || '');
  if (!apiKey) {
    throw new Error(
      isZh
        ? '未設定 Gemini API Key（可在設定面板填入或設定環境變數 GEMINI_API_KEY）'
        : 'Missing Gemini API Key (configure it in Settings or set GEMINI_API_KEY)',
    );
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
    uiLocale,
  );

  const parts = data?.candidates?.[0]?.content?.parts;
  const out = Array.isArray(parts)
    ? parts
        .map((p) => (typeof p?.text === 'string' ? p.text : ''))
        .join('')
        .trim()
    : '';
  if (!out) {
    throw new Error(isZh ? 'Gemini API 回傳空白翻譯內容' : 'Gemini API returned empty translation');
  }
  return out;
}

export async function translateWithOpenAI(text, cfg, timeoutMs = 15000, uiLocale = '') {
  const apiKey = resolveApiKey(cfg, 'openai');
  const baseUrl = (cfg.openai.baseUrl || 'https://api.openai.com/v1').replace(/\/+$/, '');
  const isLocal = /^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])(?::\d+)?/i.test(baseUrl);
  const isZh = /^zh/i.test(uiLocale || cfg?.targetLang || '');
  if (!apiKey && !isLocal) {
    throw new Error(
      isZh
        ? '未設定 OpenAI 相容 API Key（可在設定面板填入或設定環境變數 OPENAI_API_KEY）'
        : 'Missing OpenAI-compatible API Key (configure it in Settings or set OPENAI_API_KEY)',
    );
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
    uiLocale,
  );

  const out = data?.choices?.[0]?.message?.content?.trim() || '';
  if (!out) {
    throw new Error(
      isZh ? 'OpenAI 相容 API 回傳空白翻譯內容' : 'OpenAI-compatible API returned empty translation',
    );
  }
  return out;
}

export async function translateWithOllama(text, cfg, timeoutMs = 20000, uiLocale = '') {
  const isZh = /^zh/i.test(uiLocale || cfg?.targetLang || '');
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
    uiLocale,
  );

  const out = data?.message?.content?.trim() || '';
  if (!out) {
    throw new Error(isZh ? 'Ollama 回傳空白翻譯內容' : 'Ollama returned empty translation');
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
    uiLocale = '',
    resolvedTargetLang = '',
  } = options;

  const clean = String(text ?? '').trim();
  if (!clean) {
    return { translated: '', provider: 'empty', cached: false };
  }

  const effectiveTargetLang =
    normalizeLocaleCode(resolvedTargetLang) ||
    resolveTargetLang(cfg?.targetLang, uiLocale || detectAntigravityLocale());
  const effectiveCfg = { ...cfg, targetLang: effectiveTargetLang };

  if (!force && isAlreadyInTargetLang(clean, effectiveTargetLang)) {
    return {
      translated: clean,
      provider: 'passthrough',
      model: '',
      targetLang: effectiveTargetLang,
      cached: false,
    };
  }

  const key = cacheKeyForConfig(clean, effectiveCfg);
  if (!force && cache) {
    const hit = cache.get(key);
    if (hit && validateTranslationQuality(clean, hit.translated, effectiveTargetLang).ok) {
      return { ...hit, cached: true };
    }
  }

  const impls = {
    google_free: (t, c, ms) => translateWithGoogleFree(t, c.targetLang, ms, uiLocale),
    gemini: (t, c, ms) => translateWithGemini(t, c, ms, uiLocale),
    openai: (t, c, ms) => translateWithOpenAI(t, c, ms, uiLocale),
    ollama: (t, c, ms) => translateWithOllama(t, c, ms, uiLocale),
    ...(providerImpls || {}),
  };

  const primary = effectiveCfg.provider || 'google_free';
  const primaryModel = activeModelForConfig(effectiveCfg);

  const attemptProvider = async (providerName) => {
    const fn = impls[providerName];
    if (!fn) throw new Error(`Unknown provider: ${providerName}`);
    const translated = await fn(clean, effectiveCfg, timeoutMs);
    const check = validateTranslationQuality(clean, translated, effectiveTargetLang);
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
      targetLang: effectiveTargetLang,
      ts: Date.now(),
      fallbackFrom: '',
      cached: false,
    };
    if (cache) cache.set(key, result);
    return result;
  } catch (primaryErr) {
    // Only fall back from custom LLM providers to Google Free (never any third-party service)
    if (primary !== 'google_free' && effectiveCfg.fallbackToGoogleFree) {
      const translated = await attemptProvider('google_free');
      const result = {
        translated,
        provider: 'google_free',
        model: '',
        targetLang: effectiveTargetLang,
        ts: Date.now(),
        fallbackFrom: primary,
        warning: primaryErr?.message || String(primaryErr),
        cached: false,
      };
      if (cache) {
        const fbKey = makeCacheKey({
          text: clean,
          targetLang: effectiveTargetLang,
          provider: 'google_free',
        });
        cache.set(fbKey, result);
      }
      return result;
    }

    throw primaryErr;
  }
}
