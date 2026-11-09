import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import test from 'node:test';
import { voiceInputHarness } from '../helpers/voice-input-harness.mjs';

function harness(initial = '原有草稿', localeState) {
  const h = voiceInputHarness(localeState), drafts = new Map([['one', initial], ['two', '另一个会话']]), states = [], writes = [];
  const controller = new h.module.VoiceInputController({}, id => drafts.get(id), (id, text) => {
    writes.push([id, text]); drafts.set(id, text);
  }, state => states.push(state));
  return { ...h, controller, drafts, states, writes, state: () => states.at(-1), current: () => h.calls.starts.at(-1) };
}

test('interim hypotheses replace the live sentence after the original draft without repeated prefixes', async () => {
  const h = harness(); await h.controller.start('one');
  h.current().onStatus('listening');
  h.current().onPreview('请检'); assert.equal(h.drafts.get('one'), '原有草稿\n请检');
  h.current().onPreview('请检查登录问题'); assert.equal(h.drafts.get('one'), '原有草稿\n请检查登录问题');
  h.current().onPreview('请检查登录问题。'); h.current().onText('请检查登录问题。');
  h.current().onStatus('finished');
  assert.equal(h.drafts.get('one'), '原有草稿\n请检查登录问题。');
  assert.equal(h.writes.length, 3); assert.equal(h.state().busy, false); assert.equal(h.state().taskId, '');
  assert.equal(h.timers.size, 0);
});

test('explicit cancellation restores the original draft and fences late speech callbacks', async () => {
  const h = harness(); await h.controller.start('one'); const stale = h.current();
  stale.onStatus('listening'); stale.onPreview('不保留的录音');
  h.controller.cancel(true);
  stale.onText('迟到的最终结果'); stale.onPreview('迟到的中间结果'); stale.onStatus('listening');
  assert.equal(h.drafts.get('one'), '原有草稿'); assert.equal(h.state().busy, false);
  assert.equal(h.timers.size, 0);
});

test('interruption keeps visible words and a new recording ignores the previous session', async () => {
  const h = harness(''); await h.controller.start('one'); const stale = h.current();
  stale.onPreview('先保留这些字'); h.controller.cancel();
  assert.equal(h.drafts.get('one'), '先保留这些字');
  await h.controller.start('one'); stale.onPreview('旧会话'); stale.onStatus('finished');
  h.current().onPreview('再补一句');
  assert.equal(h.drafts.get('one'), '先保留这些字\n再补一句'); assert.equal(h.state().busy, true);
});

test('recognizer failure keeps already visible text editable and a retry uses the current draft', async () => {
  const h = harness(); await h.controller.start('one');
  h.current().onStatus('listening'); h.current().onPreview('已经识别的文字');
  h.current().onStatus('error:服务中断');
  assert.equal(h.state().busy, false); assert.equal(h.state().status, '服务中断');
  assert.equal(h.drafts.get('one'), '原有草稿\n已经识别的文字'); assert.equal(h.timers.size, 0);
  h.drafts.set('one', '用户修正后的文字'); await h.controller.start('one'); h.current().onPreview('新内容');
  assert.equal(h.drafts.get('one'), '用户修正后的文字\n新内容');
});

test('speech cannot overwrite a newer external draft or resurrect a removed session', async () => {
  for (const remove of [false, true]) {
    const h = harness(); await h.controller.start('one'); h.current().onPreview('识别中');
    if (remove) h.drafts.delete('one'); else h.drafts.set('one', '其他来源的新草稿');
    h.current().onPreview('晚到的结果'); h.current().onText('晚到的最终结果');
    assert.equal(h.drafts.get('one'), remove ? undefined : '其他来源的新草稿');
    assert.equal(h.drafts.get('two'), '另一个会话'); assert.equal(h.state().busy, false);
  }
});

test('cancel also preserves an external edit instead of restoring over it', async () => {
  const h = harness(); await h.controller.start('one'); h.current().onPreview('识别中');
  h.drafts.set('one', '最新编辑'); h.controller.cancel(true);
  assert.equal(h.drafts.get('one'), '最新编辑');
});

test('permission recovery uses an explicit action and repeated taps cannot create another capture', async () => {
  const h = harness(); h.calls.permissionDenied = true; h.calls.startError = Error('麦克风未授权');
  await h.controller.start('one');
  assert.equal(h.state().permissionRequired, true); assert.equal(h.state().busy, false);
  h.calls.startError = undefined; h.calls.permissionDenied = false;
  await h.controller.start('one', true); await h.controller.start('one', true);
  assert.equal(h.calls.starts.length, 2); assert.equal(h.current().requestSettings, true);
  assert.equal(h.state().busy, true);
});

test('finish stops the listening clock but keeps finalizing until the transcript is delivered', async () => {
  const h = harness(); await h.controller.start('one');
  await h.controller.finish(); assert.equal(h.calls.finishes, 0);
  h.current().onStatus('listening'); for (const callback of h.timers.values()) callback();
  assert.equal(h.state().seconds, 1);
  await h.controller.finish();
  assert.equal(h.calls.finishes, 1); assert.equal(h.state().busy, true); assert.equal(h.timers.size, 0);
  h.current().onPreview('最终文字'); h.current().onText('最终文字'); h.current().onStatus('finished');
  assert.equal(h.state().busy, false); assert.equal(h.drafts.get('one'), '原有草稿\n最终文字');
});

test('live levels update only the meter, reset on completion, and ignore callbacks from an earlier recording', async () => {
  const h = harness(); await h.controller.start('one'); const old = h.current();
  old.onLevel(1); assert.equal(h.state().levelAvailable, false);
  old.onStatus('listening'); old.onLevel(0.2);
  assert.equal(h.state().levelAvailable, true); assert.ok(h.state().levels.at(-1) > 0);
  assert.deepEqual(h.writes, []); assert.equal(h.state().seconds, 0);
  old.onLevel(undefined); assert.equal(h.state().levelAvailable, false);
  old.onLevel(0); assert.equal(h.state().levelAvailable, true); assert.ok(h.state().levels.every(level => level === 0));
  await h.controller.finish(); old.onLevel(1);
  assert.equal(h.state().levelAvailable, false); assert.ok(h.state().levels.every(level => level === 0));
  old.onStatus('finished'); await h.controller.start('two'); h.current().onStatus('listening');
  old.onLevel(1); assert.equal(h.state().levelAvailable, false);
  h.current().onLevel(0.1); h.controller.cancel();
  assert.equal(h.state().levelAvailable, false); assert.ok(h.state().levels.every(level => level === 0));
});


test('switching display language does not interrupt voice timing, transcript updates, or finish controls', async () => {
  const locale = { language: 'zh-CN' }, h = harness('Keep this draft', locale);
  await h.controller.start('one'); h.current().onStatus('listening');
  h.current().onPreview('原始识别结果');
  assert.equal(h.presentation.voiceInputStatusLabel(h.state().status), zh('chat_listening'));
  const timer = [...h.timers.keys()][0];
  locale.language = 'en';
  assert.equal(h.presentation.voiceInputStatusLabel(h.state().status), 'Listening');
  assert.equal(h.state().status, 'listening');
  assert.equal([...h.timers.keys()][0], timer);
  for (const callback of h.timers.values()) callback();
  assert.equal(h.state().seconds, 1);
  h.current().onLevel(0.5); assert.equal(h.state().levelAvailable, true);
  await h.controller.finish(); assert.equal(h.calls.finishes, 1);
  assert.equal(h.state().status, 'recognizing'); assert.equal(h.timers.size, 0);
  h.current().onText('Final transcript'); h.current().onStatus('finished');
  assert.equal(h.drafts.get('one'), 'Keep this draft\nFinal transcript');
  assert.equal(h.state().busy, false);
});
