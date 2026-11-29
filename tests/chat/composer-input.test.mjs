import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts, loadEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
import { frameModel } from '../helpers/conversation-list-model.mjs';
import { KeyCode, KeyType, keyEvent } from '../helpers/key-events.mjs';

const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ComposerTextArea.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'ComposerTextArea');

function harness() {
  const frames = [], drafts = [], compositions = [], focusRequests = [];
  let rect = { height: 0 }, reads = 0;
  const exports = {};
  runEts(compiled, { exports, KeyType, TextAreaController: class {
    getTextContentRect() { reads++; return rect; }
  }, require(name) {
    if (name === '../../../shared/model/FrameUpdate') return frameModel;
    if (name === '../../../shared/model/AppKeyboard') return loadEts('entry/src/main/ets/shared/model/AppKeyboard.ets', { '@kit.InputKit': { KeyCode } });
    if (name === '../../../core/settings/AppAppearance') return loadEts('entry/src/main/ets/core/settings/AppAppearance.ets');
    if (name === '../../../shared/model/ComponentMetrics') return loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets');
    throw new Error('Unexpected dependency: ' + name);
  } });
  const input = new exports.ComposerTextArea();
  input.taskId = 'original';
  input.getUIContext = () => ({ px2vp: value => value / 2.75, postFrameCallback: callback => frames.push(callback),
    getFocusController: () => ({ requestFocus: id => focusRequests.push(id) }) });
  input.onDraft = (id, value) => { drafts.push({ id, value }); input.value = value; input.onValueChanged(); };
  input.onComposing = (id, composing) => compositions.push({ id, composing });
  const flush = () => { const callbacks = frames.splice(0); callbacks.forEach(callback => callback.onFrame(0)); callbacks.forEach(callback => callback.onIdle(0)); };
  const layout = height => { rect = height === undefined ? undefined : { height }; };
  input.aboutToAppear(); flush();
  return { input, frames, drafts, compositions, focusRequests, layout, flush, get reads() { return reads; } };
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

test('ghost text sits after the native caret and the Tab control without resizing the empty editor', () => {
  const h = harness();
  h.input.placeholder = 'Ask anything';
  h.input.suggestion = 'Run the tests';
  assert.equal(h.input.nativePlaceholder(), '', 'do not duplicate the ghost text inside the native caret slot');
  h.layout(220); h.input.measure(); h.flush();
  assert.equal(h.input.inputHeight, 36);
  assert.deepEqual(h.drafts, []);
  h.input.changed('typing');
  assert.equal(h.input.nativePlaceholder(), 'Ask anything');
  assert.match(source, /TextArea\(\{ text: this\.value, placeholder: this\.nativePlaceholder\(\)/);
  assert.match(source, /Row\(\) \{\s*this\.editor\(\)\s*if \(this\.showSuggestion\(\)\) \{[\s\S]*?keycap: true[\s\S]*?Text\(this\.suggestion\)/);
  assert.match(source, /onAction: \(\) => this\.acceptSuggestion\(true\)/);
  assert.match(source, /Text\(this\.suggestion\)[\s\S]*?\.onClick\(\(\) => this\.focusEditor\(\)\)/);
  assert.match(source, /\.layoutWeight\(this\.showSuggestion\(\) \? 0 : 1\)/);
  assert.doesNotMatch(source, /\.overlay\(|\.responseRegion\(/);
  const action = readFileSync(new URL('../../entry/src/main/ets/shared/components/FormAction.ets', import.meta.url), 'utf8');
  assert.match(action, /\.constraintSize\(\{ minHeight: ComponentMetrics\.touchSize,\s*minWidth: .*ComponentMetrics\.touchSize/);
});

test('tapping the ghost text only focuses the same native editor and keeps the draft empty', () => {
  const h = harness(); h.input.suggestion = 'Run the tests';
  h.input.onAcceptSuggestion = () => assert.fail('focusing the preview must not accept it');
  h.input.onSubmit = () => assert.fail('focusing the preview must not send');
  h.input.focusEditor();
  assert.deepEqual(h.focusRequests, ['session-draft-input']);
  assert.equal(h.input.value, ''); assert.equal(h.input.showSuggestion(), true);
});

test('physical Tab and the visible keycap share draft-only acceptance; tap focuses the native editor', () => {
  for (const tap of [false, true]) {
    const h = harness(), accepted = [];
    h.input.suggestion = 'Run the tests';
    h.input.onAcceptSuggestion = (id, value) => { accepted.push({ id, value }); h.input.value = value; };
    h.input.onSubmit = () => assert.fail('accepting a suggestion must not send');
    if (tap) {
      h.input.acceptSuggestion(true);
      h.input.acceptSuggestion(true);
    } else {
      assert.equal(h.input.handleKey(keyEvent(KeyCode.KEYCODE_TAB, ['Shift'])), false);
      assert.equal(h.input.handleKey(keyEvent(KeyCode.KEYCODE_TAB)), true);
      assert.equal(h.input.handleKey(keyEvent(KeyCode.KEYCODE_TAB)), true, 'held Tab does not accept again');
      assert.equal(h.input.handleKey(keyEvent(KeyCode.KEYCODE_TAB, [], KeyType.Up)), true);
      assert.equal(h.input.handleKey(keyEvent(KeyCode.KEYCODE_TAB)), false, 'normal Tab behavior resumes once filled');
    }
    assert.deepEqual(accepted, [{ id: 'original', value: 'Run the tests' }]);
    assert.deepEqual(h.focusRequests, tap ? ['session-draft-input'] : []);
    assert.equal(h.input.showSuggestion(), false);
  }
});

test('the suggestion button and Tab acceptance are unavailable with no offer, during IME composition or while read-only', () => {
  const h = harness();
  h.input.onAcceptSuggestion = () => assert.fail('no visible suggestion may be accepted');
  for (const state of [{ suggestion: '' }, { suggestion: 'Cached offer', readOnly: true }, { readOnly: false, composing: true }]) {
    Object.assign(h.input, state);
    assert.equal(h.input.showSuggestion(), false);
    assert.equal(h.input.handleKey(keyEvent(KeyCode.KEYCODE_TAB)), false);
    h.input.acceptSuggestion(true);
  }
  assert.deepEqual(h.focusRequests, []);
});

test('unavailable and invalid native measurements cannot corrupt editor geometry', () => {
  const h = harness();
  for (const invalid of [undefined, NaN, Infinity, -1]) {
    h.layout(invalid); h.input.measure(); h.flush(); assert.equal(h.input.inputHeight, 36);
  }
});
