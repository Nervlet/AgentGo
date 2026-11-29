import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts, loadEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
import { frameModel } from '../helpers/conversation-list-model.mjs';

const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ComposerTextArea.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'ComposerTextArea');

function harness() {
  const frames = [], drafts = [], compositions = [];
  let rect = { height: 0 }, reads = 0;
  const exports = {};
  runEts(compiled, { exports, TextAreaController: class {
    getTextContentRect() { reads++; return rect; }
  }, require(name) {
    if (name === '../../../shared/model/FrameUpdate') return frameModel;
    if (name === '../../../core/settings/AppAppearance') return loadEts('entry/src/main/ets/core/settings/AppAppearance.ets');
    if (name === '../../../shared/model/ComponentMetrics') return loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets');
    throw new Error('Unexpected dependency: ' + name);
  } });
  const input = new exports.ComposerTextArea();
  input.taskId = 'original';
  input.getUIContext = () => ({ px2vp: value => value / 2.75, postFrameCallback: callback => frames.push(callback) });
  input.onDraft = (id, value) => { drafts.push({ id, value }); input.value = value; input.onValueChanged(); };
  input.onComposing = (id, composing) => compositions.push({ id, composing });
  const flush = () => { const callbacks = frames.splice(0); callbacks.forEach(callback => callback.onFrame(0)); callbacks.forEach(callback => callback.onIdle(0)); };
  const layout = height => { rect = height === undefined ? undefined : { height }; };
  input.aboutToAppear(); flush();
  return { input, frames, drafts, compositions, layout, flush, get reads() { return reads; } };
}

test('composer grows, shrinks and clears from actual native text geometry after layout', () => {
  const h = harness();
  for (const [value, nativeHeight, expected] of [['first\nsecond\nthird', 165, 72], ['first', 55, 36], ['', 0, 36]]) {
    h.input.changed(value); h.layout(nativeHeight); h.flush();
    assert.equal(h.input.inputHeight, expected);
    assert.equal(h.drafts.at(-1).value, value);
  }
});

test('soft wrapping and width changes use layout height, not newline count or previous maximum', () => {
  const h = harness(); h.input.changed('中文 and emoji 👩🏽‍💻 '.repeat(30));
  h.layout(880); h.flush(); assert.equal(h.input.inputHeight, 116);
  h.layout(220); h.input.measure(); h.flush(); assert.equal(h.input.inputHeight, 92);
  h.layout(55); h.input.measure(); h.flush(); assert.equal(h.input.inputHeight, 36);
});

test('native layout is read after the frame and repeated changes coalesce without a refresh loop', () => {
  const h = harness(); const reads = h.reads;
  h.input.changed('a'); h.input.changed('a\nb'); h.input.changed('a\nb\nc');
  assert.equal(h.frames.length, 1);
  const frame = h.frames.shift(); frame.onFrame(0); assert.equal(h.reads, reads);
  h.layout(165); frame.onIdle(0);
  assert.equal(h.input.inputHeight, 72); assert.equal(h.reads, reads + 1); assert.equal(h.frames.length, 0);
});

test('programmatic send clearing and voice insertion remeasure even without a native input event', () => {
  const h = harness(); h.input.value = 'voice\ntext'; h.input.onValueChanged(); h.layout(110); h.flush();
  assert.equal(h.input.inputHeight, 52);
  h.input.value = ''; h.input.onValueChanged(); assert.equal(h.input.inputHeight, 36);
  h.layout(0); h.flush(); assert.equal(h.input.inputHeight, 36); assert.deepEqual(h.drafts, []);
});

test('live voice text remeasures while late keyboard edits cannot overwrite it', () => {
  const h = harness(); h.input.readOnly = true;
  h.input.value = '原有草稿\n实时识别'; h.input.onValueChanged(); h.layout(110); h.flush();
  h.input.changed('迟到的键盘输入', { offset: 0, value: 'preview' });
  assert.deepEqual(h.drafts, []); assert.deepEqual(h.compositions, []); assert.equal(h.input.inputHeight, 52);
  h.input.readOnly = false; h.input.changed('修正识别文字');
  assert.equal(h.drafts.at(-1).value, '修正识别文字');
});

test('IME preview is measured without storing or submitting unconfirmed candidates', () => {
  const h = harness();
  h.input.changed('', { offset: 0, value: 'zhongwen'.repeat(20) }); h.layout(330); h.flush();
  assert.equal(h.input.inputHeight, 116);
  assert.deepEqual(h.drafts, [{ id: 'original', value: '' }]);
  h.input.changed('中文', { offset: -1, value: '' }); h.layout(55); h.flush();
  assert.equal(h.input.inputHeight, 36);
  assert.deepEqual(h.compositions, [{ id: 'original', composing: true }, { id: 'original', composing: false }]);
});

test('leaving an editor invalidates pending measurement and retains the originating draft identity', () => {
  const h = harness(); h.input.changed('old task edit'); h.input.aboutToDisappear();
  h.layout(1000); h.flush(); assert.equal(h.input.inputHeight, 36);
  assert.equal(h.drafts.at(-1).id, 'original');
  h.input.measure(); assert.equal(h.frames.length, 0);
});

test('ghost text uses the native placeholder and cannot enlarge an empty editor', () => {
  const h = harness();
  h.input.placeholder = 'Ask anything';
  h.input.suggestion = 'Run the tests';
  assert.equal(h.input.nativePlaceholder(), 'Run the tests');
  h.layout(220); h.input.measure(); h.flush();
  assert.equal(h.input.inputHeight, 36);
  assert.deepEqual(h.drafts, []);
  h.input.changed('typing');
  assert.equal(h.input.nativePlaceholder(), 'Ask anything');
  assert.match(source, /TextArea\(\{ text: this\.value, placeholder: this\.nativePlaceholder\(\)/);
  assert.match(source, /labelVisible: false/);
  assert.match(source, /\.overlay\(this\.suggestionAction,/);
  const action = readFileSync(new URL('../../entry/src/main/ets/shared/components/FormAction.ets', import.meta.url), 'utf8');
  assert.match(action, /stateEffect: this\.labelVisible/);
  assert.match(action, /\.hoverEffect\(this\.labelVisible \? HoverEffect\.Auto : HoverEffect\.None\)/);
});

test('unavailable and invalid native measurements cannot corrupt editor geometry', () => {
  const h = harness();
  for (const invalid of [undefined, NaN, Infinity, -1]) {
    h.layout(invalid); h.input.measure(); h.flush(); assert.equal(h.input.inputHeight, 36);
  }
});
