import { existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import { normalizeTargetLang, SUPPORTED_LANGUAGES } from './languages.mjs';

export const APP_DIR_NAME = 'antigravity-thought-language';

export const PROVIDERS = /** @type {const} */ ([
  'google_free',
  'gemini',
  'openai',
  'ollama',
]);

export const TARGET_LANGS = Object.freeze([
  'auto',
  ...SUPPORTED_LANGUAGES.map((l) => l.code),
]);

export const DEFAULT_CONFIG = Object.freeze({
  provider: 'google_free',
  targetLang: 'auto',
  popupEnabled: true,
  fallbackToGoogleFree: true,
  customPrompt: '',
  gemini: {
    apiKey: '',
    model: 'gemini-2.5-flash-lite',
    baseUrl: 'https://generativelanguage.googleapis.com',
  },
  openai: {
    apiKey: '',
    model: 'gpt-4o-mini',
    baseUrl: 'https://api.openai.com/v1',
  },
  ollama: {
    model: 'qwen2.5:7b',
    baseUrl: 'http://127.0.0.1:11434',
  },
});

function ensureDir(dir) {
  try {
    mkdirSync(dir, { recursive: true });
    return true;
  } catch {
    return false;
  }
}

export function getDataDir() {
  const candidates = [];
  if (process.env.THOUGHT_TRANSLATOR_DATA_DIR) {
    candidates.push(process.env.THOUGHT_TRANSLATOR_DATA_DIR);
  }
  if (process.platform === 'win32') {
    const localAppData =
      process.env.LOCALAPPDATA || join(homedir(), 'AppData', 'Local');
    candidates.push(join(localAppData, APP_DIR_NAME));
  } else {
    const xdgCache = process.env.XDG_CACHE_HOME || join(homedir(), '.cache');
    candidates.push(join(xdgCache, APP_DIR_NAME));
  }
  if (process.env.PLUGIN_DATA) candidates.push(process.env.PLUGIN_DATA);
  if (process.env.ANTIGRAVITY_EXECUTABLE_DATA_DIR) {
    candidates.push(process.env.ANTIGRAVITY_EXECUTABLE_DATA_DIR);
  }
  candidates.push(join(tmpdir(), APP_DIR_NAME));

  for (const dir of candidates) {
    if (dir && ensureDir(dir)) return dir;
  }
  return join(tmpdir(), APP_DIR_NAME);
}

export function getConfigPath(dataDir = getDataDir()) {
  return join(dataDir, 'config.json');
}

function cleanStr(val, fallback = '', maxLen = 2000) {
  if (typeof val !== 'string') return fallback;
  return val.trim().slice(0, maxLen);
}

function cleanUrl(val, fallback) {
  const s = cleanStr(val, fallback, 500).replace(/\/+$/, '');
  if (!s) return fallback;
  try {
    const u = new URL(s);
    if (u.protocol === 'http:' || u.protocol === 'https:') return s;
  } catch {
    // ignore invalid URL
  }
  return fallback;
}

export function normalizeConfig(raw = {}) {
  const src = raw && typeof raw === 'object' ? raw : {};
  const geminiRaw = src.gemini && typeof src.gemini === 'object' ? src.gemini : {};
  const openaiRaw = src.openai && typeof src.openai === 'object' ? src.openai : {};
  const ollamaRaw = src.ollama && typeof src.ollama === 'object' ? src.ollama : {};

  return {
    provider: PROVIDERS.includes(src.provider) ? src.provider : DEFAULT_CONFIG.provider,
    targetLang: normalizeTargetLang(src.targetLang, DEFAULT_CONFIG.targetLang),
    popupEnabled:
      typeof src.popupEnabled === 'boolean' ? src.popupEnabled : DEFAULT_CONFIG.popupEnabled,
    fallbackToGoogleFree:
      typeof src.fallbackToGoogleFree === 'boolean'
        ? src.fallbackToGoogleFree
        : DEFAULT_CONFIG.fallbackToGoogleFree,
    customPrompt: cleanStr(src.customPrompt, DEFAULT_CONFIG.customPrompt, 1500),
    gemini: {
      apiKey: cleanStr(geminiRaw.apiKey, DEFAULT_CONFIG.gemini.apiKey, 500),
      model:
        cleanStr(geminiRaw.model, DEFAULT_CONFIG.gemini.model, 120) || DEFAULT_CONFIG.gemini.model,
      baseUrl: cleanUrl(geminiRaw.baseUrl, DEFAULT_CONFIG.gemini.baseUrl),
    },
    openai: {
      apiKey: cleanStr(openaiRaw.apiKey, DEFAULT_CONFIG.openai.apiKey, 500),
      model:
        cleanStr(openaiRaw.model, DEFAULT_CONFIG.openai.model, 120) || DEFAULT_CONFIG.openai.model,
      baseUrl: cleanUrl(openaiRaw.baseUrl, DEFAULT_CONFIG.openai.baseUrl),
    },
    ollama: {
      model:
        cleanStr(ollamaRaw.model, DEFAULT_CONFIG.ollama.model, 120) || DEFAULT_CONFIG.ollama.model,
      baseUrl: cleanUrl(ollamaRaw.baseUrl, DEFAULT_CONFIG.ollama.baseUrl),
    },
  };
}

export function loadConfig(dataDir = getDataDir()) {
  const file = getConfigPath(dataDir);
  if (!existsSync(file)) return normalizeConfig(DEFAULT_CONFIG);
  try {
    const parsed = JSON.parse(readFileSync(file, 'utf-8'));
    return normalizeConfig(parsed);
  } catch {
    return normalizeConfig(DEFAULT_CONFIG);
  }
}

export function maskSecret(secret) {
  if (!secret || typeof secret !== 'string') return '';
  if (secret.length <= 8) return '••••••••';
  return `${secret.slice(0, 4)}••••••${secret.slice(-4)}`;
}

export function saveConfig(patch = {}, dataDir = getDataDir()) {
  const current = loadConfig(dataDir);
  const p = patch && typeof patch === 'object' ? patch : {};

  function mergeKey(curKey, nextObj) {
    if (!nextObj || typeof nextObj !== 'object') return curKey;
    if (nextObj.clearApiKey === true) return '';
    if (typeof nextObj.apiKey === 'string') {
      const trimmed = nextObj.apiKey.trim();
      if (!trimmed || trimmed.includes('••••')) return curKey;
      return trimmed;
    }
    return curKey;
  }

  const merged = normalizeConfig({
    ...current,
    ...p,
    gemini: {
      ...current.gemini,
      ...(p.gemini && typeof p.gemini === 'object' ? p.gemini : {}),
      apiKey: mergeKey(current.gemini.apiKey, p.gemini),
    },
    openai: {
      ...current.openai,
      ...(p.openai && typeof p.openai === 'object' ? p.openai : {}),
      apiKey: mergeKey(current.openai.apiKey, p.openai),
    },
    ollama: {
      ...current.ollama,
      ...(p.ollama && typeof p.ollama === 'object' ? p.ollama : {}),
    },
  });

  ensureDir(dataDir);
  const file = getConfigPath(dataDir);
  const tmp = `${file}.${process.pid}.${Date.now()}.tmp`;
  writeFileSync(tmp, `${JSON.stringify(merged, null, 2)}\n`, 'utf-8');
  try {
    renameSync(tmp, file);
  } catch {
    writeFileSync(file, `${JSON.stringify(merged, null, 2)}\n`, 'utf-8');
    try {
      unlinkSync(tmp);
    } catch {}
  }
  return merged;
}

export function resolveApiKey(cfg, provider) {
  if (provider === 'gemini') {
    return cfg?.gemini?.apiKey || process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY || '';
  }
  if (provider === 'openai') {
    return cfg?.openai?.apiKey || process.env.OPENAI_API_KEY || '';
  }
  return '';
}

export function getPublicConfig(cfg) {
  const geminiKey = cfg.gemini.apiKey;
  const openaiKey = cfg.openai.apiKey;
  const envGemini = Boolean(process.env.GEMINI_API_KEY || process.env.GOOGLE_API_KEY);
  const envOpenAI = Boolean(process.env.OPENAI_API_KEY);

  return {
    provider: cfg.provider,
    targetLang: cfg.targetLang,
    popupEnabled: cfg.popupEnabled,
    fallbackToGoogleFree: cfg.fallbackToGoogleFree,
    customPrompt: cfg.customPrompt,
    gemini: {
      model: cfg.gemini.model,
      baseUrl: cfg.gemini.baseUrl,
      hasApiKey: Boolean(geminiKey),
      hasEnvKey: envGemini,
      apiKeyMasked: maskSecret(geminiKey),
    },
    openai: {
      model: cfg.openai.model,
      baseUrl: cfg.openai.baseUrl,
      hasApiKey: Boolean(openaiKey),
      hasEnvKey: envOpenAI,
      apiKeyMasked: maskSecret(openaiKey),
    },
    ollama: {
      model: cfg.ollama.model,
      baseUrl: cfg.ollama.baseUrl,
    },
  };
}
