import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { runEts, loadEts } from '../helpers/ets-loader.mjs';

const source = readFileSync('entry/src/main/ets/features/chat/components/ConversationQueueBar.ets', 'utf8');
const code = compileArkUIController(source, 'ConversationQueueBar');
const model = loadEts('entry/src/main/ets/features/chat/model/ConversationSessionPresentation.ets');
function fixture() {
  const exports = {};
  runEts(code, { exports, Scroller: class {}, require(name) {
    if (name === '../model/ConversationSessionPresentation') return model;
    if (name === '../../../shared/i18n/Localization') return { localized: value => value };
    throw Error('Unexpected dependency: ' + name);
  } });
  const bar = new exports.ConversationQueueBar();
  bar.connected = true; bar.dismissSupported = true;
  bar.queue = [{ requestId: 'old-q', status: 'interrupted', prompt: 'Inspect the image' }];
  return bar;
}
test('message-first sheet uses one neutral interrupted state and labeled edit/remove actions, not warning paragraphs', () => {
  assert.match(source, /Text\(item.prompt\)/);
  assert.match(source, /StatusChip\(\{ label: this.statusLabel\(item\), tone: item.status === 'failed' \? 'error' : 'neutral'/);
  assert.match(source, /actionId: 'queue-dismiss-' \+ item.requestId/);
  assert.match(source, /actionId: 'queue-edit-' \+ item.requestId/);
  assert.match(source, /chat_remove_queue_record/);
  assert.doesNotMatch(source, /item.error|chat_queue_dismiss_waiting_update|chat_steering_messages_run_after|chat_some_actions_may_have_run|chat_after_reconnecting/);
  assert.doesNotMatch(source, /maxLines\(6\)|String\(index \+ 1\)/);
  assert.match(source, /preferType: this.narrow\(\) \? SheetType.BOTTOM : SheetType.POPUP/);
});
test('steering sends the ID of the visible follow-up exactly once while waiting', async () => {
  const bar = fixture(); bar.steerSupported = true;
  bar.queue = ['visible', 'second'].map(requestId => ({ requestId, status: 'queued', mode: 'followUp', prompt: 'Same' }));
  const calls = []; let release;
  bar.onSteer = id => { calls.push(id); return new Promise(resolve => { release = resolve; }); };
  const first = bar.steerEntry(); await bar.steerEntry();
  assert.deepEqual(calls, ['visible']); assert.equal(bar.steeringId, 'visible');
  assert.equal(bar.cancelEnabled(), false); assert.equal(bar.queue[0].mode, 'followUp');
  release(); await first;
  bar.queue[0].mode = 'steer';
  assert.equal(bar.steerable(), undefined, 'the button must not silently target a different preview');
  await bar.steerEntry(); assert.deepEqual(calls, ['visible']);
});

test('a rejected steering change leaves the message and offers inline feedback until the queue changes', async () => {
  const bar = fixture();
  bar.queue = [{ requestId: 'queued', status: 'queued', mode: 'followUp', prompt: 'keep me' }];
  bar.onSteer = async () => { throw Error('Worker did not confirm'); };
  await bar.steerEntry(); assert.equal(bar.steerErrorId, '', 'unavailable on older runtimes');
  bar.steerSupported = true;
  await bar.steerEntry(); assert.equal(bar.steerErrorId, 'queued');
  assert.equal(bar.queue[0].mode, 'followUp'); assert.equal(bar.queue[0].prompt, 'keep me');
  bar.queue[0].mode = 'steer'; bar.queueChanged(); assert.equal(bar.steerErrorId, '');
});

test('dismissal waits for acknowledgement and blocks double clicks without resending the prompt', async () => {
  const bar = fixture(); let release; const calls = [];
  bar.onDismiss = id => { calls.push(id); return new Promise(resolve => { release = resolve; }); };
  const pending = bar.dismissEntry('old-q'); await bar.dismissEntry('old-q');
  assert.deepEqual(calls, ['old-q']); assert.equal(bar.dismissingId, 'old-q');
  release(); await pending; assert.equal(bar.dismissingId, ''); assert.equal(bar.dismissErrorId, '');
});
test('only an actual failed removal shows feedback beside that message, and retry clears it', async () => {
  const bar = fixture();
  bar.onDismiss = async () => { throw Error('lost acknowledgement'); };
  await bar.dismissEntry('old-q'); assert.equal(bar.dismissErrorId, 'old-q'); assert.equal(bar.dismissingId, '');
  assert.equal(bar.queue[0].prompt, 'Inspect the image');
  bar.onDismiss = async () => {}; await bar.dismissEntry('old-q'); assert.equal(bar.dismissErrorId, '');
  for (const field of ['connected', 'dismissSupported']) {
    const disabled = fixture(); disabled[field] = false; disabled.onDismiss = async () => assert.fail('disabled action');
    await disabled.dismissEntry('old-q');
  }
  const busy = fixture(); busy.busy = true; busy.onDismiss = async () => assert.fail('busy action'); await busy.dismissEntry('old-q');
});
test('editing closes the sheet then focuses the composer, never dismissing or sending the original record', () => {
  const bar = fixture(), calls = [], entry = bar.queue[0]; bar.opened = true;
  bar.onRestore = item => calls.push(['edit', item]);
  bar.onFocusComposer = () => calls.push(['focus']);
  bar.onDismiss = async () => assert.fail('editing is not removing');
  bar.onCancel = () => assert.fail('editing is not cancelling');
  bar.editEntry(entry); assert.equal(bar.opened, false); assert.deepEqual(calls, [['edit', entry]]);
  bar.sheetClosed(); bar.sheetClosed(); assert.deepEqual(calls, [['edit', entry], ['focus']]);
  assert.equal(bar.queue[0], entry);
});
test('closing without editing does not steal focus; the sheet closes when its last record is removed', () => {
  const bar = fixture(); bar.onFocusComposer = () => assert.fail('plain close must restore native focus');
  bar.sheetClosed(); bar.opened = true; bar.dismissErrorId = 'old-q'; bar.queueChanged();
  assert.equal(bar.opened, true); assert.equal(bar.dismissErrorId, 'old-q');
  bar.queue = []; bar.queueChanged(); assert.equal(bar.opened, false); assert.equal(bar.dismissErrorId, '');
});
