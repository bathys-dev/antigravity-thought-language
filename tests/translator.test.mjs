import assert from 'node:assert/strict';
import { mkdtempSync, rmSync, appendFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { TranslationCache, makeCacheKey } from '../lib/cache.mjs';
import {
  DEFAULT_CONFIG,
  getPublicConfig,
  loadConfig,
  saveConfig,
} from '../lib/config.mjs';
import {
  isMostlyChinese,
  parseGoogleFreeResponse,
  protectCodeTokens,
  restoreCodeTokens,
  splitIntoChunks,
  translateThought,
  validateTranslationQuality,
} from '../lib/translator.mjs';

function makeTempDir() {
  return mkdtempSync(join(tmpdir(), 'tt-zh-test-'));
}

test('config save/load preserves masked secrets and supports clearApiKey', () => {
  const dir = makeTempDir();
  try {
    const initial = loadConfig(dir);
    assert.equal(initial.provider, DEFAULT_CONFIG.provider);
    assert.equal(initial.targetLang, 'auto');

    saveConfig(
      {
        provider: 'gemini',
        targetLang: 'ja',
        gemini: { apiKey: 'AIzaSyTestSecretKey1234567890', model: 'gemini-2.5-flash' },
      },
      dir,
    );

    const loaded = loadConfig(dir);
    assert.equal(loaded.provider, 'gemini');
    assert.equal(loaded.targetLang, 'ja');
    assert.equal(loaded.gemini.apiKey, 'AIzaSyTestSecretKey1234567890');

    const pub = getPublicConfig(loaded);
    assert.equal(pub.gemini.hasApiKey, true);
    assert.match(pub.gemini.apiKeyMasked, /^AIza••••••7890$/);
    assert.equal('apiKey' in pub.gemini, false);

    // Saving with empty/masked key preserves existing secret
    saveConfig({ gemini: { apiKey: pub.gemini.apiKeyMasked, model: 'gemini-2.5-flash-lite' } }, dir);
    assert.equal(loadConfig(dir).gemini.apiKey, 'AIzaSyTestSecretKey1234567890');
    assert.equal(loadConfig(dir).gemini.model, 'gemini-2.5-flash-lite');

    // Explicit clearApiKey removes secret
    saveConfig({ gemini: { clearApiKey: true } }, dir);
    assert.equal(loadConfig(dir).gemini.apiKey, '');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('TranslationCache syncs across two independent instances (Sidecar + Hook)', () => {
  const dir = makeTempDir();
  try {
    const hookCache = new TranslationCache(dir);
    const sidecarCache = new TranslationCache(dir);

    const key = makeCacheKey({ text: 'Hello world', targetLang: 'zh-TW', provider: 'google_free' });
    hookCache.set(key, {
      translated: '你好世界',
      provider: 'google_free',
      targetLang: 'zh-TW',
    });

    // Simulate a torn partial line appended concurrently
    appendFileSync(hookCache.filePath, '{"k":"broken_partial', 'utf-8');

    const hit = sidecarCache.get(key);
    assert.ok(hit);
    assert.equal(hit.translated, '你好世界');
    assert.equal(sidecarCache.stats().entries, 1);

    sidecarCache.clear();
    assert.equal(hookCache.get(key), null);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('protectCodeTokens & restoreCodeTokens preserve code spans, URLs, and Windows paths', () => {
  const src =
    'Checking `PostInvocation` in C:\\Users\\demo\\hooks.json and https://antigravity.google/docs/hooks.md plus ```js\nconst a = 1;\n```.';
  const { masked, tokens } = protectCodeTokens(src);
  assert.equal(tokens.length, 4);
  assert.equal(masked.includes('PostInvocation'), false);
  assert.equal(masked.includes('C:\\Users'), false);

  // Simulate translator inserting spaces around placeholders
  const mangled = masked.replace(/ZXQ(\d+)QXZ/g, 'ZXQ $1 QXZ');
  const restored = restoreCodeTokens(mangled, tokens);
  assert.equal(restored, src);
});

test('isMostlyChinese and splitIntoChunks behave accurately', () => {
  assert.equal(isMostlyChinese('這是繁體中文思維鏈摘要，包含 hooks.json 專有名詞。'), true);
  assert.equal(isMostlyChinese('Reviewing architecture documentation for hooks.json and SidecarApp.'), false);

  const longText = ['A'.repeat(900), 'B'.repeat(900), 'C'.repeat(400)].join('\n\n');
  const chunks = splitIntoChunks(longText, 1200);
  assert.equal(chunks.length, 3);
  assert.ok(chunks.every((c) => c.length <= 1200));
});

test('parseGoogleFreeResponse joins multi-sentence segments', () => {
  const sample = [[['第一句。', 'First sentence.'], ['第二句。', 'Second sentence.']], null, 'en'];
  assert.equal(parseGoogleFreeResponse(sample), '第一句。第二句。');
});

test('translateThought uses cache, supports passthrough, and falls back to google_free cleanly', async () => {
  const dir = makeTempDir();
  try {
    const cache = new TranslationCache(dir);
    let calls = 0;

    const cfg = loadConfig(dir);
    const providerImpls = {
      google_free: async (t) => {
        calls += 1;
        return `[譯] ${t}`;
      },
      gemini: async () => {
        throw new Error('HTTP 401: Invalid API key');
      },
    };

    // 1. Primary google_free + cache hit (auto resolves to uiLocale zh-TW)
    const r1 = await translateThought('Checking files', cfg, {
      cache,
      providerImpls,
      uiLocale: 'zh-TW',
    });
    assert.equal(r1.translated, '[譯] Checking files');
    assert.equal(r1.cached, false);
    assert.equal(calls, 1);

    const r2 = await translateThought('Checking files', cfg, {
      cache,
      providerImpls,
      uiLocale: 'zh-TW',
    });
    assert.equal(r2.translated, '[譯] Checking files');
    assert.equal(r2.cached, true);
    assert.equal(calls, 1);

    // 2. Chinese passthrough when resolved target language is zh-TW
    const rZh = await translateThought('已完成設定檔檢查與驗證。', cfg, {
      cache,
      providerImpls,
      uiLocale: 'zh-TW',
    });
    assert.equal(rZh.provider, 'passthrough');
    assert.equal(calls, 1);

    // 2b. English passthrough when Antigravity UI is 'en' and targetLang is 'auto'
    const rEn = await translateThought('Checking files and verifying configuration.', cfg, {
      cache,
      providerImpls,
      uiLocale: 'en',
    });
    assert.equal(rEn.provider, 'passthrough');
    assert.equal(calls, 1);

    // 3. Gemini failure -> fallback to google_free
    const geminiCfg = { ...cfg, provider: 'gemini', fallbackToGoogleFree: true };
    const rFb = await translateThought('Inspecting sidecar manifest', geminiCfg, {
      cache,
      providerImpls,
      uiLocale: 'zh-TW',
    });
    assert.equal(rFb.provider, 'google_free');
    assert.equal(rFb.fallbackFrom, 'gemini');
    assert.match(rFb.warning, /401/);
    assert.equal(rFb.translated, '[譯] Inspecting sidecar manifest');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('validateTranslationQuality rejects untranslated and half-translated outputs without caching them', async () => {
  const dir = makeTempDir();
  try {
    const sampleOrigA =
      'Comparing binary search and linear scan over a sorted dataset of ten thousand records. Evaluating cache locality and branch prediction behavior across modern processors before selecting the final lookup algorithm.';
    const sampleUntranslatedA =
      'Comparing binary search and linear scan over a sorted dataset of ten thousand records. Evaluating cache locality and branch prediction behavior across modern processors before selecting the final algorithm.';
    assert.equal(validateTranslationQuality(sampleOrigA, sampleUntranslatedA).ok, false);

    const sampleOrigB =
      'Validating the input parser against malformed JSON payloads and unexpected empty strings. Adding explicit boundary checks ensures the worker thread recovers gracefully without dropping subsequent requests in the queue.';
    const sampleHalfTranslatedB =
      '針對格式錯誤的負載與未預期的空字串驗證輸入解析器。 Adding explicit boundary checks ensures the worker thread recovers gracefully without dropping subsequent requests in the queue.';
    assert.equal(validateTranslationQuality(sampleOrigB, sampleHalfTranslatedB).ok, false);

    const sampleFullTranslatedB =
      '針對格式錯誤的 JSON 負載與未預期的空字串驗證輸入解析器。加入明確的邊界檢查可確保工作執行緒平穩恢復，而不會丟棄佇列中的後續請求。';
    assert.equal(validateTranslationQuality(sampleOrigB, sampleFullTranslatedB).ok, true);

    // Multi-language quality validation: accepts Spanish, Japanese, Korean, Russian; rejects half-translated output in any language
    const sampleEsGood =
      'Validando el analizador de entrada frente a cargas JSON mal formadas y cadenas vacías inesperadas. Agregar comprobaciones explícitas garantiza que el hilo trabajador se recupere sin perder solicitudes posteriores.';
    assert.equal(validateTranslationQuality(sampleOrigB, sampleEsGood, 'es').ok, true);
    assert.equal(validateTranslationQuality(sampleOrigA, sampleUntranslatedA, 'es').ok, false);
    assert.equal(validateTranslationQuality(sampleOrigB, sampleUntranslatedA, 'es').ok, false);

    const sampleEsHalf =
      'Validando el analizador de entrada frente a cargas mal formadas. Adding explicit boundary checks ensures the worker thread recovers gracefully without dropping subsequent requests in the queue.';
    assert.equal(validateTranslationQuality(sampleOrigB, sampleEsHalf, 'es').ok, false);

    const sampleJaGood =
      '不正な形式の JSON ペイロードと予期しない空の文字列に対して入力パーサーを検証しています。明示的な境界チェックを追加することで、ワーカースレッドが後続のリクエストを落とさずに回復できるようになります。';
    assert.equal(validateTranslationQuality(sampleOrigB, sampleJaGood, 'ja').ok, true);

    const sampleKoGood =
      '잘못된 형식의 JSON 페이로드와 예기치 않은 빈 문자열에 대해 입력 파서를 검증합니다. 명시적인 경계 검사를 추가하면 작업자 스레드가 후속 요청을 누락하지 않고 원활하게 복구됩니다.';
    assert.equal(validateTranslationQuality(sampleOrigB, sampleKoGood, 'ko').ok, true);

    // When google_free returns half-translated output, translateThought must reject it (never send to 3rd party, never cache)
    const cache = new TranslationCache(dir);
    const cfg = { ...loadConfig(dir), targetLang: 'zh-TW' };
    await assert.rejects(
      () =>
        translateThought(sampleOrigB, cfg, {
          cache,
          providerImpls: {
            google_free: async () => sampleHalfTranslatedB,
          },
        }),
      /翻譯不完整/,
    );
    assert.equal(cache.stats().entries, 0);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
