import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/features/chat/model/ConversationSessionPresentation.ets');
test('missing context and invalid counters never imply zero usage', () => {
  assert.equal(model.contextLabel(), '—');
  assert.equal(model.contextLabel({contextUsage:{percent:null}}), '—');
  assert.equal(model.contextLabel({contextUsage:{percent:0}}), '0%');
  assert.equal(model.tokenLabel(null), '—');
  assert.equal(model.tokenLabel(Number.NaN), '—');
  assert.equal(model.tokenLabel(1234), '1.2k');
});
test('queue preserves unresolved and failed messages, hides consumed or cancelled ones', () => {
  const statuses=['sending','unknown','queued','delivered','cancelled','failed','interrupted'];
  assert.deepEqual(Array.from(model.visibleQueue(statuses.map(status=>({status}))),item=>item.status), ['sending','unknown','queued','failed','interrupted']);
  assert.match(model.queueStatusLabel({status:'unknown'}), /确认/);
  assert.match(model.queueStatusLabel({status:'interrupted'}), /待核对/);
});
test('progress distinguishes compaction, retries and settled session', () => {
  assert.equal(model.activityLabel({type:'idle'}), '');
  assert.match(model.activityLabel({type:'compacting'}), /压缩/);
  assert.ok(model.activityLabel({type:'retrying',attempt:1,maxAttempts:3}).includes('1/3'));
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
test('panel adapts to actual pane width and keeps details inside a short viewport', () => {
  assert.equal(model.sessionPanelNarrow(320), true);
  assert.equal(model.sessionPanelWidth(320), 320);
  assert.equal(model.sessionPanelNarrow(519), true);
  assert.equal(model.sessionPanelNarrow(520), false);
  assert.equal(model.sessionPanelWidth(520), 380);
  assert.equal(model.sessionPanelWidth(Number.NaN), 340);
  assert.equal(model.sessionPanelScrollHeight(360, 180), 180);
  assert.equal(model.sessionPanelScrollHeight(1000, 180), 440);
});
test('queue summaries distinguish awaiting execution from uncertain or failed delivery', () => {
  const follow = { requestId: 'a', mode: 'followUp', status: 'queued', prompt: ' 检查\n\t布局 ' };
  const steer = { requestId: 'b', mode: 'steer', status: 'queued', prompt: '先检查窄屏' };
  assert.equal(model.queueSummary([follow]), '稍后执行 1 条');
  assert.equal(model.queueSummary([steer]), '补充指导 1 条');
  assert.equal(model.queueSummary([follow, steer]), '待发 2 条');
  assert.equal(model.queueSummary([follow, { ...steer, status: 'unknown' }]), '待处理 2 条');
  assert.equal(model.queueSummary([{ ...follow, status: 'delivered' }]), '没有待发消息');
  assert.equal(model.queuePreview([{ ...follow, status: 'delivered' }, steer]), '先检查窄屏');
  assert.equal(model.queuePreview([follow]), '检查 布局');
});
test('unknown delivery can be confirmed and cancelled but never directly restored or resent', () => {
  for (const status of ['sending', 'unknown', 'queued', 'delivered', 'cancelled', 'failed', 'interrupted']) {
    const item = { status };
    assert.equal(model.queueCanCancel(item), ['queued', 'unknown'].includes(status));
    assert.equal(model.queueCanRestore(item), ['failed', 'interrupted'].includes(status));
  }
});
