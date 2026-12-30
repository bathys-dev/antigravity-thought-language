(() => {
  const POLL_MS = 500;
  const POLL_HIDDEN_MS = 2500;
  const PLACEHOLDER_TEXT =
    '在左側複製「已思考」內容，滑鼠旁會自動彈出懸浮翻譯窗並同步顯示於此；也可點右上角「⚡ 翻譯最新思考」，或直接在下方貼上文字翻譯。';

  const $ = (id) => document.getElementById(id);

  const state = {
    etag: '',
    lastRenderedItemId: '',
    currentTranslation: '',
    settingsOpen: false,
    clearGeminiKey: false,
    clearOpenaiKey: false,
    pollTimer: null,
    toastTimer: null,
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
      body: JSON.stringify(payload),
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

  function renderState(data) {
    const summary = data.configSummary;
    if (summary) {
      $('lang-label').textContent =
        summary.targetLang === 'zh-CN' ? '簡體中文譯文' : '繁體中文譯文';
      $('provider-pill').textContent = summary.providerLabel || 'Google 免費';

      const badge = $('popup-badge');
      badge.classList.toggle('off', !summary.popupEnabled);
      $('popup-badge-text').textContent = summary.popupEnabled ? '彈窗已啟用' : '彈窗已關閉';
    }

    if (data.cacheStats) {
      $('cache-count').textContent = String(data.cacheStats.entries || 0);
    }

    const item = data.item;
    if (!item || item.status === 'empty') return;

    const outEl = $('output-body');
    const inEl = $('input-text');

    // Auto-sync input textarea whenever a new job arrives from clipboard or "翻譯最新思考"
    if (item.id !== state.lastRenderedItemId) {
      state.lastRenderedItemId = item.id;
      if (document.activeElement !== inEl || item.source !== 'manual') {
        inEl.value = item.original || '';
      }
    }

    if (item.status === 'translating') {
      outEl.className = 'output-body is-placeholder';
      outEl.textContent = '正在翻譯為中文…';
      state.currentTranslation = '';
    } else if (item.status === 'error') {
      outEl.className = 'output-body is-error';
      outEl.textContent = `翻譯失敗：${item.error}`;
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

  // ---------- Translator Actions ----------
  async function submitInputTranslation() {
    const text = $('input-text').value.trim();
    if (!text) {
      showToast('請先貼上或輸入英文內容');
      $('input-text').focus();
      return;
    }
    try {
      await apiPost('/api/translate-text', { text });
      state.etag = '';
      pollCurrent({ force: true });
    } catch (err) {
      showToast(`翻譯請求失敗：${err.message}`);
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
    $('output-body').textContent = PLACEHOLDER_TEXT;
    state.currentTranslation = '';
    $('input-text').focus();
  });

  $('btn-copy-out').addEventListener('click', async () => {
    if (!state.currentTranslation) {
      showToast('目前尚無可複製的譯文');
      return;
    }
    try {
      await navigator.clipboard.writeText(state.currentTranslation);
      showToast('已複製中文譯文');
    } catch {
      showToast('請直接選取譯文複製');
    }
  });

  $('btn-latest').addEventListener('click', async () => {
    const convId = window.sidecar?.conversationId || '';
    try {
      const res = await apiPost('/api/translate-latest', { conversationId: convId });
      if (!res.ok) {
        showToast(res.error || '目前沒有可翻譯的思維鏈');
        return;
      }
      state.etag = '';
      pollCurrent({ force: true });
    } catch {
      showToast('讀取最新思考失敗');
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

  function setLangButtons(lang) {
    document.querySelectorAll('.seg-btn[data-lang]').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.lang === lang);
    });
  }

  function getSelectedLang() {
    const active = document.querySelector('.seg-btn[data-lang].active');
    return active ? active.dataset.lang : 'zh-TW';
  }

  async function openSettings() {
    state.settingsOpen = true;
    state.clearGeminiKey = false;
    state.clearOpenaiKey = false;
    $('settings-panel').classList.remove('hidden');
    $('btn-settings').setAttribute('aria-expanded', 'true');
    $('test-result').classList.add('hidden');

    try {
      const data = await apiGet('/api/config');
      const c = data.config;
      $('cache-count').textContent = String(data.cacheStats?.entries || 0);
      $('cfg-popup').checked = c.popupEnabled !== false;
      setLangButtons(c.targetLang || 'zh-TW');
      $('cfg-provider').value = c.provider || 'google_free';
      $('cfg-fallback').checked = c.fallbackToGoogleFree !== false;

      $('cfg-gemini-key').value = '';
      $('cfg-gemini-key').placeholder = c.gemini.hasApiKey
        ? `已儲存：${c.gemini.apiKeyMasked}（留空維持不變）`
        : '輸入 Gemini API Key';
      $('btn-clear-gemini-key').classList.toggle('hidden', !c.gemini.hasApiKey);
      $('hint-gemini-key').textContent = c.gemini.hasEnvKey
        ? '已偵測到環境變數 GEMINI_API_KEY。'
        : '';
      $('cfg-gemini-model').value = c.gemini.model || 'gemini-2.5-flash-lite';
      $('cfg-gemini-url').value = c.gemini.baseUrl || 'https://generativelanguage.googleapis.com';

      $('cfg-openai-key').value = '';
      $('cfg-openai-key').placeholder = c.openai.hasApiKey
        ? `已儲存：${c.openai.apiKeyMasked}（留空維持不變）`
        : 'sk-...';
      $('btn-clear-openai-key').classList.toggle('hidden', !c.openai.hasApiKey);
      $('hint-openai-key').textContent = '';
      $('cfg-openai-model').value = c.openai.model || 'gpt-4o-mini';
      $('cfg-openai-url').value = c.openai.baseUrl || 'https://api.openai.com/v1';

      $('cfg-ollama-model').value = c.ollama.model || 'qwen2.5:7b';
      $('cfg-ollama-url').value = c.ollama.baseUrl || 'http://127.0.0.1:11434';

      syncProviderBoxes();
    } catch {
      showToast('讀取設定失敗');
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
      targetLang: getSelectedLang(),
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

  document.querySelectorAll('.seg-btn[data-lang]').forEach((btn) => {
    btn.addEventListener('click', () => setLangButtons(btn.dataset.lang));
  });

  $('btn-clear-gemini-key').addEventListener('click', () => {
    state.clearGeminiKey = true;
    $('cfg-gemini-key').value = '';
    $('cfg-gemini-key').placeholder = '儲存後將清除已存金鑰';
    $('btn-clear-gemini-key').classList.add('hidden');
  });

  $('btn-clear-openai-key').addEventListener('click', () => {
    state.clearOpenaiKey = true;
    $('cfg-openai-key').value = '';
    $('cfg-openai-key').placeholder = '儲存後將清除已存金鑰';
    $('btn-clear-openai-key').classList.add('hidden');
  });

  $('btn-save').addEventListener('click', async () => {
    try {
      await apiPost('/api/config', collectDraftConfig());
      state.etag = '';
      showToast('設定已儲存');
      closeSettings();
      pollCurrent({ force: true });
    } catch {
      showToast('儲存失敗');
    }
  });

  $('btn-clear-cache').addEventListener('click', async () => {
    await apiPost('/api/clear-cache', {});
    $('cache-count').textContent = '0';
    showToast('快取已清除');
  });

  $('btn-test').addEventListener('click', async () => {
    const box = $('test-result');
    box.className = 'test-result';
    box.textContent = '正在測試連線…';
    box.classList.remove('hidden');
    try {
      const { testId } = await apiPost('/api/test', { config: collectDraftConfig() });
      for (let i = 0; i < 45; i += 1) {
        await new Promise((r) => setTimeout(r, 300));
        const st = await apiGet(`/api/test-status?testId=${encodeURIComponent(testId)}`);
        if (st.status === 'ok') {
          box.className = 'test-result ok';
          box.innerHTML = `<strong>連線正常</strong> (${st.latencyMs} ms)<br><div style="margin-top:5px">${esc(st.translated)}</div>`;
          return;
        }
        if (st.status === 'error') {
          box.className = 'test-result error';
          box.textContent = `失敗：${st.error}`;
          return;
        }
      }
    } catch (err) {
      box.className = 'test-result error';
      box.textContent = `失敗：${err.message}`;
    }
  });

  pollCurrent({ force: true });
})();
