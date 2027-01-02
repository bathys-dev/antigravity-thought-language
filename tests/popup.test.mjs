import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { buildResolvedUiBundle } from '../lib/languages.mjs';

const __dirname = dirname(fileURLToPath(import.meta.url));
const POPUP_PS1 = join(__dirname, '..', 'sidecars', 'thought_panel', 'popup_host.ps1');

test('buildResolvedUiBundle localizes transient diagnostic pill labels, searching/unmatched strings, and tipSplitSlider across UI locales', () => {
  const expected = {
    'zh-TW': [
      '比對中…',
      '正在本機比對思維鏈紀錄…',
      '此段思考尚在生成中或尚未寫入本機紀錄，請待思考完成後再複製。',
      '⏳ 思維鏈尚在寫入中',
      '⚠ 翻譯伺服器連線失敗',
      '⚠ API 異常 · 已改用備援',
      '左右拖曳分隔線，直接透視對照底下原生英文原文',
    ],
    'zh-CN': [
      '比对中…',
      '正在本机比对思维链记录…',
      '此段思考尚在生成中或尚未写入本机记录，请待思考完成后再复制。',
      '⏳ 思维链尚在写入中',
      '⚠ 翻译服务器连接失败',
      '⚠ API 异常 · 已改用备援',
      '左右拖拽分隔线，直接透视对照底下原生英文原文',
    ],
    en: [
      'Matching…',
      'Matching local thought transcript…',
      'This thought is still streaming or not yet saved to the local transcript. Please copy again once thinking completes.',
      '⏳ Thought still writing…',
      '⚠ Translation server failed',
      '⚠ API fallback',
      'Drag divider left/right to X-ray compare underlying original text',
    ],
    ja: [
      '照合中…',
      'ローカルの思考ログと照合中…',
      'この思考はまだ生成中かローカルログに未保存です。思考完了後にもう一度コピーしてください。',
      '⏳ 思考ログ書込中',
      '⚠ 翻訳サーバー接続失敗',
      '⚠ API異常・代替翻訳',
      '左右にドラッグして下の英語原文と透視比較',
    ],
    ko: [
      '대조 중…',
      '로컬 사고 기록과 대조 중…',
      '이 사고 블록은 아직 생성 중이거나 로컬 기록에 저장되지 않았습니다. 완료 후 다시 복사해 주세요.',
      '⏳ 사고 기록 작성 중',
      '⚠ 번역 서버 연결 실패',
      '⚠ API 오류 · 대체 번역',
      '좌우로 드래그하여 아래 원본 텍스트와 투시 비교',
    ],
  };

  for (const [locale, [sShort, sBody, uBody, pUnm, pErr, pFb, tipSplit]] of Object.entries(expected)) {
    const bundle = buildResolvedUiBundle(locale, locale);
    assert.equal(bundle.overlay.searchingShort, sShort);
    assert.equal(bundle.overlay.searchingBody, sBody);
    assert.equal(bundle.overlay.unmatchedBody, uBody);
    assert.equal(bundle.overlay.pillUnmatched, pUnm);
    assert.equal(bundle.overlay.pillApiError, pErr);
    assert.equal(bundle.overlay.pillFallback, pFb);
    assert.equal(bundle.overlay.tipSplitSlider, tipSplit);
  }

  for (const compactLocale of ['es', 'fr', 'de', 'pt', 'ru', 'it', 'vi', 'th', 'id', 'tr']) {
    const bundle = buildResolvedUiBundle(compactLocale, compactLocale);
    assert.ok(bundle.overlay.searchingShort && bundle.overlay.searchingShort !== 'Matching…');
    assert.ok(bundle.overlay.unmatchedBody && !bundle.overlay.unmatchedBody.startsWith('This thought is still'));
    assert.ok(bundle.overlay.pillUnmatched && bundle.overlay.pillUnmatched !== '⏳ Thought still writing…');
    assert.ok(bundle.overlay.pillApiError && bundle.overlay.pillApiError !== '⚠ Translation server failed');
    assert.ok(bundle.overlay.pillFallback && bundle.overlay.pillFallback !== '⚠ API fallback');
  }
});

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

    // 1. Translating ('show') displays cool-blue transient pill ("翻譯中…")
    child.stdin.write(
      `${JSON.stringify({
        cmd: 'show',
        provider: 'Google 免費',
        text: '正在翻譯…',
        original: 'Thinking...',
      })}\n`,
    );
    const r1 = await waitFor((m) => m.type === 'rendered' && m.cmd === 'show');
    assert.equal(r1.text, '正在翻譯…');
    assert.equal(r1.pillVisible, true);
    assert.equal(r1.pillKind, 'info');
    assert.equal(r1.pillText, '翻譯中…');
    assert.equal(r1.splitMode, true);
    assert.equal(r1.splitRatio, 0);

    // 2. Normal completed translation ('update' with isError=false, isFallback=false) HIDES pill completely!
    child.stdin.write(
      `${JSON.stringify({
        cmd: 'update',
        isError: false,
        isFallback: false,
        provider: 'Google 免費',
        text: '測試繁體中文懸浮視窗成功！',
      })}\n`,
    );
    const r2 = await waitFor((m) => m.type === 'rendered' && m.cmd === 'update');
    assert.equal(r2.text, '測試繁體中文懸浮視窗成功！');
    assert.equal(r2.pillVisible, false);
    assert.equal(r2.pillKind, 'none');

    // 3. Fallback translation ('update' with isFallback=true) shows amber warning pill + warning tooltip
    child.stdin.write(
      `${JSON.stringify({
        cmd: 'update',
        isError: false,
        isFallback: true,
        warning: 'Gemini HTTP 429 quota exceeded',
        text: '備援翻譯完成！',
      })}\n`,
    );
    const rFb = await waitFor(
      (m) => m.type === 'rendered' && m.cmd === 'update' && m.text === '備援翻譯完成！',
    );
    assert.equal(rFb.pillVisible, true);
    assert.equal(rFb.pillKind, 'warn');
    assert.equal(rFb.pillText, '⚠ API 異常 · 已改用備援');
    assert.equal(rFb.pillTip, 'Gemini HTTP 429 quota exceeded');

    // 4. API failure ('update' with isError=true) shows coral-red error pill + error tooltip
    child.stdin.write(
      `${JSON.stringify({
        cmd: 'update',
        isError: true,
        isFallback: false,
        error: 'HTTP 503 Service Unavailable',
        text: '翻譯失敗：HTTP 503 Service Unavailable',
      })}\n`,
    );
    const rErr = await waitFor(
      (m) => m.type === 'rendered' && m.cmd === 'update' && m.pillKind === 'error',
    );
    assert.equal(rErr.pillVisible, true);
    assert.equal(rErr.pillKind, 'error');
    assert.equal(rErr.pillText, '⚠ 翻譯伺服器連線失敗');
    assert.equal(rErr.pillTip, 'HTTP 503 Service Unavailable');

    child.stdin.write('{"cmd":"selftest_tracker"}\n');
    const st = await waitFor((m) => m.type === 'selftest_result');
    assert.equal(st.ok, true, `Tracker self-test failed: ${st.detail}`);

    child.stdin.write('{"cmd":"selftest_classifier"}\n');
    const cls = await waitFor((m) => m.type === 'selftest_classifier_result');
    assert.equal(cls.ok, true, `Thought block classifier self-test failed: ${cls.detail}`);

    child.stdin.write('{"cmd":"selftest_vsync"}\n');
    const vsync = await waitFor((m) => m.type === 'selftest_vsync_result');
    assert.equal(vsync.ok, true, `Native DWM VSync self-test failed: ${vsync.detail}`);
    assert.ok(
      vsync.monitorHz >= 60 && vsync.monitorHz <= 360,
      `Expected detected monitor refresh rate in [60..360], got ${vsync.monitorHz}`,
    );
    assert.equal(vsync.trackerOk, true);
    assert.equal(vsync.threadStoppedClean, true);
    assert.equal(vsync.highResReleased, true);

    // Verify Globe language picker, localized tooltips, searching/unmatched strings, and arrow-free header title
    const enBundle = buildResolvedUiBundle('en', 'es');
    child.stdin.write(
      `${JSON.stringify({
        cmd: 'set_ui',
        targetLang: 'es',
        ui: enBundle.overlay,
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
    assert.equal(uiRes.lblSearching, 'Matching…');
    assert.equal(uiRes.lblSearchingBody, 'Matching local thought transcript…');
    assert.equal(
      uiRes.lblUnmatched,
      'This thought is still streaming or not yet saved to the local transcript. Please copy again once thinking completes.',
    );
    assert.equal(uiRes.lblPillUnmatched, '⏳ Thought still writing…');
    assert.equal(uiRes.lblPillApiError, '⚠ Translation server failed');
    assert.equal(uiRes.lblPillFallback, '⚠ API fallback');
    assert.equal(
      uiRes.tipSplitSlider,
      'Drag divider left/right to X-ray compare underlying original text',
    );
    assert.ok(uiRes.menuItems >= 7);

    // Verify Before/After X-ray split-wipe slider toggle, full 0%..100% wipe range, unclipped FloatingToolbarBorder, and pinned underlay fallback
    child.stdin.write('{"cmd":"selftest_split"}\n');
    const splitRes = await waitFor((m) => m.type === 'selftest_split_result');
    assert.equal(splitRes.ok, true, `Split-wipe self-test failed: ${JSON.stringify(splitRes)}`);
    assert.equal(splitRes.focusVisualClean, true);
    assert.equal(splitRes.defaultRestored, true);
    assert.equal(splitRes.leftZeroClipX, 0);
    assert.equal(splitRes.leftZeroClipW, 780);
    assert.equal(splitRes.leftZeroThumbX, 0);
    assert.equal(splitRes.rightFullClipX, 780);
    assert.equal(splitRes.rightFullClipW, 0);
    assert.equal(splitRes.rightFullThumbX, 754);
    assert.equal(splitRes.toolbarUnclippedAtFullRight, true);
    assert.equal(splitRes.vClipToolbarX, 0);

    const langPickEvent = await waitFor((m) => m.type === 'set_target_lang');
    assert.equal(langPickEvent.targetLang, 'ja');

    // Verify not_matched JSON-RPC command rendering (amber pill "⏳ Thought still writing…" + localized body)
    child.stdin.write(`${JSON.stringify({ cmd: 'not_matched' })}\n`);
    const nmDefault = await waitFor((m) => m.type === 'rendered' && m.cmd === 'not_matched');
    assert.equal(nmDefault.pillVisible, true);
    assert.equal(nmDefault.pillKind, 'warn');
    assert.equal(nmDefault.pillText, '⏳ Thought still writing…');
    assert.equal(
      nmDefault.text,
      'This thought is still streaming or not yet saved to the local transcript. Please copy again once thinking completes.',
    );

    const jaBundle = buildResolvedUiBundle('ja', 'ja');
    child.stdin.write(
      `${JSON.stringify({
        cmd: 'not_matched',
        ui: jaBundle.overlay,
        text: jaBundle.overlay.unmatchedBody,
      })}\n`,
    );
    const nmJa = await waitFor(
      (m) => m.type === 'rendered' && m.cmd === 'not_matched' && m.text === jaBundle.overlay.unmatchedBody,
    );
    assert.equal(nmJa.text, jaBundle.overlay.unmatchedBody);
    assert.equal(nmJa.pillVisible, true);
    assert.equal(nmJa.pillKind, 'warn');
    assert.equal(nmJa.pillText, '⏳ 思考ログ書込中');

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
