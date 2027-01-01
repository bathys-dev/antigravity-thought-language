import {
  closeSync,
  existsSync,
  fstatSync,
  openSync,
  readFileSync,
  readSync,
  readdirSync,
  realpathSync,
  statSync,
} from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, isAbsolute, join, resolve as resolvePath, sep } from 'node:path';
import { hashText } from './cache.mjs';

const ID_RE = /^[0-9a-f-]{8,}$/i;
const V1_REALM_RE = /^[A-Za-z0-9_-]{1,64}$/;
const V2_HINT_RE = /^[A-Za-z0-9_-]{1,255}$/;
const V1_ACTOR_RE = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}(?:@[A-Za-z0-9][A-Za-z0-9_.-]{0,63})?$/;
const V1_LEAF_RE = /^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/;

export function isQualifiedId(id) {
  if (typeof id !== 'string' || id.includes('..')) return false;
  const parts = id.split('/');
  if (parts[0] === 'v1' && parts.length === 4) {
    return V1_REALM_RE.test(parts[1]) && V1_ACTOR_RE.test(parts[2]) && V1_LEAF_RE.test(parts[3]);
  }
  if (parts[0] === 'v2' && parts.length === 5) {
    return (
      V1_REALM_RE.test(parts[1]) &&
      V1_ACTOR_RE.test(parts[2]) &&
      V2_HINT_RE.test(parts[3]) &&
      V1_LEAF_RE.test(parts[4])
    );
  }
  return false;
}

export function isValidConversationId(id) {
  return typeof id === 'string' && (ID_RE.test(id) || isQualifiedId(id));
}

function safeReaddir(dir) {
  try {
    return readdirSync(dir);
  } catch {
    return [];
  }
}

function sidecarAppDataDir() {
  const raw = process.env.ANTIGRAVITY_SIDECAR_APP_DATA_DIR;
  if (!raw) return null;
  if (raw.trim() !== raw || /[\0,;]/.test(raw) || !isAbsolute(raw)) return '';
  const rest = /^[A-Za-z]:[\\/]/.test(raw) ? raw.slice(2) : raw;
  return rest.includes(':') ? '' : resolvePath(raw);
}

/**
 * Finds Antigravity app data directories containing `brain/`.
 * Mirrors the official Swarm sidecar discovery rules so it works both inside
 * the Antigravity Language Server and when run standalone.
 */
export function findAppDataDirs() {
  if (process.env.THOUGHT_TRANSLATOR_APP_DATA_DIR) {
    const custom = resolvePath(process.env.THOUGHT_TRANSLATOR_APP_DATA_DIR);
    return existsSync(join(custom, 'brain')) ? [custom] : [];
  }
  const override = sidecarAppDataDir();
  if (override !== null) {
    return override && existsSync(join(override, 'brain')) ? [override] : [];
  }
  const dataDir = process.env.ANTIGRAVITY_EXECUTABLE_DATA_DIR;
  if (dataDir) {
    for (let d = dataDir; d !== dirname(d); d = dirname(d)) {
      if (basename(d) !== 'sidecar_data') continue;
      const appData = dirname(d);
      return existsSync(join(appData, 'brain')) ? [appData] : [];
    }
    return [];
  }
  const root = join(homedir(), '.gemini');
  const candidates = safeReaddir(root)
    .sort()
    .map((name) => join(root, name))
    .filter((dir) => existsSync(join(dir, 'brain')));
  // Prefer `antigravity` first if multiple exist
  candidates.sort((a, b) => {
    const aPri = basename(a) === 'antigravity' ? 0 : 1;
    const bPri = basename(b) === 'antigravity' ? 0 : 1;
    return aPri - bPri || a.localeCompare(b);
  });
  return candidates;
}

function brainPath(appData, convId, ...rel) {
  if (!appData || !isValidConversationId(convId)) return null;
  const root = resolvePath(appData, 'brain');
  const sub = resolvePath(root, ...convId.split('/'));
  const prefix = root.endsWith(sep) ? root : root + sep;
  if (!sub.startsWith(prefix)) return null;
  return join(sub, ...rel);
}

function isWithinBrain(appData, targetPath) {
  try {
    const rootReal = realpathSync(join(appData, 'brain'));
    const prefix = rootReal.endsWith(sep) ? rootReal : rootReal + sep;
    const targetReal = realpathSync(targetPath);
    return targetReal.startsWith(prefix);
  } catch {
    return false;
  }
}

export function resolveTranscriptPath(convId, appDataDirs = findAppDataDirs()) {
  if (!isValidConversationId(convId)) return null;
  for (const appData of appDataDirs) {
    const candidate = brainPath(appData, convId, '.system_generated', 'logs', 'transcript.jsonl');
    if (candidate && existsSync(candidate) && isWithinBrain(appData, candidate)) {
      const fullPath = brainPath(
        appData,
        convId,
        '.system_generated',
        'logs',
        'transcript_full.jsonl',
      );
      return {
        appData,
        transcriptPath: candidate,
        fullTranscriptPath:
          fullPath && existsSync(fullPath) && isWithinBrain(appData, fullPath) ? fullPath : null,
      };
    }
  }
  return null;
}

export function cleanUserPromptPreview(content, maxLen = 80) {
  if (typeof content !== 'string' || !content.trim()) return '';
  let text = content;
  const match = text.match(/<USER_REQUEST>\s*([\s\S]*?)\s*<\/USER_REQUEST>/i);
  if (match) text = match[1];
  text = text
    .replace(/<ADDITIONAL_METADATA>[\s\S]*?<\/ADDITIONAL_METADATA>/gi, '')
    .replace(/<USER_SETTINGS_CHANGE>[\s\S]*?<\/USER_SETTINGS_CHANGE>/gi, '')
    .replace(/\s+/g, ' ')
    .trim();
  return text.length > maxLen ? `${text.slice(0, maxLen).trimEnd()}…` : text;
}

export function cleanModelReplyPreview(content, maxLen = 52) {
  if (typeof content !== 'string' || !content.trim()) return '';
  const text = content
    .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1')
    .replace(/[#>*_`~-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (!text) return '';
  return text.length > maxLen ? `${text.slice(0, maxLen).trimEnd()}…` : text;
}

export function formatModelDisplayName(modelId) {
  if (!modelId || typeof modelId !== 'string') return '';
  return modelId.trim();
}

function summarizeToolCalls(toolCalls) {
  if (!Array.isArray(toolCalls) || !toolCalls.length) return [];
  const counts = new Map();
  for (const tc of toolCalls) {
    const name = typeof tc?.name === 'string' && tc.name ? tc.name : '';
    if (!name) continue;
    counts.set(name, (counts.get(name) || 0) + 1);
  }
  return [...counts.entries()].map(([name, count]) => ({ name, count }));
}

const parseCache = new Map(); // path -> { key, parsed }

/**
 * Parses a transcript.jsonl file (with optional transcript_full.jsonl hydration
 * for truncated thinking fields) and caches results by size/mtime/ino.
 */
export function parseTranscriptFile(transcriptPath, fullTranscriptPath = null) {
  if (!transcriptPath || !existsSync(transcriptPath)) {
    return { thoughts: [], turns: [], userPreview: '', totalSteps: 0, mtimeMs: 0, size: 0 };
  }
  let st;
  try {
    st = statSync(transcriptPath);
  } catch {
    return { thoughts: [], turns: [], userPreview: '', totalSteps: 0, mtimeMs: 0, size: 0 };
  }

  const cacheKey = `${st.size}:${st.mtimeMs}:${st.ino}`;
  const hit = parseCache.get(transcriptPath);
  if (hit && hit.key === cacheKey) {
    return hit.parsed;
  }

  let raw = '';
  try {
    raw = readFileSync(transcriptPath, 'utf-8');
  } catch {
    return { thoughts: [], turns: [], userPreview: '', totalSteps: 0, mtimeMs: 0, size: 0 };
  }

  const thoughts = [];
  const turns = [];
  const truncatedLineNums = [];
  let userPreview = '';
  let totalSteps = 0;
  let currentTurn = null;

  const lines = raw.split('\n');
  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    if (!line.trim()) continue;
    let obj;
    try {
      obj = JSON.parse(line);
    } catch {
      // Torn trailing line currently being written — safely skip until next poll
      continue;
    }
    if (!obj || typeof obj !== 'object') continue;
    totalSteps += 1;
    const stepIndex = Number.isInteger(obj.step_index) ? obj.step_index : i;

    if (obj.type === 'USER_INPUT' && typeof obj.content === 'string') {
      const promptShort = cleanUserPromptPreview(obj.content, 80);
      const promptFull = cleanUserPromptPreview(obj.content, 160);
      if (!userPreview && promptShort) userPreview = promptShort;

      currentTurn = {
        turnIndex: turns.length + 1,
        stepIndex,
        createdAt: typeof obj.created_at === 'string' ? obj.created_at : '',
        prompt: promptFull || `第 ${turns.length + 1} 輪提問`,
        thoughtCount: 0,
      };
      turns.push(currentTurn);
    }

    if (typeof obj.thinking === 'string' && obj.thinking.trim()) {
      if (!currentTurn) {
        currentTurn = {
          turnIndex: 1,
          stepIndex: 0,
          createdAt: typeof obj.created_at === 'string' ? obj.created_at : '',
          prompt: '初始／子代理任務',
          thoughtCount: 0,
        };
        turns.push(currentTurn);
      }
      currentTurn.thoughtCount += 1;

      const truncated =
        Array.isArray(obj.truncated_fields) && obj.truncated_fields.includes('thinking');
      const toolCalls = summarizeToolCalls(obj.tool_calls);
      const rawContent = typeof obj.content === 'string' ? obj.content : (typeof obj.response === 'string' ? obj.response : '');
      const replyPreview = cleanModelReplyPreview(rawContent, 52);
      const isFinalReply = Boolean(replyPreview) && toolCalls.length === 0;

      const item = {
        stepIndex,
        turnIndex: currentTurn.turnIndex,
        turnStepOrder: currentTurn.thoughtCount,
        turnPrompt: currentTurn.prompt,
        lineNumber: i,
        createdAt: typeof obj.created_at === 'string' ? obj.created_at : '',
        model: typeof obj.model === 'string' ? obj.model : '',
        modelDisplay: formatModelDisplayName(obj.model),
        thinking: obj.thinking.trim(),
        toolCalls,
        replyPreview,
        isFinalReply,
        hasResponse: Boolean(replyPreview),
        hash: '',
      };
      thoughts.push(item);
      if (truncated) truncatedLineNums.push({ idx: thoughts.length - 1, lineNumber: i, stepIndex });
    }
  }

  // Hydrate truncated thinking blocks from transcript_full.jsonl if present
  if (truncatedLineNums.length > 0 && fullTranscriptPath && existsSync(fullTranscriptPath)) {
    try {
      const fullSt = statSync(fullTranscriptPath);
      if (fullSt.size <= 24 * 1024 * 1024) {
        const fullLines = readFileSync(fullTranscriptPath, 'utf-8').split('\n');
        for (const { idx, lineNumber } of truncatedLineNums) {
          const fullLine = fullLines[lineNumber];
          if (!fullLine) continue;
          try {
            const fullObj = JSON.parse(fullLine);
            if (typeof fullObj?.thinking === 'string' && fullObj.thinking.trim()) {
              thoughts[idx].thinking = fullObj.thinking.trim();
            }
          } catch {
            // ignore
          }
        }
      } else {
        const byStep = new Map();
        for (const entry of truncatedLineNums) {
          byStep.set(entry.stepIndex, entry.idx);
        }
        const { text: tailFull } = readTailUtf8(fullTranscriptPath, 8 * 1024 * 1024);
        for (const fLine of tailFull.split('\n')) {
          if (!fLine.trim()) continue;
          try {
            const fullObj = JSON.parse(fLine);
            if (
              fullObj &&
              Number.isInteger(fullObj.step_index) &&
              byStep.has(fullObj.step_index) &&
              typeof fullObj.thinking === 'string' &&
              fullObj.thinking.trim()
            ) {
              thoughts[byStep.get(fullObj.step_index)].thinking = fullObj.thinking.trim();
              byStep.delete(fullObj.step_index);
              if (byStep.size === 0) break;
            }
          } catch {
            // ignore
          }
        }
      }
    } catch {
      // ignore
    }
  }

  for (const item of thoughts) {
    item.hash = hashText(item.thinking);
  }

  const parsed = {
    thoughts,
    turns,
    userPreview,
    totalSteps,
    mtimeMs: st.mtimeMs,
    size: st.size,
  };

  parseCache.delete(transcriptPath);
  parseCache.set(transcriptPath, { key: cacheKey, parsed });
  if (parseCache.size > 64) {
    parseCache.delete(parseCache.keys().next().value);
  }
  return parsed;
}

/**
 * Lists recent conversations that have a transcript.jsonl under brain/,
 * ordered by most recently updated first.
 */
export function listRecentConversations(appDataDirs = findAppDataDirs(), limit = 25) {
  const found = [];
  for (const appData of appDataDirs) {
    const brainRoot = join(appData, 'brain');
    for (const entry of safeReaddir(brainRoot)) {
      if (!ID_RE.test(entry)) continue;
      const tPath = join(brainRoot, entry, '.system_generated', 'logs', 'transcript.jsonl');
      if (!existsSync(tPath)) continue;
      try {
        const st = statSync(tPath);
        if (!st.isFile() || st.size === 0) continue;
        found.push({ id: entry, appData, transcriptPath: tPath, mtimeMs: st.mtimeMs, size: st.size });
      } catch {
        // ignore
      }
    }
  }

  found.sort((a, b) => b.mtimeMs - a.mtimeMs);
  const top = found.slice(0, limit);

  return top.map((c) => {
    const parsed = parseTranscriptFile(c.transcriptPath);
    return {
      id: c.id,
      title: parsed.userPreview || `對話 ${c.id.slice(0, 8)}`,
      thoughtCount: parsed.thoughts.length,
      totalSteps: parsed.totalSteps,
      updatedAt: new Date(c.mtimeMs).toISOString(),
      mtimeMs: c.mtimeMs,
    };
  });
}

function normalizeForMatch(text) {
  return String(text ?? '')
    .replace(/^(?:已思考|思考中|Thought(?:\s+for)?)\s*[^\n]*\n?/i, '')
    .replace(/\s+/g, ' ')
    .trim();
}

const TAIL_MATCH_BYTES = 384 * 1024; // ~50-90 recent steps; O(1) < 2ms even on 100MB transcripts
const tailCache = new Map(); // path -> { key, thoughts }

function readTailUtf8(filePath, maxBytes) {
  let fd = -1;
  try {
    fd = openSync(filePath, 'r');
    const fst = fstatSync(fd);
    if (fst.size <= 0) return { text: '', fullSize: 0 };
    const startOffset = Math.max(0, fst.size - maxBytes);
    const len = fst.size - startOffset;
    const buf = Buffer.allocUnsafe(len);
    let readTotal = 0;
    while (readTotal < len) {
      const n = readSync(fd, buf, readTotal, len - readTotal, startOffset + readTotal);
      if (n <= 0) break;
      readTotal += n;
    }
    let sliceStr = buf.subarray(0, readTotal).toString('utf-8');
    // Drop partial first line when starting mid-file
    if (startOffset > 0) {
      const firstNl = sliceStr.indexOf('\n');
      sliceStr = firstNl >= 0 ? sliceStr.slice(firstNl + 1) : '';
    }
    return { text: sliceStr, fullSize: fst.size };
  } catch {
    return { text: '', fullSize: 0 };
  } finally {
    if (fd >= 0) {
      try {
        closeSync(fd);
      } catch {}
    }
  }
}

/**
 * O(1) tail reader for fast clipboard matching & "translate latest" on huge long-running
 * conversations: reads at most the last 384 KB from EOF instead of parsing the entire file,
 * and hydrates any truncated tail `thinking` fields from the tail of `transcript_full.jsonl`
 * without ever reading a multi-MB `transcript_full.jsonl` from byte 0.
 */
export function readRecentThoughtsFast(transcriptPath, fullTranscriptPath = null, tailBytes = TAIL_MATCH_BYTES) {
  if (!transcriptPath || !existsSync(transcriptPath)) return [];
  let st;
  try {
    st = statSync(transcriptPath);
  } catch {
    return [];
  }
  if (st.size <= 0) return [];

  // Small files (<= tailBytes) can reuse full parseTranscriptFile cache directly
  if (st.size <= tailBytes) {
    return parseTranscriptFile(transcriptPath, fullTranscriptPath).thoughts;
  }

  let fullSig = '';
  let hasFullFile = false;
  if (fullTranscriptPath) {
    try {
      const fst = statSync(fullTranscriptPath);
      if (fst.isFile() && fst.size > 0) {
        hasFullFile = true;
        fullSig = `:${fst.size}:${fst.mtimeMs}`;
      }
    } catch {}
  }

  const cacheKey = `${st.size}:${st.mtimeMs}:${st.ino}:${tailBytes}${fullSig}`;
  const hit = tailCache.get(transcriptPath);
  if (hit && hit.key === cacheKey) return hit.thoughts;

  const { text: sliceStr } = readTailUtf8(transcriptPath, tailBytes);
  if (!sliceStr) return [];

  const thoughts = [];
  const truncatedByStep = new Map();
  for (const line of sliceStr.split('\n')) {
    if (!line.trim()) continue;
    try {
      const obj = JSON.parse(line);
      if (obj && typeof obj.thinking === 'string' && obj.thinking.trim()) {
        const stepIndex = Number.isInteger(obj.step_index) ? obj.step_index : 0;
        const trimmedThinking = obj.thinking.trim();
        const idx = thoughts.length;
        thoughts.push({
          stepIndex,
          thinking: trimmedThinking,
          hash: hashText(trimmedThinking),
        });
        if (
          hasFullFile &&
          Number.isInteger(obj.step_index) &&
          Array.isArray(obj.truncated_fields) &&
          obj.truncated_fields.includes('thinking')
        ) {
          const list = truncatedByStep.get(stepIndex) || [];
          list.push(idx);
          truncatedByStep.set(stepIndex, list);
        }
      }
    } catch {
      // ignore torn trailing line
    }
  }

  if (truncatedByStep.size > 0 && hasFullFile) {
    const hydrateFromTailWindow = (windowBytes) => {
      const { text: fullSlice, fullSize } = readTailUtf8(fullTranscriptPath, windowBytes);
      if (!fullSlice) return fullSize;
      for (const fLine of fullSlice.split('\n')) {
        if (!fLine.trim()) continue;
        try {
          const fullObj = JSON.parse(fLine);
          if (
            fullObj &&
            Number.isInteger(fullObj.step_index) &&
            truncatedByStep.has(fullObj.step_index) &&
            typeof fullObj.thinking === 'string' &&
            fullObj.thinking.trim()
          ) {
            const fullThinking = fullObj.thinking.trim();
            const fullHash = hashText(fullThinking);
            for (const idx of truncatedByStep.get(fullObj.step_index)) {
              thoughts[idx].thinking = fullThinking;
              thoughts[idx].hash = fullHash;
            }
            truncatedByStep.delete(fullObj.step_index);
            if (truncatedByStep.size === 0) break;
          }
        } catch {
          // ignore torn trailing line
        }
      }
      return fullSize;
    };

    const primaryWindow = Math.max(4096, tailBytes * 4);
    const fullSize = hydrateFromTailWindow(primaryWindow);
    if (truncatedByStep.size > 0 && fullSize > primaryWindow) {
      hydrateFromTailWindow(Math.min(fullSize, Math.max(16384, tailBytes * 16)));
    }
  }

  tailCache.delete(transcriptPath);
  tailCache.set(transcriptPath, { key: cacheKey, thoughts });
  if (tailCache.size > 32) tailCache.delete(tailCache.keys().next().value);
  return thoughts;
}

function listTopTranscriptFilesFast(appDataDirs, limit = 24) {
  const found = [];
  for (const appData of appDataDirs) {
    const brainRoot = join(appData, 'brain');
    for (const entry of safeReaddir(brainRoot)) {
      if (!ID_RE.test(entry)) continue;
      const tPath = join(brainRoot, entry, '.system_generated', 'logs', 'transcript.jsonl');
      try {
        const st = statSync(tPath);
        if (st.isFile() && st.size > 0) {
          found.push({ id: entry, mtimeMs: st.mtimeMs });
        }
      } catch {}
    }
  }
  found.sort((a, b) => b.mtimeMs - a.mtimeMs);
  return found.slice(0, limit);
}

/**
 * Matches copied clipboard text strictly locally in memory against real `thinking`
 * blocks in transcript.jsonl using an O(1) 384 KB EOF tail window across up to 24
 * active conversations (supporting `/swarm` sessions with many concurrent subagent
 * transcripts), with full-file fallback up to 16 MB if the user scrolled far up in history.
 */
export function matchThoughtFromClipboard(
  rawClipboardText,
  { preferredConvId = '', appDataDirs = findAppDataDirs() } = {},
) {
  const normClip = normalizeForMatch(rawClipboardText);
  if (normClip.length < 10 || normClip.length > 50_000) return null;

  const candidateSegments = normClip
    .split(/(?<=[.!?])\s+|\n+/)
    .map((s) => s.trim())
    .filter((s) => s.length >= 16);

  const searchList = (thoughts, convId) => {
    for (let i = thoughts.length - 1; i >= 0; i -= 1) {
      const t = thoughts[i];
      const normThought = normalizeForMatch(t.thinking);
      if (normThought.length < 10) continue;
      if (
        normThought === normClip ||
        normThought.includes(normClip) ||
        (normThought.length >= 20 && normClip.includes(normThought)) ||
        candidateSegments.some((seg) => normThought.includes(seg))
      ) {
        return { conversationId: convId, thought: t };
      }
    }
    return null;
  };

  const checkConvTail = (convId, resolved) => {
    const recentThoughts = readRecentThoughtsFast(
      resolved.transcriptPath,
      resolved.fullTranscriptPath,
    );
    return searchList(recentThoughts, convId);
  };

  const checkConvHistory = (convId, resolved) => {
    try {
      const sz = statSync(resolved.transcriptPath).size;
      if (sz > TAIL_MATCH_BYTES && sz <= 16 * 1024 * 1024) {
        const full = parseTranscriptFile(resolved.transcriptPath, resolved.fullTranscriptPath);
        return searchList(full.thoughts, convId);
      }
    } catch {}
    return null;
  };

  if (preferredConvId && isValidConversationId(preferredConvId)) {
    const prefResolved = resolveTranscriptPath(preferredConvId, appDataDirs);
    if (prefResolved) {
      const fastHit = checkConvTail(preferredConvId, prefResolved);
      if (fastHit) return fastHit;
      const histHit = checkConvHistory(preferredConvId, prefResolved);
      if (histHit) return histHit;
    }
  }

  // Stat-only top-24 recent check so concurrent `/swarm` subagent transcripts never evict the user's tab
  const recent = listTopTranscriptFilesFast(appDataDirs, 24);
  const resolvedList = [];
  for (const c of recent) {
    if (c.id === preferredConvId) continue;
    const resolved = resolveTranscriptPath(c.id, appDataDirs);
    if (!resolved) continue;
    const fastHit = checkConvTail(c.id, resolved);
    if (fastHit) return fastHit;
    resolvedList.push({ id: c.id, resolved });
  }

  // Pass 2: Full-history fallback for large transcripts (> 384 KB and <= 16 MB)
  for (const item of resolvedList) {
    const histHit = checkConvHistory(item.id, item.resolved);
    if (histHit) return histHit;
  }
  return null;
}
