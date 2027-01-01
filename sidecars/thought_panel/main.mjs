import { spawn } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { TranslationCache } from '../../lib/cache.mjs';
import {
  getDataDir,
  getPublicConfig,
  loadConfig,
  normalizeConfig,
  saveConfig,
} from '../../lib/config.mjs';
import {
  buildResolvedUiBundle,
  detectAntigravityLocale,
  normalizeLocaleCode,
  resolveTargetLang,
  SUPPORTED_LANGUAGES,
} from '../../lib/languages.mjs';
import {
  findAppDataDirs,
  isValidConversationId,
  listRecentConversations,
  matchThoughtFromClipboard,
  readRecentThoughtsFast,
  resolveTranscriptPath,
} from '../../lib/transcript.mjs';
import {
  activeModelForConfig,
  translateThought,
} from '../../lib/translator.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const POPUP_SCRIPT_PATH = join(__dirname, 'popup_host.ps1');
const TEST_SAMPLE_EN =
  'Evaluating the embedded translator and in-place native overlay so copied thought summaries open cleanly in your chosen language with zero background clutter.';

const PROVIDER_DISPLAY = {
  google_free: 'Google 免費',
  gemini: 'Gemini API',
  openai: 'OpenAI 相容',
  ollama: '本地 Ollama',
  passthrough: '原文中文',
};

const STATIC_FILES = {
  '/styles.css': ['styles.css', 'text/css; charset=utf-8'],
  '/app.js': ['app.js', 'application/javascript; charset=utf-8'],
};

const STANDALONE_PRELOAD_JS = `
(() => {
  const dark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
  const root = document.documentElement;
  if (dark) {
    root.style.setProperty('--background', '#181a1f');
    root.style.setProperty('--card', '#20232a');
    root.style.setProperty('--secondary', '#2a2e38');
    root.style.setProperty('--muted', '#242832');
    root.style.setProperty('--foreground', '#eceff4');
    root.style.setProperty('--secondary-foreground', '#c8cfd9');
    root.style.setProperty('--muted-foreground', '#929ba8');
    root.style.setProperty('--placeholder', '#6f7785');
    root.style.setProperty('--border', 'rgba(255,255,255,0.10)');
    root.style.setProperty('--card-border', 'rgba(255,255,255,0.12)');
    root.style.setProperty('--primary', '#4f9cf9');
    root.style.setProperty('--primary-foreground', '#ffffff');
    root.style.setProperty('--error', '#f06464');
  }
})();
`;

/**
 * Minimal, pure on-demand Embedded Translator + Native WPF Floating Popup service.
 * Sends ZERO background automatic translation requests; translates ONLY when:
 * 1) User copies a thought from Antigravity chat (verified locally against transcript.jsonl),
 * 2) User pastes/types text and clicks Translate in the embedded translator panel, or
 * 3) User clicks "翻譯最新思考" (1-click grab of the newest thought).
 */
export function createThoughtPanelService(options = {}) {
  const dataDir = options.dataDir || getDataDir();
  const getAppDataDirs = options.findAppDataDirs || findAppDataDirs;
  const providerImpls = options.providerImpls || null;
  const cache = new TranslationCache(dataDir);

  let config = loadConfig(dataDir);
  let revision = 1;
  let activeConvHint = '';
  let clientLocaleHint = typeof options.clientLocale === 'string' ? options.clientLocale : '';

  function computeLocaleContext(cfg = config, overrideClientLocale = '') {
    if (typeof overrideClientLocale === 'string' && overrideClientLocale.trim()) {
      const norm = normalizeLocaleCode(overrideClientLocale);
      if (norm && norm !== clientLocaleHint) {
        clientLocaleHint = norm;
      }
    }
    const uiLocale = detectAntigravityLocale({
      clientLocale: clientLocaleHint,
      appStoragePath: options.appStoragePath || '',
      systemLocaleOverride: options.systemLocaleOverride || '',
    });
    const resolvedTargetLang = resolveTargetLang(cfg.targetLang, uiLocale);
    const uiBundle = buildResolvedUiBundle(uiLocale, resolvedTargetLang);
    return { uiLocale, resolvedTargetLang, uiBundle };
  }

  // Single active translation view state (shared between popup and embedded panel)
  let currentItem = {
    id: 'init',
    status: 'empty', // 'empty' | 'translating' | 'done' | 'error'
    source: '', // 'clipboard' | 'manual' | 'latest'
    original: '',
    translation: '',
    provider: '',
    fallbackFrom: '',
    warning: '',
    error: '',
    updatedAt: '',
  };

  let currentJobSeq = 0;
  let currentJobShowPopup = false;
  const testRuns = new Map();

  // Persistent STA WPF popup + clipboard daemon
  let popupChild = null;
  let popupStdoutBuf = '';

  function bumpRevision() {
    revision += 1;
  }

  function refreshConfigFromDisk() {
    config = loadConfig(dataDir);
    syncPopupDaemon();
    return config;
  }

  function sendPopupCommand(payload) {
    if (typeof options.onPopupCommand === 'function') {
      try {
        options.onPopupCommand(payload);
      } catch {}
    }
    if (!popupChild || !popupChild.stdin || popupChild.stdin.destroyed) return;
    try {
      popupChild.stdin.write(`${JSON.stringify(payload)}\n`);
    } catch {
      // ignore broken pipe
    }
  }

  function stopPopupDaemon() {
    if (!popupChild) return;
    const child = popupChild;
    popupChild = null;
    popupStdoutBuf = '';
    try {
      if (child.stdin && !child.stdin.destroyed) {
        child.stdin.write('{"cmd":"quit"}\n');
        child.stdin.end();
      }
      setTimeout(() => {
        try {
          child.kill();
        } catch {}
      }, 250);
    } catch {
      try {
        child.kill();
      } catch {}
    }
  }

  function syncPopupDaemon() {
    if (options.disablePopupHost || process.platform !== 'win32') {
      stopPopupDaemon();
      return;
    }
    if (!config.popupEnabled) {
      stopPopupDaemon();
      return;
    }
    if (popupChild) return;

    try {
      const args = [
        '-NoProfile',
        '-NonInteractive',
        '-Sta',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-File',
        POPUP_SCRIPT_PATH,
        '-OwnerPid',
        String(process.pid),
        '-Mode',
        options.headlessPopupTest ? 'headless' : 'ui',
      ];

      popupChild = spawn('powershell.exe', args, {
        stdio: ['pipe', 'pipe', 'ignore'],
        windowsHide: true,
      });
      popupChild.stdout.setEncoding('utf-8');
      popupChild.stdout.on('data', (chunk) => {
        popupStdoutBuf += chunk;
        let nl = popupStdoutBuf.indexOf('\n');
        while (nl >= 0) {
          const line = popupStdoutBuf.slice(0, nl).trim();
          popupStdoutBuf = popupStdoutBuf.slice(nl + 1);
          if (line) {
            try {
              const msg = JSON.parse(line);
              if (msg?.type === 'ready') {
                const { uiBundle } = computeLocaleContext(config);
                sendPopupCommand({
                  cmd: 'set_ui',
                  ui: uiBundle.overlay,
                  targetLang: config.targetLang,
                  languages: SUPPORTED_LANGUAGES,
                });
              } else if (msg?.type === 'clipboard' && typeof msg.text === 'string') {
                handleClipboardCopy(msg.text, { preShown: Boolean(msg.preShown) });
              } else if (
                msg?.type === 'set_target_lang' &&
                typeof msg.targetLang === 'string'
              ) {
                updateConfig({ targetLang: msg.targetLang });
                if (currentItem.original) {
                  startTranslationJob(currentItem.original, {
                    source: currentItem.source || 'clipboard',
                    showPopup: true,
                    reuseOverlayPosition: true,
                  });
                }
              }
            } catch {
              // ignore non-JSON line
            }
          }
          nl = popupStdoutBuf.indexOf('\n');
        }
      });
      popupChild.on('exit', () => {
        popupChild = null;
        popupStdoutBuf = '';
      });
      popupChild.on('error', () => stopPopupDaemon());
    } catch {
      stopPopupDaemon();
    }
  }

  function startTranslationJob(
    text,
    { source = 'manual', showPopup = false, reuseOverlayPosition = false } = {},
  ) {
    const clean = String(text ?? '').trim();
    if (!clean) return { ok: false, error: 'Empty input' };

    const cfg = refreshConfigFromDisk();
    const { uiLocale, resolvedTargetLang, uiBundle } = computeLocaleContext(cfg);

    // Deduplicate identical in-flight requests (e.g. rapid double Ctrl+C or dual clipboard format sequence bump)
    if (
      currentItem.status === 'translating' &&
      currentItem.original === clean &&
      currentItem.targetLang === resolvedTargetLang &&
      currentItem.provider === cfg.provider
    ) {
      if (showPopup) {
        currentJobShowPopup = true;
        if (cfg.popupEnabled) {
          sendPopupCommand({
            cmd: 'show',
            reusePosition: Boolean(reuseOverlayPosition),
            ui: uiBundle.overlay,
            targetLang: cfg.targetLang,
            languages: SUPPORTED_LANGUAGES,
            provider: uiBundle.overlay.translatingShort,
            text: uiBundle.overlay.translatingBody,
            original: clean,
          });
        }
      }
      return { ok: true, id: currentItem.id, deduplicated: true };
    }

    currentJobSeq += 1;
    const jobSeq = currentJobSeq;
    currentJobShowPopup = Boolean(showPopup);

    currentItem = {
      id: `${jobSeq}`,
      status: 'translating',
      source,
      original: clean,
      translation: '',
      targetLang: resolvedTargetLang,
      provider: cfg.provider,
      fallbackFrom: '',
      warning: '',
      error: '',
      updatedAt: new Date().toISOString(),
    };
    bumpRevision();

    if (showPopup && cfg.popupEnabled) {
      sendPopupCommand({
        cmd: 'show',
        reusePosition: Boolean(reuseOverlayPosition),
        ui: uiBundle.overlay,
        targetLang: cfg.targetLang,
        languages: SUPPORTED_LANGUAGES,
        provider: uiBundle.overlay.translatingShort,
        text: uiBundle.overlay.translatingBody,
        original: clean,
      });
    }

    translateThought(clean, cfg, {
      cache,
      force: false,
      timeoutMs: 15_000,
      providerImpls,
      uiLocale,
      resolvedTargetLang,
    })
      .then((res) => {
        if (jobSeq !== currentJobSeq) return;
        const badges = uiBundle.panel.providerBadges;
        const pLabel = badges[res.provider] || PROVIDER_DISPLAY[res.provider] || res.provider;
        currentItem = {
          id: `${jobSeq}`,
          status: 'done',
          source,
          original: clean,
          translation: res.translated,
          targetLang: resolvedTargetLang,
          provider: res.provider,
          fallbackFrom: res.fallbackFrom || '',
          warning: res.warning || '',
          error: '',
          updatedAt: new Date().toISOString(),
        };
        bumpRevision();

        if (currentJobShowPopup && cfg.popupEnabled) {
          sendPopupCommand({
            cmd: 'update',
            isError: false,
            isFallback: Boolean(res.fallbackFrom),
            warning: res.warning || '',
            ui: uiBundle.overlay,
            targetLang: cfg.targetLang,
            languages: SUPPORTED_LANGUAGES,
            provider: res.fallbackFrom
              ? `${pLabel}${uiBundle.panel.providerFallbackSuffix}`
              : pLabel,
            text: res.translated,
            original: clean,
          });
        }
      })
      .catch((err) => {
        if (jobSeq !== currentJobSeq) return;
        const msg = err?.message || String(err);
        currentItem = {
          id: `${jobSeq}`,
          status: 'error',
          source,
          original: clean,
          translation: '',
          targetLang: resolvedTargetLang,
          provider: cfg.provider,
          fallbackFrom: '',
          warning: '',
          error: msg,
          updatedAt: new Date().toISOString(),
        };
        bumpRevision();

        if (currentJobShowPopup && cfg.popupEnabled) {
          sendPopupCommand({
            cmd: 'update',
            isError: true,
            isFallback: false,
            error: msg,
            warning: msg,
            ui: uiBundle.overlay,
            targetLang: cfg.targetLang,
            languages: SUPPORTED_LANGUAGES,
            provider: uiBundle.overlay.failedPrefix,
            text: `${uiBundle.overlay.failedPrefix}${msg}`,
            original: clean,
          });
        }
      });

    return { ok: true, id: `${jobSeq}` };
  }

  /**
   * Privacy-preserving clipboard handler: checks locally against transcript.jsonl.
   * Only triggers popup & translation if the copied string matches a thought block
   * recorded in Antigravity's local transcript.jsonl.
   */
  function handleClipboardCopy(rawText, { preShown = false } = {}) {
    const match = matchThoughtFromClipboard(rawText, {
      preferredConvId: activeConvHint,
      appDataDirs: getAppDataDirs(),
    });
    if (!match) {
      // Strict privacy invariant: NEVER send unmatched clipboard text to any translator!
      if (preShown && config.popupEnabled) {
        const { uiBundle } = computeLocaleContext(config);
        sendPopupCommand({
          cmd: 'not_matched',
          ui: uiBundle.overlay,
          targetLang: config.targetLang,
          languages: SUPPORTED_LANGUAGES,
          text: uiBundle.overlay.unmatchedBody,
        });
      }
      return null;
    }

    // Translate ONLY the canonical thought text from transcript.jsonl (never raw clipboard bytes)
    startTranslationJob(match.thought.thinking, {
      source: 'clipboard',
      showPopup: true,
      reuseOverlayPosition: Boolean(preShown),
    });
    return {
      conversationId: match.conversationId,
      stepIndex: match.thought.stepIndex,
    };
  }

  function translateTextDirect(body = {}) {
    const text = typeof body.text === 'string' ? body.text.trim() : '';
    if (!text) {
      const { uiBundle } = computeLocaleContext(config, body?.clientLocale || '');
      return { ok: false, error: uiBundle.panel.toastEmptyInput };
    }
    return startTranslationJob(text.slice(0, 20_000), {
      source: 'manual',
      showPopup: Boolean(body.showPopup),
    });
  }

  function translateLatestThought(body = {}, fallbackConvId = '') {
    const { uiBundle } = computeLocaleContext(config, body?.clientLocale || '');
    const dirs = getAppDataDirs();
    let convId =
      (typeof body.conversationId === 'string' && body.conversationId.trim()) ||
      fallbackConvId ||
      activeConvHint ||
      '';

    if (!convId || !isValidConversationId(convId)) {
      const recent = listRecentConversations(dirs, 1);
      if (recent.length > 0) convId = recent[0].id;
    }
    if (!convId || !isValidConversationId(convId)) {
      return { ok: false, error: uiBundle.panel.toastNoThought };
    }

    activeConvHint = convId;
    const resolved = resolveTranscriptPath(convId, dirs);
    if (!resolved) {
      return { ok: false, error: uiBundle.panel.toastNoThought };
    }
    const thoughts = readRecentThoughtsFast(resolved.transcriptPath, resolved.fullTranscriptPath);
    if (!thoughts.length) {
      return { ok: false, error: uiBundle.panel.toastNoThought };
    }

    const latest = thoughts[thoughts.length - 1];
    return startTranslationJob(latest.thinking, {
      source: 'latest',
      showPopup: false,
    });
  }

  function getCurrentState(query = {}, fallbackConvId = '') {
    const cfg = refreshConfigFromDisk();
    const conv =
      (typeof query.conversationId === 'string' && query.conversationId.trim()) ||
      fallbackConvId ||
      '';
    if (conv && isValidConversationId(conv)) {
      activeConvHint = conv;
    }

    const { uiLocale, resolvedTargetLang, uiBundle } = computeLocaleContext(
      cfg,
      typeof query.clientLocale === 'string' ? query.clientLocale : '',
    );

    const etag = createHash('sha256')
      .update(
        [
          revision,
          currentItem.id,
          currentItem.status,
          cfg.provider,
          activeModelForConfig(cfg),
          cfg.targetLang,
          uiLocale,
          resolvedTargetLang,
          cfg.popupEnabled,
        ].join('|'),
      )
      .digest('hex')
      .slice(0, 20);

    if (query.etag && query.etag === etag) {
      return { unchanged: true, etag };
    }

    const badges = uiBundle.panel.providerBadges;
    return {
      item: currentItem,
      configSummary: {
        provider: cfg.provider,
        providerLabel: badges[cfg.provider] || PROVIDER_DISPLAY[cfg.provider] || cfg.provider,
        model: activeModelForConfig(cfg),
        targetLang: cfg.targetLang,
        resolvedTargetLang,
        uiLocale,
        popupEnabled: cfg.popupEnabled,
      },
      ui: uiBundle,
      languages: SUPPORTED_LANGUAGES,
      cacheStats: cache.stats(),
      etag,
    };
  }

  function getConfigPayload(query = {}) {
    const cfg = refreshConfigFromDisk();
    const { uiBundle } = computeLocaleContext(
      cfg,
      typeof query.clientLocale === 'string' ? query.clientLocale : '',
    );
    return {
      config: getPublicConfig(cfg),
      ui: uiBundle,
      languages: SUPPORTED_LANGUAGES,
      cacheStats: cache.stats(),
      dataDir,
    };
  }

  function updateConfig(patch = {}) {
    if (typeof patch.clientLocale === 'string') {
      computeLocaleContext(config, patch.clientLocale);
    }
    config = saveConfig(patch, dataDir);
    syncPopupDaemon();
    const { uiBundle } = computeLocaleContext(config);
    sendPopupCommand({
      cmd: 'set_ui',
      ui: uiBundle.overlay,
      targetLang: config.targetLang,
      languages: SUPPORTED_LANGUAGES,
    });
    bumpRevision();
    return {
      ok: true,
      config: getPublicConfig(config),
      ui: uiBundle,
      languages: SUPPORTED_LANGUAGES,
      cacheStats: cache.stats(),
    };
  }

  function clearCache() {
    cache.clear();
    bumpRevision();
    return { ok: true, cacheStats: cache.stats() };
  }

  function startTestTranslation(body = {}) {
    const current = refreshConfigFromDisk();
    const draft = body && typeof body.config === 'object' ? body.config : null;
    const testCfg = draft
      ? normalizeConfig({
          ...current,
          ...draft,
          gemini: {
            ...current.gemini,
            ...(draft.gemini || {}),
            apiKey:
              draft.gemini?.clearApiKey
                ? ''
                : draft.gemini?.apiKey && !String(draft.gemini.apiKey).includes('••••')
                  ? draft.gemini.apiKey
                  : current.gemini.apiKey,
          },
          openai: {
            ...current.openai,
            ...(draft.openai || {}),
            apiKey:
              draft.openai?.clearApiKey
                ? ''
                : draft.openai?.apiKey && !String(draft.openai.apiKey).includes('••••')
                  ? draft.openai.apiKey
                  : current.openai.apiKey,
          },
          ollama: {
            ...current.ollama,
            ...(draft.ollama || {}),
          },
        })
      : current;

    const sample =
      typeof body.sample === 'string' && body.sample.trim()
        ? body.sample.trim().slice(0, 600)
        : TEST_SAMPLE_EN;

    const testId = randomUUID().slice(0, 12);
    const startedAt = Date.now();
    testRuns.set(testId, { status: 'pending', startedAt });
    if (testRuns.size > 30) testRuns.delete(testRuns.keys().next().value);

    const { uiLocale, resolvedTargetLang } = computeLocaleContext(testCfg);
    translateThought(sample, testCfg, {
      cache: null,
      force: true,
      timeoutMs: 15_000,
      providerImpls,
      uiLocale,
      resolvedTargetLang,
    })
      .then((res) => {
        testRuns.set(testId, {
          status: 'ok',
          latencyMs: Date.now() - startedAt,
          translated: res.translated,
          provider: res.provider,
          model: res.model || '',
          fallbackFrom: res.fallbackFrom || '',
          warning: res.warning || '',
        });
      })
      .catch((err) => {
        testRuns.set(testId, {
          status: 'error',
          latencyMs: Date.now() - startedAt,
          error: err?.message || String(err),
        });
      });

    return { ok: true, testId };
  }

  function getTestStatus(query = {}) {
    const id = typeof query.testId === 'string' ? query.testId : '';
    return testRuns.get(id) || { status: 'not_found' };
  }

  function dispose() {
    stopPopupDaemon();
  }

  syncPopupDaemon();
  process.on('exit', () => stopPopupDaemon());

  return {
    getCurrentState,
    translateTextDirect,
    translateLatestThought,
    handleClipboardCopy,
    getConfigPayload,
    updateConfig,
    clearCache,
    startTestTranslation,
    getTestStatus,
    dispose,
    cache,
  };
}

function readStatic(file) {
  return readFileSync(join(__dirname, file), 'utf-8');
}

export function startStandaloneServer(options = {}) {
  const port = Number.isInteger(options.port) ? options.port : 17395;
  const host = options.host || '127.0.0.1';
  const service = options.service || createThoughtPanelService(options);

  const server = createServer((req, res) => {
    const urlObj = new URL(req.url || '/', `http://${host}`);
    const pathname = urlObj.pathname;
    const method = (req.method || 'GET').toUpperCase();

    const sendJson = (obj, status = 200) => {
      res.writeHead(status, {
        'Content-Type': 'application/json; charset=utf-8',
        'Cache-Control': 'no-store',
      });
      res.end(JSON.stringify(obj));
    };

    const sendText = (text, contentType, status = 200) => {
      res.writeHead(status, {
        'Content-Type': contentType,
        'Cache-Control': 'no-store',
      });
      res.end(text);
    };

    if (method === 'GET' && pathname === '/') {
      return sendText(readStatic('index.html'), 'text/html; charset=utf-8');
    }
    if (method === 'GET' && pathname === '/preload.js') {
      return sendText(STANDALONE_PRELOAD_JS, 'application/javascript; charset=utf-8');
    }
    if (method === 'GET' && STATIC_FILES[pathname]) {
      const [file, contentType] = STATIC_FILES[pathname];
      return sendText(readStatic(file), contentType);
    }

    const query = Object.fromEntries(urlObj.searchParams.entries());

    if (method === 'GET' && pathname === '/api/current') {
      return sendJson(service.getCurrentState(query));
    }
    if (method === 'GET' && pathname === '/api/config') {
      return sendJson(service.getConfigPayload(query));
    }
    if (method === 'GET' && pathname === '/api/test-status') {
      return sendJson(service.getTestStatus(query));
    }

    if (method === 'POST') {
      const origin = req.headers.origin || '';
      if (origin && !/^https?:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/i.test(origin)) {
        return sendJson({ ok: false, error: 'Forbidden cross-origin request' }, 403);
      }
      const ctype = String(req.headers['content-type'] || '').toLowerCase();
      if (ctype && !ctype.includes('application/json')) {
        return sendJson({ ok: false, error: 'Expected application/json' }, 415);
      }
      const chunks = [];
      let totalBytes = 0;
      let aborted = false;
      req.on('data', (c) => {
        if (aborted) return;
        totalBytes += c.length;
        if (totalBytes > 1024 * 1024) {
          aborted = true;
          sendJson({ ok: false, error: 'Payload too large' }, 413);
          req.destroy();
          return;
        }
        chunks.push(c);
      });
      req.on('end', () => {
        if (aborted) return;
        let body = {};
        try {
          const raw = Buffer.concat(chunks).toString('utf-8');
          if (raw.trim()) body = JSON.parse(raw);
        } catch {
          return sendJson({ ok: false, error: 'Invalid JSON body' }, 400);
        }
        if (pathname === '/api/translate-text') return sendJson(service.translateTextDirect(body));
        if (pathname === '/api/translate-latest') return sendJson(service.translateLatestThought(body));
        if (pathname === '/api/clipboard-copy') {
          const hit = service.handleClipboardCopy(body?.text || '', {
            preShown: Boolean(body?.preShown),
          });
          return sendJson({ ok: Boolean(hit), match: hit });
        }
        if (pathname === '/api/config') return sendJson(service.updateConfig(body));
        if (pathname === '/api/clear-cache') return sendJson(service.clearCache());
        if (pathname === '/api/test') return sendJson(service.startTestTranslation(body));
        return sendJson({ error: 'Not found' }, 404);
      });
      return;
    }

    return sendJson({ error: 'Not found' }, 404);
  });

  server.on('close', () => service.dispose());

  return new Promise((resolve, reject) => {
    server.on('error', reject);
    server.listen(port, host, () => {
      const addr = server.address();
      resolve({
        server,
        service,
        port: typeof addr === 'object' && addr ? addr.port : port,
        url: `http://${host}:${typeof addr === 'object' && addr ? addr.port : port}/`,
      });
    });
  });
}

async function boot() {
  const forceStandalone = process.argv.includes('--standalone');
  const portArg = process.argv.find((a) => a.startsWith('--port='));
  const standalonePort = portArg ? Number(portArg.slice('--port='.length)) : 17395;

  let sidecarSdk = null;
  if (!forceStandalone) {
    try {
      sidecarSdk = await import('sidecar_sdk');
    } catch {
      sidecarSdk = null;
    }
  }

  if (sidecarSdk && sidecarSdk.SidecarApp) {
    const { SidecarApp, Response } = sidecarSdk;
    const app = new SidecarApp();
    const service = createThoughtPanelService();

    app.page('/', () => readStatic('index.html'));

    for (const [route, [file, contentType]] of Object.entries(STATIC_FILES)) {
      app.api(route, () => new Response(readStatic(file), { contentType }), 'GET');
    }

    app.api('/api/current', (data) => service.getCurrentState(data || {}, app.config?.conversationId || ''), 'GET');
    app.api('/api/translate-text', (data) => service.translateTextDirect(data || {}), 'POST');
    app.api('/api/translate-latest', (data) => service.translateLatestThought(data || {}, app.config?.conversationId || ''), 'POST');
    app.api('/api/clipboard-copy', (data) => {
      const hit = service.handleClipboardCopy(data?.text || '', {
        preShown: Boolean(data?.preShown),
      });
      return { ok: Boolean(hit), match: hit };
    }, 'POST');
    app.api('/api/config', (data) => service.getConfigPayload(data || {}), 'GET');
    app.api('/api/config', (data) => service.updateConfig(data || {}), 'POST');
    app.api('/api/clear-cache', () => service.clearCache(), 'POST');
    app.api('/api/test', (data) => service.startTestTranslation(data || {}), 'POST');
    app.api('/api/test-status', (data) => service.getTestStatus(data || {}), 'GET');

    app.run();
    return;
  }

  const started = await startStandaloneServer({
    port: Number.isFinite(standalonePort) ? standalonePort : 17395,
  });
  console.log(`[antigravity-thought-language] 獨立預覽模式已啟動：${started.url}`);
}

const isEntrypoint =
  process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;
if (isEntrypoint) {
  boot();
}
