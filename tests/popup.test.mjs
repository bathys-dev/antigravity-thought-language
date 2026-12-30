import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const __dirname = dirname(fileURLToPath(import.meta.url));
const POPUP_PS1 = join(__dirname, '..', 'sidecars', 'thought_panel', 'popup_host.ps1');

test('WPF popup_host.ps1 boots in STA mode, handles show/update JSON-RPC, and exits cleanly', async (t) => {
  if (process.platform !== 'win32') {
    t.skip('Windows-only WPF popup host test');
    return;
  }

  const child = spawn(
    'powershell.exe',
    [
      '-NoProfile',
      '-NonInteractive',
      '-Sta',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      POPUP_PS1,
      '-OwnerPid',
      '0',
      '-Mode',
      'headless',
    ],
    { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true },
  );

  const messages = [];
  let buf = '';
  child.stdout.setEncoding('utf-8');
  child.stdout.on('data', (chunk) => {
    buf += chunk;
    let nl = buf.indexOf('\n');
    while (nl >= 0) {
      const line = buf.slice(0, nl).trim();
      buf = buf.slice(nl + 1);
      if (line) {
        try {
          messages.push(JSON.parse(line));
        } catch {
          // ignore
        }
      }
      nl = buf.indexOf('\n');
    }
  });

  const waitFor = async (predicate, timeoutMs = 6000) => {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      const hit = messages.find(predicate);
      if (hit) return hit;
      await new Promise((r) => setTimeout(r, 40));
    }
    throw new Error(`Timed out waiting for popup message; seen=${JSON.stringify(messages)}`);
  };

  try {
    await waitFor((m) => m.type === 'ready');

    child.stdin.write(
      `${JSON.stringify({ cmd: 'show', provider: 'Google 免費', text: '正在翻譯…', original: 'Thinking...' })}\n`,
    );
    const r1 = await waitFor((m) => m.type === 'rendered' && m.cmd === 'show');
    assert.equal(r1.text, '正在翻譯…');

    child.stdin.write(
      `${JSON.stringify({ cmd: 'update', provider: 'Google 免費', text: '測試繁體中文懸浮視窗成功！' })}\n`,
    );
    const r2 = await waitFor((m) => m.type === 'rendered' && m.cmd === 'update');
    assert.equal(r2.text, '測試繁體中文懸浮視窗成功！');

    child.stdin.write('{"cmd":"selftest_tracker"}\n');
    const st = await waitFor((m) => m.type === 'selftest_result');
    assert.equal(st.ok, true, `Tracker self-test failed: ${st.detail}`);

    // Verify Globe language picker, localized tooltips, and arrow-free header title
    child.stdin.write(
      `${JSON.stringify({
        cmd: 'set_ui',
        targetLang: 'es',
        ui: {
          headerTitle: 'Thought (Español)',
          followAgLabel: '🌐 Follow Antigravity (English)',
          tipLang: 'Select translation language',
          tipClose: 'Close (Esc)',
        },
        languages: [
          { code: 'zh-TW', nativeName: '繁體中文', enName: 'Traditional Chinese' },
          { code: 'en', nativeName: 'English', enName: 'English' },
          { code: 'ja', nativeName: '日本語', enName: 'Japanese' },
          { code: 'es', nativeName: 'Español', enName: 'Spanish' },
          { code: 'ko', nativeName: '한국어', enName: 'Korean' },
        ],
      })}\n`,
    );
    child.stdin.write('{"cmd":"selftest_ui","selectLang":"ja"}\n');
    const uiRes = await waitFor((m) => m.type === 'selftest_ui_result');
    assert.equal(uiRes.ok, true);
    assert.equal(uiRes.headerTitle, 'Thought (Español)');
    assert.equal(uiRes.tipLang, 'Select translation language');
    assert.equal(uiRes.tipClose, 'Close (Esc)');
    assert.ok(uiRes.menuItems >= 7);

    const langPickEvent = await waitFor((m) => m.type === 'set_target_lang');
    assert.equal(langPickEvent.targetLang, 'ja');

    child.stdin.write('{"cmd":"quit"}\n');
    const exitCode = await new Promise((resolve) => {
      child.on('exit', (code) => resolve(code));
    });
    assert.equal(exitCode, 0);
  } finally {
    try {
      child.kill();
    } catch {}
  }
});
