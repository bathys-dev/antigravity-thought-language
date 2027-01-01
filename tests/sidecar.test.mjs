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
  const popupCommands = [];
  const { server, url, service } = await startStandaloneServer({
    port: 0,
    dataDir,
    appStoragePath,
    disablePopupHost: true,
    onPopupCommand: (cmdPayload) => popupCommands.push(cmdPayload),
    findAppDataDirs: () => [appDataDir],
    providerImpls: {
      gemini: async () => {
        throw new Error('Gemini HTTP 429 rate limited');
      },
      google_free: async (text, cfg) => {
        if (text.includes('SIMULATE_TOTAL_SERVER_FAILURE')) {
          throw new Error('Google HTTP 503 Service Unavailable');
        }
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
    assert.equal(popupCommands.length, 0);

    // 3b. Pre-shown visual thought block that is NOT yet in transcript.jsonl (e.g. still streaming):
    // sends ZERO translation API calls, keeps currentItem empty, and notifies popup_host with localized not_matched!
    const unmatchedPreShown = service.handleClipboardCopy(
      'Streaming thought sentence not yet flushed to disk',
      { preShown: true },
    );
    assert.equal(unmatchedPreShown, null);
    assert.equal(calls.length, 0);
    assert.equal(popupCommands.length, 1);
    assert.equal(popupCommands[0].cmd, 'not_matched');
    assert.equal(
      popupCommands[0].text,
      '此段思考尚在生成中或尚未寫入本機紀錄，請待思考完成後再複製。',
    );
    const afterUnmatched = await (await fetch(`${url}api/current`)).json();
    assert.equal(afterUnmatched.item.status, 'empty');
    assert.equal(afterUnmatched.item.original, '');

    // 3c. HTTP POST /api/clipboard-copy also forwards preShown and enforces strict privacy on unmatched text
    const httpUnmatched = await (
      await fetch(`${url}api/clipboard-copy`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ text: 'ANOTHER_PRIVATE_TOKEN_987654321', preShown: true }),
      })
    ).json();
    assert.equal(httpUnmatched.ok, false);
    assert.equal(httpUnmatched.match, null);
    assert.equal(calls.length, 0);
    assert.equal(popupCommands.length, 2);
    assert.equal(popupCommands[1].cmd, 'not_matched');

    // 4. Copying a thought that exists in transcript.jsonl with preShown: true transitions in-place (reusePosition: true)
    popupCommands.length = 0;
    const matched = service.handleClipboardCopy(
      '已思考 8 秒\nFirst thought block inside transcript file',
      { preShown: true },
    );
    assert.ok(matched);
    assert.equal(matched.stepIndex, 1);
    assert.equal(popupCommands[0]?.cmd, 'show');
    assert.equal(popupCommands[0]?.reusePosition, true);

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
    const updateCmd = popupCommands.find((c) => c.cmd === 'update');
    assert.ok(updateCmd);
    assert.equal(updateCmd.isError, false);
    assert.equal(updateCmd.isFallback, false);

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

    // 7. Diagnostic status pill flags: custom API fallback (isFallback: true) and total failure (isError: true)
    await fetch(`${url}api/config`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ provider: 'gemini', fallbackToGoogleFree: true, targetLang: 'zh-TW' }),
    });
    popupCommands.length = 0;
    service.translateTextDirect({ text: 'Fallback diagnostic pill verification sentence.', showPopup: true });
    for (let i = 0; i < 30; i += 1) {
      await sleep(25);
      if (popupCommands.some((c) => c.cmd === 'update')) break;
    }
    const fbUpdate = popupCommands.find((c) => c.cmd === 'update');
    assert.ok(fbUpdate);
    assert.equal(fbUpdate.isError, false);
    assert.equal(fbUpdate.isFallback, true);
    assert.match(fbUpdate.warning, /429/);

    popupCommands.length = 0;
    service.translateTextDirect({ text: 'SIMULATE_TOTAL_SERVER_FAILURE sentence', showPopup: true });
    for (let i = 0; i < 30; i += 1) {
      await sleep(25);
      if (popupCommands.some((c) => c.cmd === 'update')) break;
    }
    const errUpdate = popupCommands.find((c) => c.cmd === 'update');
    assert.ok(errUpdate);
    assert.equal(errUpdate.isError, true);
    assert.equal(errUpdate.isFallback, false);
    assert.match(errUpdate.error, /503/);
  } finally {
    await new Promise((r) => server.close(r));
    rmSync(root, { recursive: true, force: true });
  }
});
