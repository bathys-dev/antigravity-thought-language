import { createHash } from 'node:crypto';
import {
  appendFileSync,
  existsSync,
  mkdirSync,
  readFileSync,
  renameSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { join } from 'node:path';
import { getDataDir } from './config.mjs';

const MAX_MEMORY_ENTRIES = 4000;
const COMPACT_LINE_THRESHOLD = 3500;
const COMPACT_KEEP_ENTRIES = 2500;

export function hashText(text) {
  return createHash('sha256').update(String(text ?? '')).digest('hex').slice(0, 24);
}

const CACHE_KEY_VERSION = 'v2';

export function makeCacheKey({ text, targetLang, provider, model = '', customPrompt = '' }) {
  const payload = JSON.stringify([
    CACHE_KEY_VERSION,
    String(text ?? ''),
    String(targetLang || 'zh-TW'),
    String(provider || 'google_free'),
    provider === 'google_free' ? '' : String(model || ''),
    provider === 'google_free' ? '' : String(customPrompt || ''),
  ]);
  return createHash('sha256').update(payload).digest('hex').slice(0, 32);
}

/**
 * Shared append-only JSONL translation cache synchronized across both the
 * Sidecar backend and the PostInvocation hook process.
 */
export class TranslationCache {
  constructor(dataDir = getDataDir()) {
    this.dataDir = dataDir;
    this.filePath = join(dataDir, 'cache.jsonl');
    this.map = new Map();
    this.lastSize = -1;
    this.lastMtimeMs = -1;
    this.lineCount = 0;
    this.hits = 0;
    this.misses = 0;
  }

  ensureDir() {
    try {
      mkdirSync(this.dataDir, { recursive: true });
    } catch {
      // ignore
    }
  }

  syncFromDisk() {
    if (!existsSync(this.filePath)) {
      if (this.lastSize !== 0) {
        this.map.clear();
        this.lineCount = 0;
        this.lastSize = 0;
        this.lastMtimeMs = 0;
      }
      return;
    }
    let st;
    try {
      st = statSync(this.filePath);
    } catch {
      return;
    }
    if (st.size === this.lastSize && st.mtimeMs === this.lastMtimeMs) return;

    let raw = '';
    try {
      raw = readFileSync(this.filePath, 'utf-8');
    } catch {
      return;
    }

    this.map.clear();
    const lines = raw.split('\n');
    let count = 0;
    for (const line of lines) {
      if (!line.trim()) continue;
      count += 1;
      try {
        const obj = JSON.parse(line);
        if (obj && typeof obj.k === 'string' && typeof obj.t === 'string') {
          this.putInMemory(obj.k, {
            translated: obj.t,
            provider: obj.p || 'google_free',
            model: obj.m || '',
            targetLang: obj.l || 'zh-TW',
            ts: Number(obj.ts) || 0,
            fallbackFrom: obj.fb || '',
          });
        }
      } catch {
        // Ignore truncated/corrupt trailing line
      }
    }
    this.lineCount = count;
    this.lastSize = st.size;
    this.lastMtimeMs = st.mtimeMs;
  }

  putInMemory(key, entry) {
    this.map.delete(key);
    this.map.set(key, entry);
    if (this.map.size > MAX_MEMORY_ENTRIES) {
      this.map.delete(this.map.keys().next().value);
    }
  }

  get(key) {
    this.syncFromDisk();
    const hit = this.map.get(key);
    if (hit) {
      this.hits += 1;
      // Refresh LRU position
      this.map.delete(key);
      this.map.set(key, hit);
      return hit;
    }
    this.misses += 1;
    return null;
  }

  set(key, entry) {
    this.syncFromDisk();
    const normalized = {
      translated: String(entry.translated ?? ''),
      provider: String(entry.provider || 'google_free'),
      model: String(entry.model || ''),
      targetLang: String(entry.targetLang || 'zh-TW'),
      ts: Number(entry.ts) || Date.now(),
      fallbackFrom: String(entry.fallbackFrom || ''),
    };
    this.putInMemory(key, normalized);
    this.ensureDir();
    const line = `${JSON.stringify({
      k: key,
      t: normalized.translated,
      p: normalized.provider,
      m: normalized.model,
      l: normalized.targetLang,
      ts: normalized.ts,
      ...(normalized.fallbackFrom ? { fb: normalized.fallbackFrom } : {}),
    })}\n`;
    try {
      appendFileSync(this.filePath, line, 'utf-8');
      this.lineCount += 1;
      const st = statSync(this.filePath);
      this.lastSize = st.size;
      this.lastMtimeMs = st.mtimeMs;
      if (this.lineCount >= COMPACT_LINE_THRESHOLD) {
        this.compact();
      }
    } catch {
      // Keep in-memory entry even if disk write fails
    }
    return normalized;
  }

  compact() {
    const entries = [...this.map.entries()].slice(-COMPACT_KEEP_ENTRIES);
    const body = entries
      .map(([k, v]) =>
        JSON.stringify({
          k,
          t: v.translated,
          p: v.provider,
          m: v.model,
          l: v.targetLang,
          ts: v.ts,
          ...(v.fallbackFrom ? { fb: v.fallbackFrom } : {}),
        }),
      )
      .join('\n');
    const tmp = `${this.filePath}.${process.pid}.${Date.now()}.tmp`;
    try {
      writeFileSync(tmp, body ? `${body}\n` : '', 'utf-8');
      renameSync(tmp, this.filePath);
      this.lineCount = entries.length;
      const st = statSync(this.filePath);
      this.lastSize = st.size;
      this.lastMtimeMs = st.mtimeMs;
    } catch {
      // ignore compaction failure
    }
  }

  clear() {
    this.map.clear();
    this.lineCount = 0;
    this.hits = 0;
    this.misses = 0;
    this.ensureDir();
    try {
      writeFileSync(this.filePath, '', 'utf-8');
      const st = statSync(this.filePath);
      this.lastSize = st.size;
      this.lastMtimeMs = st.mtimeMs;
    } catch {
      // ignore
    }
  }

  stats() {
    this.syncFromDisk();
    return {
      entries: this.map.size,
      hits: this.hits,
      misses: this.misses,
      sizeBytes: Math.max(0, this.lastSize),
      filePath: this.filePath,
    };
  }
}
