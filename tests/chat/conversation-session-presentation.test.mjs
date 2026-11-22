import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/features/chat/model/ConversationSessionPresentation.ets');
test('missing context and invalid counters never imply zero usage', () => {
  assert.equal(model.contextLabel(), '—');
  assert.equal(model.tokenLabel(null), '—');
  assert.equal(model.tokenLabel(Number.NaN), '—');
  assert.equal(model.tokenLabel(1234), '1.2k');
});
test('queue preserves unresolved and failed messages, hides consumed or cancelled ones', () => {
  const statuses=['sending','unknown','queued','delivered','cancelled','failed','interrupted'];
  assert.deepEqual(Array.from(model.visibleQueue(statuses.map(status=>({status}))),item=>item.status), ['sending','unknown','queued','failed','interrupted']);
  assert.equal(model.queueStatusLabel({status:'unknown'}), '未确认');
  assert.equal(model.queueStatusLabel({status:'interrupted'}), '已中断');
  assert.equal(model.queueStatusLabel({status:'queued',mode:'followUp'}), '稍后执行');
  assert.equal(model.queueStatusLabel({status:'queued',mode:'steer'}), '补充指导');
  assert.match(model.queueSummary([{status:'interrupted'}]), /未完成 1/);
  assert.match(model.queueSummary([{status:'failed'},{status:'interrupted'}]), /未完成 2/);
});

test('context ring clamps its drawing without hiding an over-limit reading', () => {
  const usage = { contextUsage: { percent: 117 } };
  assert.equal(model.contextLabel(usage), '117%');
  assert.equal(model.contextProgress(usage), 100);
  for (const percent of [null, undefined, -1, Number.NaN, Number.POSITIVE_INFINITY]) {
    assert.equal(model.contextLabel({ contextUsage: { percent } }), '—');
    assert.equal(model.contextProgress({ contextUsage: { percent } }), 0);
  }
  assert.equal(model.contextLabel({ contextUsage: { percent: 0 } }), '0%');
  assert.equal(model.costLabel({ cost: 0 }), '$0.0000');
  assert.equal(model.costLabel({ cost: Number.NaN }), '—');
  assert.equal(model.costLabel(), '—');
});
test('queue preview skips delivered messages and normalizes whitespace without changing the prompt', () => {
  const follow = { requestId: 'a', mode: 'followUp', status: 'queued', prompt: ' 检查\n\t布局 ' };
  const steer = { requestId: 'b', mode: 'steer', status: 'queued', prompt: '先检查窄屏' };
  assert.equal(model.queuePreview([{ ...follow, status: 'delivered' }, steer]), '先检查窄屏');
  assert.equal(model.queuePreview([follow]), '检查 布局');
  assert.equal(follow.prompt, ' 检查\n\t布局 ');
});
test('unknown delivery can be confirmed and cancelled but never directly restored or resent', () => {
  for (const status of ['sending', 'unknown', 'queued', 'delivered', 'cancelled', 'failed', 'interrupted']) {
    const item = { status };
    assert.equal(model.queueCanCancel(item), ['queued', 'unknown'].includes(status));
    assert.equal(model.queueCanRestore(item), ['failed', 'interrupted'].includes(status));
    assert.equal(model.queueCanDismiss(item), ['failed', 'interrupted'].includes(status));
  }
});
