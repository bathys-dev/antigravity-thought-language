(() => {
  const POLL_MS = 500;
  const POLL_HIDDEN_MS = 2500;

  const $ = (id) => document.getElementById(id);

  const clientLocale =
    window.sidecar?.locale ||
    document.documentElement.getAttribute('data-agy-locale') ||
    navigator.language ||
    '';

  const state = {
    etag: '',
    lastRenderedItemId: '',
    currentTranslation: '',
    currentItemStatus: 'empty',
    settingsOpen: false,
    clearGeminiKey: false,
    clearOpenaiKey: false,
    pollTimer: null,
    toastTimer: null,
    ui: null,
    languages: [],
    langOptionsKey: '',
    targetLang: 'auto',
  };

  // ---------- Host Theme Sync ----------
  function syncScheme() {
    const probe = document.createElement('span');
    probe.style.cssText = 'position:absolute;visibility:hidden;color:var(--background, #f6f7f9)';
    document.documentElement.appendChild(probe);
    const c = getComputedStyle(probe).color;
    probe.remove();
    const nums = (c.match(/[\d.]+/g) || []).map(Number);
    if (nums.length < 3) return;
    const scale = c.startsWith('color(') ? 1 : 255;
    const [r, g, b] = nums.slice(0, 3).map((v) => v / scale);
    const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    const theme = lum < 0.5 ? 'dark' : 'light';
    if (document.documentElement.dataset.theme !== theme) {
      document.documentElement.dataset.theme = theme;
    }
  }
  syncScheme();
  new MutationObserver(syncScheme).observe(document.documentElement, {
    attributes: true,
    attributeFilter: ['style'],
  });

  // ---------- Fetch Helpers ----------
  async function apiGet(path, { backgroundPoll = false } = {}) {
    const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
    const init = backgroundPoll
      ? { method: 'GET', headers: { 'X-Sidecar-Background-Poll': '1' } }
      : { method: 'GET' };
    const res = await f(path, init);
    if (!res.ok) throw new Error(`${path}: HTTP ${res.status}`);
    return res.json();
  }

  async function apiPost(path, payload = {}) {
    const f = window.sidecar?.fetch ? window.sidecar.fetch.bind(window.sidecar) : fetch;
    const res = await f(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ ...payload, clientLocale }),
    });
    if (!res.ok) throw new Error(`${path}: HTTP ${res.status}`);
    return res.json();
  }

  const esc = (s) =>
    String(s ?? '').replace(/[&<>"']/g, (c) => ({
      '&': '&amp;',
      '<': '&lt;',
      '>': '&gt;',
      '"': '&quot;',
      "'": '&#39;',
    }[c]));

  function t(key, fallback = '') {
    return state.ui?.panel?.[key] ?? fallback;
  }

  function showToast(msg) {
    const el = $('toast');
    el.textContent = msg;
    el.classList.remove('hidden');
    clearTimeout(state.toastTimer);
    state.toastTimer = setTimeout(() => el.classList.add('hidden'), 2000);
  }

  function renderParagraphs(text) {
    const paras = String(text ?? '')
      .split(/\n{2,}/)
      .map((p) => p.trim())
      .filter(Boolean);
    return paras
      .map((p) => {
        const lines = p
          .split('\n')
          .map((line) => esc(line).replace(/`([^`\n]+)`/g, '<code>$1</code>'))
          .join('<br>');
        return `<p>${lines}</p>`;
      })
      .join('');
  }

  function populateLanguageSelects(languages, followLabel, selectedCode) {
    const list = Array.isArray(languages) ? languages : [];
    const key = `${followLabel}|${list.map((l) => l.code).join(',')}`;
    const selects = [$('quick-target-lang'), $('cfg-target-lang')];

    if (state.langOptionsKey !== key) {
      state.langOptionsKey = key;
      const html = [
        `<option value="auto">${esc(followLabel || '🌐 Follow Antigravity')}</option>`,
        ...list.map((l) => {
          const label =
            l.nativeName && l.nativeName !== l.enName
              ? `${l.nativeName} (${l.enName})`
              : l.nativeName || l.code;
          return `<option value="${esc(l.code)}">${esc(label)}</option>`;
        }),
      ].join('');
      for (const sel of selects) {
        if (sel) sel.innerHTML = html;
      }
    }

    const val = selectedCode || 'auto';
    if ($('quick-target-lang') && document.activeElement !== $('quick-target-lang')) {
      $('quick-target-lang').value = val;
    }
    if ($('cfg-target-lang') && !state.settingsOpen) {
      $('cfg-target-lang').value = val;
    }
  }

  function applyUiLocalization(ui, languages, targetLang, popupEnabled) {
    if (!ui || !ui.panel) return;
    state.ui = ui;
    if (Array.isArray(languages) && languages.length) {
      state.languages = languages;
    }
    const p = ui.panel;

    document.documentElement.lang = ui.uiLocale || 'en';
    document.title = p.appTitle;
    $('app-title').textContent = p.appTitle;
    $('popup-badge').title = p.tipPopupBadge;
    $('popup-badge-text').textContent = popupEnabled ? p.popupOn : p.popupOff;
    $('btn-latest').textContent = p.btnLatest;
    $('btn-latest').title = p.tipLatest;
    $('btn-settings').title = p.tipSettings;
    $('btn-settings').setAttribute('aria-label', p.tipSettings);

    $('quick-target-lang').title = p.cfgTargetLangLabel;
    $('quick-target-lang').setAttribute('aria-label', p.cfgTargetLangLabel);
    $('btn-copy-out').textContent = p.btnCopyOut;
    $('btn-copy-out').title = p.btnCopyOut;
    $('source-title').textContent = p.sourceTitle;
    $('btn-clear-in').textContent = p.btnClear;
    $('btn-clear-in').title = p.btnClear;
    $('input-text').placeholder = p.inputPlaceholder;
    $('shortcut-hint').textContent = p.shortcutHint;
    $('btn-translate').textContent = p.btnTranslate;

    $('settings-panel').setAttribute('aria-label', p.settingsTitle);
    $('settings-title').textContent = p.settingsTitle;
    $('btn-close-settings').title = p.btnClose;
    $('btn-close-settings').setAttribute('aria-label', p.btnClose);
    $('cfg-popup-label').textContent = p.cfgPopupLabel;
    $('cfg-popup-hint').textContent = p.cfgPopupHint;
    $('cfg-target-lang-label').textContent = p.cfgTargetLangLabel;
    $('cfg-provider-label').textContent = p.cfgProviderLabel;

    $('opt-provider-google').textContent = p.providerOptGoogle;
    $('opt-provider-gemini').textContent = p.providerOptGemini;
    $('opt-provider-openai').textContent = p.providerOptOpenai;
    $('opt-provider-ollama').textContent = p.providerOptOllama;

    if ($('lbl-gemini-key') && p.lblGeminiKey) $('lbl-gemini-key').textContent = p.lblGeminiKey;
    if ($('lbl-gemini-url') && p.lblApiBaseUrl) $('lbl-gemini-url').textContent = p.lblApiBaseUrl;
    if ($('lbl-openai-key') && p.lblApiKey) $('lbl-openai-key').textContent = p.lblApiKey;
    if ($('lbl-openai-url') && p.lblApiBaseUrl) $('lbl-openai-url').textContent = p.lblApiBaseUrl;
    if ($('lbl-ollama-url') && p.lblOllamaUrl) $('lbl-ollama-url').textContent = p.lblOllamaUrl;

    $('lbl-gemini-model').textContent = p.lblModel;
    $('lbl-openai-model').textContent = p.lblModel;
    $('lbl-ollama-model').textContent = p.lblModel;
    $('btn-clear-gemini-key').textContent = p.lblClearKey;
    $('btn-clear-openai-key').textContent = p.lblClearKey;

    $('cfg-fallback-label').textContent = p.cfgFallbackLabel;
    $('btn-test').textContent = p.btnTest;
    $('lbl-clear-cache').textContent = p.btnClearCache;
    $('btn-save').textContent = p.btnSave;

    $('output-body').dir = ui.targetIsRtl ? 'rtl' : 'ltr';
    if (state.currentItemStatus === 'empty') {
      $('output-body').textContent = p.placeholderBody;
    }

    populateLanguageSelects(state.languages, p.followAgLabel, targetLang);
  }

  function renderState(data) {
    const summary = data.configSummary;
    if (summary) {
      state.targetLang = summary.targetLang || 'auto';
      applyUiLocalization(
        data.ui,
        data.languages,
        state.targetLang,
        summary.popupEnabled !== false,
      );
      $('provider-pill').textContent = summary.providerLabel || 'Google';
      $('popup-badge').classList.toggle('off', !summary.popupEnabled);
    }

    if (data.cacheStats) {
      $('cache-count').textContent = String(data.cacheStats.entries || 0);
    }

    const item = data.item;
    if (!item || item.status === 'empty') {
      state.currentItemStatus = 'empty';
      return;
    }
    state.currentItemStatus = item.status;

    const outEl = $('output-body');
    const inEl = $('input-text');

    if (item.id !== state.lastRenderedItemId) {
      state.lastRenderedItemId = item.id;
      if (document.activeElement !== inEl || item.source !== 'manual') {
        inEl.value = item.original || '';
      }
    }

    if (item.status === 'translating') {
      outEl.className = 'output-body is-placeholder';
      outEl.textContent = t('translatingBody', 'Translating…');
      state.currentTranslation = '';
    } else if (item.status === 'error') {
      outEl.className = 'output-body is-error';
      outEl.textContent = `${t('failedPrefix', 'Error: ')}${item.error}`;
      state.currentTranslation = '';
    } else if (item.status === 'done') {
      outEl.className = 'output-body';
      outEl.innerHTML = renderParagraphs(item.translation);
      state.currentTranslation = item.translation || '';
    }
  }

  async function pollCurrent({ force = false } = {}) {
    clearTimeout(state.pollTimer);
    try {
      const qs = new URLSearchParams();
      const convId = window.sidecar?.conversationId || '';
      if (convId) qs.set('conversationId', convId);
      if (clientLocale) qs.set('clientLocale', clientLocale);
      if (!force && state.etag) qs.set('etag', state.etag);

      const data = await apiGet(`/api/current?${qs.toString()}`, { backgroundPoll: !force });
      if (!data.unchanged) {
        state.etag = data.etag || '';
        renderState(data);
      }
    } catch {
      // ignore transient error
    } finally {
      const delay = document.hidden ? POLL_HIDDEN_MS : POLL_MS;
      state.pollTimer = setTimeout(() => pollCurrent(), delay);
    }
  }

  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) pollCurrent({ force: false });
  });

  // ---------- Quick Target Language Switcher ----------
  $('quick-target-lang').addEventListener('change', async () => {
    const newLang = $('quick-target-lang').value || 'auto';
    state.targetLang = newLang;
    if ($('cfg-target-lang')) $('cfg-target-lang').value = newLang;
    try {
      const res = await apiPost('/api/config', { targetLang: newLang });
      if (res.ui) {
        applyUiLocalization(
          res.ui,
          res.languages,
          res.config?.targetLang || newLang,
          res.config?.popupEnabled !== false,
        );
      }
      state.etag = '';
      const existingInput = $('input-text').value.trim();
      if (existingInput) {
        await apiPost('/api/translate-text', { text: existingInput });
      }
      pollCurrent({ force: true });
    } catch (err) {
      showToast(`${t('toastSaveFailed', 'Failed: ')}${err.message}`);
    }
  });

  // ---------- Translator Actions ----------
  async function submitInputTranslation() {
    const text = $('input-text').value.trim();
    if (!text) {
      showToast(t('toastEmptyInput', 'Please enter text first'));
      $('input-text').focus();
      return;
    }
    try {
      await apiPost('/api/translate-text', { text });
      state.etag = '';
      pollCurrent({ force: true });
    } catch (err) {
      showToast(`${t('toastReqFailed', 'Error: ')}${err.message}`);
    }
  }

  $('btn-translate').addEventListener('click', submitInputTranslation);

  $('input-text').addEventListener('keydown', (e) => {
    if ((e.ctrlKey || e.metaKey) && e.key === 'Enter') {
      e.preventDefault();
      submitInputTranslation();
    }
  });

  $('btn-clear-in').addEventListener('click', () => {
    $('input-text').value = '';
    $('output-body').className = 'output-body is-placeholder';
    $('output-body').textContent = t('placeholderBody', '');
    state.currentTranslation = '';
    state.currentItemStatus = 'empty';
    $('input-text').focus();
  });

  $('btn-copy-out').addEventListener('click', async () => {
    if (!state.currentTranslation) {
      showToast(t('toastNoTranslation', 'Nothing to copy'));
      return;
    }
    try {
      await navigator.clipboard.writeText(state.currentTranslation);
      showToast(t('toastCopied', 'Copied'));
    } catch {
      showToast(t('toastCopyManual', 'Select text to copy manually'));
    }
  });

  $('btn-latest').addEventListener('click', async () => {
    const convId = window.sidecar?.conversationId || '';
    try {
      const res = await apiPost('/api/translate-latest', { conversationId: convId });
      if (!res.ok) {
        showToast(res.error || t('toastNoThought', 'No thought found'));
        return;
      }
      state.etag = '';
      pollCurrent({ force: true });
    } catch {
      showToast(t('toastLatestFailed', 'Failed to read latest thought'));
    }
  });

  // ---------- Settings ----------
  function syncProviderBoxes() {
    const provider = $('cfg-provider').value;
    $('provider-gemini').classList.toggle('hidden', provider !== 'gemini');
    $('provider-openai').classList.toggle('hidden', provider !== 'openai');
    $('provider-ollama').classList.toggle('hidden', provider !== 'ollama');
    $('fallback-row').classList.toggle('hidden', provider === 'google_free');
  }

  async function openSettings() {
    state.settingsOpen = true;
    state.clearGeminiKey = false;
    state.clearOpenaiKey = false;
    $('settings-panel').classList.remove('hidden');
    $('btn-settings').setAttribute('aria-expanded', 'true');
    $('test-result').classList.add('hidden');

    try {
      const qs = clientLocale ? `?clientLocale=${encodeURIComponent(clientLocale)}` : '';
      const data = await apiGet(`/api/config${qs}`);
      const c = data.config;
      if (data.ui) {
        applyUiLocalization(data.ui, data.languages, c.targetLang || 'auto', c.popupEnabled !== false);
      }
      $('cache-count').textContent = String(data.cacheStats?.entries || 0);
      $('cfg-popup').checked = c.popupEnabled !== false;
      $('cfg-target-lang').value = c.targetLang || 'auto';
      $('cfg-provider').value = c.provider || 'google_free';
      $('cfg-fallback').checked = c.fallbackToGoogleFree !== false;

      $('cfg-gemini-key').value = '';
      $('cfg-gemini-key').placeholder = c.gemini.hasApiKey
        ? `${c.gemini.apiKeyMasked}`
        : t('keyInputPlaceholder', 'Enter API Key');
      $('btn-clear-gemini-key').classList.toggle('hidden', !c.gemini.hasApiKey);
      $('hint-gemini-key').textContent = c.gemini.hasEnvKey
        ? t('envKeyDetected', 'GEMINI_API_KEY detected.')
        : '';
      $('cfg-gemini-model').value = c.gemini.model || 'gemini-2.5-flash-lite';
      $('cfg-gemini-url').value = c.gemini.baseUrl || 'https://generativelanguage.googleapis.com';

      $('cfg-openai-key').value = '';
      $('cfg-openai-key').placeholder = c.openai.hasApiKey
        ? `${c.openai.apiKeyMasked}`
        : t('keyInputPlaceholder', 'sk-...');
      $('btn-clear-openai-key').classList.toggle('hidden', !c.openai.hasApiKey);
      $('hint-openai-key').textContent = c.openai.hasEnvKey
        ? t('envOpenaiKeyDetected', 'OPENAI_API_KEY detected.')
        : '';
      $('cfg-openai-model').value = c.openai.model || 'gpt-4o-mini';
      $('cfg-openai-url').value = c.openai.baseUrl || 'https://api.openai.com/v1';

      $('cfg-ollama-model').value = c.ollama.model || 'qwen2.5:7b';
      $('cfg-ollama-url').value = c.ollama.baseUrl || 'http://127.0.0.1:11434';

      syncProviderBoxes();
    } catch {
      showToast(t('toastReadCfgFailed', 'Failed to read settings'));
    }
  }

  function closeSettings() {
    state.settingsOpen = false;
    $('settings-panel').classList.add('hidden');
    $('btn-settings').setAttribute('aria-expanded', 'false');
  }

  function collectDraftConfig() {
    return {
      popupEnabled: $('cfg-popup').checked,
      targetLang: $('cfg-target-lang').value || 'auto',
      provider: $('cfg-provider').value,
      fallbackToGoogleFree: $('cfg-fallback').checked,
      gemini: {
        apiKey: $('cfg-gemini-key').value.trim(),
        clearApiKey: state.clearGeminiKey,
        model: $('cfg-gemini-model').value.trim(),
        baseUrl: $('cfg-gemini-url').value.trim(),
      },
      openai: {
        apiKey: $('cfg-openai-key').value.trim(),
        clearApiKey: state.clearOpenaiKey,
        model: $('cfg-openai-model').value.trim(),
        baseUrl: $('cfg-openai-url').value.trim(),
      },
      ollama: {
        model: $('cfg-ollama-model').value.trim(),
        baseUrl: $('cfg-ollama-url').value.trim(),
      },
    };
  }

  $('btn-settings').addEventListener('click', () => {
    if (state.settingsOpen) closeSettings();
    else openSettings();
  });
  $('btn-close-settings').addEventListener('click', closeSettings);
  $('cfg-provider').addEventListener('change', syncProviderBoxes);

  $('btn-clear-gemini-key').addEventListener('click', () => {
    state.clearGeminiKey = true;
    $('cfg-gemini-key').value = '';
    $('cfg-gemini-key').placeholder = t('keyInputPlaceholder', 'Enter API Key');
    $('btn-clear-gemini-key').classList.add('hidden');
    showToast(t('toastKeyClearedSave', 'Will clear on Save'));
  });

  $('btn-clear-openai-key').addEventListener('click', () => {
    state.clearOpenaiKey = true;
    $('cfg-openai-key').value = '';
    $('cfg-openai-key').placeholder = 'sk-...';
    $('btn-clear-openai-key').classList.add('hidden');
    showToast(t('toastKeyClearedSave', 'Will clear on Save'));
  });

  $('btn-save').addEventListener('click', async () => {
    try {
      const draft = collectDraftConfig();
      const res = await apiPost('/api/config', draft);
      if (res.ui) {
        applyUiLocalization(
          res.ui,
          res.languages,
          res.config?.targetLang || draft.targetLang,
          res.config?.popupEnabled !== false,
        );
      }
      state.etag = '';
      closeSettings();
      showToast(t('toastSaved', 'Saved'));
      const existingInput = $('input-text').value.trim();
      if (existingInput) {
        await apiPost('/api/translate-text', { text: existingInput });
      }
      pollCurrent({ force: true });
    } catch (err) {
      showToast(`${t('toastSaveFailed', 'Save failed: ')}${err.message}`);
    }
  });

  $('btn-clear-cache').addEventListener('click', async () => {
    try {
      await apiPost('/api/clear-cache', {});
      $('cache-count').textContent = '0';
      showToast(t('toastCacheCleared', 'Cache cleared'));
    } catch {
      showToast(t('toastClearFailed', 'Failed to clear cache'));
    }
  });

  $('btn-test').addEventListener('click', async () => {
    const box = $('test-result');
    box.className = 'test-result';
    box.textContent = t('testRunning', 'Testing…');
    box.classList.remove('hidden');

    try {
      const start = await apiPost('/api/test', { config: collectDraftConfig() });
      const testId = start.testId;
      const deadline = Date.now() + 18_000;

      while (Date.now() < deadline) {
        await new Promise((r) => setTimeout(r, 350));
        const st = await apiGet(`/api/test-status?testId=${encodeURIComponent(testId)}`);
        if (st.status === 'ok') {
          const badges = state.ui?.panel?.providerBadges || {};
          const pName = badges[st.provider] || st.provider;
          const fbSuffix = st.fallbackFrom ? state.ui?.panel?.providerFallbackSuffix || '' : '';
          box.className = 'test-result ok';
          box.textContent = `[${pName}${fbSuffix} · ${st.latencyMs} ms] ${st.translated}`;
          return;
        }
        if (st.status === 'error') {
          box.className = 'test-result error';
          box.textContent = `${t('testFailed', 'Test failed: ')}${st.error}`;
          return;
        }
      }
      box.className = 'test-result error';
      box.textContent = `${t('testFailed', 'Test failed: ')}Timeout`;
    } catch (err) {
      box.className = 'test-result error';
      box.textContent = `${t('testFailed', 'Test failed: ')}${err.message}`;
    }
  });

  // Boot
  pollCurrent({ force: true });
})();
