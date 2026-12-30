import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { startStandaloneServer } from '../sidecars/thought_panel/main.mjs';

async function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

test('Minimal v2 Sidecar translates zero background items, matches transcript clipboard safely, and serves embedded translator', async () => {
  const root = mkdtempSync(join(tmpdir(), 'tt-zh-v2-'));
  const dataDir = join(root, 'data');
  const appDataDir = join(root, 'appdata');
  const convId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
  const logsDir = join(appDataDir, 'brain', convId, '.system_generated', 'logs');
  mkdirSync(logsDir, { recursive: true });

  writeFileSync(
    join(logsDir, 'transcript.jsonl'),
    [
      JSON.stringify({
        step_index: 0,
        type: 'USER_INPUT',
        content: '<USER_REQUEST>\nTest minimal translator\n</USER_REQUEST>',
      }),
      JSON.stringify({
        step_index: 1,
        type: 'PLANNER_RESPONSE',
        thinking: 'First thought block inside transcript file for privacy match verification.',
      }),
      JSON.stringify({
        step_index: 2,
        type: 'PLANNER_RESPONSE',
        thinking: 'Latest thought block ready for one-click translation.',
      }),
    ].join('\n') + '\n',
    'utf-8',
  );

    const appStoragePath = join(root, 'app_storage.json');
  writeFileSync(appStoragePath, JSON.stringify({ 'agy.i18n.locale': 'zh-TW' }), 'utf-8');

  const calls = [];
  const { server, url, service } = await startStandaloneServer({
    port: 0,
    dataDir,
    appStoragePath,
    disablePopupHost: true,
    findAppDataDirs: () => [appDataDir],
    providerImpls: {
      google_free: async (text, cfg) => {
        calls.push({ text, tl: cfg.targetLang });
        await sleep(20);
        if (cfg.targetLang === 'es') {
          return `Traducción completa al español verificada para el bloque de pensamiento número uno.`;
        }
        return `【繁體中文譯文】這是用來驗證本機對話紀錄隱私比對的第一段完整思維鏈翻譯結果。`;
      },
    },
  });

  try {
    // 1. Static files load cleanly
    for (const p of ['/', '/preload.js', '/styles.css', '/app.js']) {
      const res = await fetch(`${url}${p.slice(1)}`);
      assert.equal(res.status, 200);
    }

    // 2. Initial state sends ZERO automatic requests!
    const init = await (await fetch(`${url}api/current?conversationId=${convId}`)).json();
    assert.equal(init.item.status, 'empty');
    assert.equal(calls.length, 0);

    // 3. Unrelated clipboard copy (e.g. password/code) is strictly ignored locally!
    const ignored = service.handleClipboardCopy('SUPER_SECRET_API_KEY_1234567890_DO_NOT_SEND');
    assert.equal(ignored, null);
    assert.equal(calls.length, 0);

    // 4. Copying a thought that exists in transcript.jsonl triggers translation of that canonical thought
    const matched = service.handleClipboardCopy('已思考 8 秒\nFirst thought block inside transcript file');
    assert.ok(matched);
    assert.equal(matched.stepIndex, 1);

    let doneItem = null;
    for (let i = 0; i < 25; i += 1) {
      await sleep(25);
      const cur = await (await fetch(`${url}api/current`)).json();
      if (cur.item.status === 'done') {
        doneItem = cur.item;
        break;
      }
    }
    assert.ok(doneItem);
    assert.equal(doneItem.source, 'clipboard');
    assert.match(doneItem.translation, /^【繁體中文譯文】/);
    assert.equal(calls.length, 1);
    assert.equal(calls[0].tl, 'zh-TW');

    // 4b. User sets translation targetLang = 'es' (Spanish) while Antigravity UI stays 'zh-TW'!
    const cfgUpdate = await (
      await fetch(`${url}api/config`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ targetLang: 'es' }),
      })
    ).json();
    assert.equal(cfgUpdate.ok, true);
    assert.equal(cfgUpdate.ui.uiLocale, 'zh-TW');
    assert.equal(cfgUpdate.ui.resolvedTargetLang, 'es');
    assert.equal(cfgUpdate.ui.panel.appTitle, '思維鏈翻譯'); // UI stays in Antigravity's zh-TW!
    assert.equal(cfgUpdate.ui.overlay.headerTitle, '已思考（Español）'); // Overlay header reflects zh-TW UI + Español target without dropdown arrow!

    // 5. Direct manual input in embedded Google Translate box
    const directRes = await (
      await fetch(`${url}api/translate-text`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ text: 'Custom pasted English sentence.' }),
      })
    ).json();
    assert.equal(directRes.ok, true);
    for (let i = 0; i < 25; i += 1) {
      await sleep(25);
      const cur = await (await fetch(`${url}api/current`)).json();
      if (cur.item.status === 'done' && cur.item.source === 'manual') {
        doneItem = cur.item;
        break;
      }
    }
    assert.equal(doneItem.original, 'Custom pasted English sentence.');

    // 6. 1-click "翻譯最新思考"
    const latestRes = await (
      await fetch(`${url}api/translate-latest`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ conversationId: convId }),
      })
    ).json();
    assert.equal(latestRes.ok, true);
    for (let i = 0; i < 25; i += 1) {
      await sleep(25);
      const cur = await (await fetch(`${url}api/current`)).json();
      if (cur.item.status === 'done' && cur.item.source === 'latest') {
        doneItem = cur.item;
        break;
      }
    }
    assert.equal(doneItem.original, 'Latest thought block ready for one-click translation.');
  } finally {
    await new Promise((r) => server.close(r));
    rmSync(root, { recursive: true, force: true });
  }
});
