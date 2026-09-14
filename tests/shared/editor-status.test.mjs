import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const editor = loadEts('entry/src/main/ets/shared/model/EditorStatus.ets');

test('navigation never unmounts a busy editor, even before it becomes dirty', () => {
  assert.equal(editor.editorLeaveDecision({ dirty: false, busy: true }), 'busy');
  assert.equal(editor.editorLeaveDecision({ dirty: true, busy: true }), 'busy');
  assert.equal(editor.editorLeaveDecision({ dirty: true, busy: false }), 'confirm');
  assert.equal(editor.editorLeaveDecision({ dirty: false, busy: false }), 'allow');
});

test('empty creation can leave directly; any typed name, private key, password or passphrase requires discard', () => {
  for (const page of ['generate', 'import', 'password']) {
    assert.equal(editor.credentialEditorDirty(page, '', '', false, false, false), false);
    assert.equal(editor.credentialEditorDirty(page, '  ', '', false, false, false), false);
    assert.equal(editor.credentialEditorDirty(page, 'Mac mini', '', false, false, false), true);
    assert.equal(editor.credentialEditorDirty(page, '', '', true, false, false), true);
    assert.equal(editor.credentialEditorDirty(page, '', '', false, true, false), true);
  }
});

test('saved details remain clean until a name or replacement changes, and returning to the baseline clears dirty', () => {
  assert.equal(editor.credentialEditorDirty('detail', ' Mac mini ', 'Mac mini', false, false, false), false);
  assert.equal(editor.credentialEditorDirty('detail', 'Other', 'Mac mini', false, false, false), true);
  assert.equal(editor.credentialEditorDirty('detail', 'Mac mini', 'Mac mini', false, false, true), false);
  assert.equal(editor.credentialEditorDirty('detail', 'Mac mini', 'Mac mini', true, false, true), true);
  assert.equal(editor.credentialEditorDirty('detail', 'Mac mini', 'Mac mini', false, true, true), true);
  assert.equal(editor.credentialEditorDirty('list', 'Old form', '', true, true, true), false);
});
