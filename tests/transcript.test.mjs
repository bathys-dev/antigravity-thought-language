import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import {
  cleanUserPromptPreview,
  isValidConversationId,
  listRecentConversations,
  matchThoughtFromClipboard,
  parseTranscriptFile,
  readRecentThoughtsFast,
  resolveTranscriptPath,
} from '../lib/transcript.mjs';

test('isValidConversationId rejects traversal attempts and accepts UUIDs', () => {
  assert.equal(isValidConversationId('11111111-2222-3333-4444-555555555555'), true);
  assert.equal(isValidConversationId('../secret'), false);
  assert.equal(isValidConversationId('..\\..\\windows'), false);
  assert.equal(isValidConversationId('short'), false);
  assert.equal(isValidConversationId(''), false);
});

test('cleanUserPromptPreview strips USER_REQUEST and metadata tags', () => {
  const raw = `<USER_REQUEST>\n幫我寫一個翻譯插件\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\ntime: now\n</ADDITIONAL_METADATA>`;
  assert.equal(cleanUserPromptPreview(raw), '幫我寫一個翻譯插件');
});

test('parseTranscriptFile parses thoughts, ignores torn lines, and hydrates truncated thinking', () => {
  const root = mkdtempSync(join(tmpdir(), 'tt-zh-transcript-'));
  try {
    const convId = '11111111-2222-3333-4444-555555555555';
    const logsDir = join(root, 'brain', convId, '.system_generated', 'logs');
    mkdirSync(logsDir, { recursive: true });

    const linesCompact = [
      JSON.stringify({
        step_index: 0,
        type: 'USER_INPUT',
        content: '<USER_REQUEST>\nTranslate thought summaries\n</USER_REQUEST>',
      }),
      JSON.stringify({
        step_index: 1,
        type: 'PLANNER_RESPONSE',
        created_at: '2026-01-01T00:00:01Z',
        model: 'gemini-2.5-flash',
        thinking: 'Checking plugin docs first.',
        tool_calls: [{ name: 'read_file' }, { name: 'read_file' }, { name: 'search_web' }],
      }),
      JSON.stringify({
        step_index: 2,
        type: 'GENERIC',
        content: 'tool output without thinking',
      }),
      JSON.stringify({
        step_index: 3,
        type: 'PLANNER_RESPONSE',
        created_at: '2026-01-01T00:00:02Z',
        model: 'gemini-2.5-flash',
        thinking: 'Truncated...',
        content: 'Here is the **completed** translation setup!',
        truncated_fields: ['thinking'],
      }),
      JSON.stringify({
        step_index: 4,
        type: 'USER_INPUT',
        content: '<USER_REQUEST>\nSecond turn follow-up question\n</USER_REQUEST>',
      }),
      JSON.stringify({
        step_index: 5,
        type: 'PLANNER_RESPONSE',
        created_at: '2026-01-01T00:00:03Z',
        model: 'gemini-2.5-flash',
        thinking: 'Analyzing second turn question.',
      }),
      '{"step_index":6,"type":"PLANNER_RESPONSE","thinking":"incomplete', // torn line
    ];

    const linesFull = [...linesCompact.slice(0, 3), JSON.stringify({
      step_index: 3,
      type: 'PLANNER_RESPONSE',
      created_at: '2026-01-01T00:00:02Z',
      model: 'gemini-2.5-flash',
      thinking: 'Full untruncated thought summary from transcript_full.jsonl.',
      content: 'Here is the **completed** translation setup!',
    })];

    const compactPath = join(logsDir, 'transcript.jsonl');
    const fullPath = join(logsDir, 'transcript_full.jsonl');
    writeFileSync(compactPath, linesCompact.join('\n'), 'utf-8');
    writeFileSync(fullPath, linesFull.join('\n'), 'utf-8');

    const resolved = resolveTranscriptPath(convId, [root]);
    assert.ok(resolved);
    assert.equal(resolved.transcriptPath, compactPath);
    assert.equal(resolved.fullTranscriptPath, fullPath);

    const parsed = parseTranscriptFile(resolved.transcriptPath, resolved.fullTranscriptPath);
    assert.equal(parsed.userPreview, 'Translate thought summaries');
    assert.equal(parsed.turns.length, 2);
    assert.equal(parsed.turns[0].thoughtCount, 2);
    assert.equal(parsed.turns[1].prompt, 'Second turn follow-up question');
    assert.equal(parsed.thoughts.length, 3);
    assert.equal(parsed.thoughts[0].stepIndex, 1);
    assert.equal(parsed.thoughts[0].turnIndex, 1);
    assert.equal(parsed.thoughts[0].turnStepOrder, 1);
    assert.equal(parsed.thoughts[0].modelDisplay, 'gemini-2.5-flash');
    assert.deepEqual(parsed.thoughts[0].toolCalls, [
      { name: 'read_file', count: 2 },
      { name: 'search_web', count: 1 },
    ]);
    assert.equal(
      parsed.thoughts[1].thinking,
      'Full untruncated thought summary from transcript_full.jsonl.',
    );
    assert.equal(parsed.thoughts[1].isFinalReply, true);
    assert.match(parsed.thoughts[1].replyPreview, /Here is the completed translation setup!/);
    assert.equal(parsed.thoughts[2].turnIndex, 2);
    assert.equal(parsed.thoughts[2].turnStepOrder, 1);

    const list = listRecentConversations([root], 10);
    assert.equal(list.length, 1);
    assert.equal(list[0].id, convId);
    assert.equal(list[0].thoughtCount, 3);

    // Local clipboard matching: matches real thought text (with or without UI header), rejects unrelated secrets
    const hitExact = matchThoughtFromClipboard('已思考 12 秒\nAnalyzing second turn question.', {
      preferredConvId: convId,
      appDataDirs: [root],
    });
    assert.ok(hitExact);
    assert.equal(hitExact.conversationId, convId);
    assert.equal(hitExact.thought.stepIndex, 5);

    const missSecret = matchThoughtFromClipboard('sk-secret-password-1234567890-unrelated', {
      preferredConvId: convId,
      appDataDirs: [root],
    });
    assert.equal(missSecret, null);

    // Partial selection spilling across a tool line below still matches the thought step safely
    const hitSpill = matchThoughtFromClipboard(
      'Full untruncated thought summary from transcript_full.jsonl.\nRan command >',
      { preferredConvId: convId, appDataDirs: [root] },
    );
    assert.ok(hitSpill);
    assert.equal(hitSpill.thought.stepIndex, 3);

    // O(1) EOF tail reader handles large transcripts with small tailBytes window without parsing whole file
    const bigPath = join(logsDir, 'big_transcript.jsonl');
    const filler = Array.from({ length: 400 }, (_, idx) =>
      JSON.stringify({
        step_index: idx,
        type: 'PLANNER_RESPONSE',
        thinking: `Historical filler thought number ${idx} padding out early transcript bytes.`,
      }),
    ).join('\n');
    const recentTail = JSON.stringify({
      step_index: 999,
      type: 'PLANNER_RESPONSE',
      thinking: 'Ultra fast tail thought at the end of a huge conversation.',
    });
    writeFileSync(bigPath, `${filler}\n${recentTail}\n`, 'utf-8');
    const tailOnly = readRecentThoughtsFast(bigPath, null, 2048);
    assert.ok(tailOnly.length > 0 && tailOnly.length < 40);
    assert.equal(tailOnly[tailOnly.length - 1].stepIndex, 999);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
