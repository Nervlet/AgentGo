import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { zh } from '../helpers/localization.mjs';

function component(name, dependencies = {}) {
  const path = name === 'WorkbenchLoadFailure' ? 'workbench' : 'chat';
  const source = readFileSync(new URL(`../../entry/src/main/ets/features/${path}/components/${name}.ets`, import.meta.url), 'utf8');
  const exports = {};
  runEts(compileArkUIController(source, name), {
    exports, setTimeout, clearTimeout, require(key) { assert.ok(key in dependencies, key); return dependencies[key]; }
  });
  return new exports[name]();
}

test('connection recovery separates SSH, account and healthy transports with failed runs', () => {
  const pane = component('AgentConnectionPane', {
    '../../../core/agent/AgentErrorKind': loadEts('entry/src/main/ets/core/agent/AgentErrorKind.ets')
  });
  Object.assign(pane, { error: 'test error', sshDisconnected: true, hasDraft: true });
  assert.equal(pane.failedLabel().id, 'app.string.chat_ssh_disconnected');
  assert.equal(pane.hint().id, 'app.string.chat_reconnect_draft');
  Object.assign(pane, { errorKind: 'auth', connected: true, sshDisconnected: false });
  assert.equal(pane.signInRequired(), true);
  assert.equal(pane.hint().id, 'app.string.chat_login_draft');
  pane.errorKind = 'run';
  assert.equal(pane.signInRequired(), false);
  assert.equal(pane.reconnectable(), false);
  pane.detailsOpen = true; pane.resetDetails(); assert.equal(pane.detailsOpen, false);
});

test('turn details expand locally and known runtime codes select recovery actions', () => {
  const row = component('ConversationError', {
    '../../settings/model/FeedbackTarget': loadEts('entry/src/main/ets/features/settings/model/FeedbackTarget.ets')
  });
  row.message = { id: 'a', errorExpanded: false, error: 'HTTP 401' };
  const changes = [];
  row.onBeforeResize = () => changes.push(row.message.errorExpanded);
  row.onContentChanged = () => changes.push(row.message.errorExpanded);
  row.toggle(); row.toggle();
  assert.deepEqual(changes, [false, true, true, false]);
  assert.equal(row.needsAccount(), false, 'unstructured text must not trigger account changes');
  row.failureCode = 'AUTH_FAILED'; assert.equal(row.needsAccount(), true);
  row.failureCode = 'NETWORK_ERROR'; assert.equal(row.title().id, 'app.string.chat_network_interrupted');
  row.failureCode = 'RECOVERY_CONFLICT'; assert.equal(row.title().id, 'app.string.chat_recovery_conflict');
});

test('technical details copy only on request and a clipboard failure stays inline', () => {
  let fail = true;
  const writes = [];
  const details = component('ChatErrorDetails', {
    '../../../shared/components/LocalSelectionCopy': { writeLocalPlainText(text) {
      if (fail) throw Error('clipboard busy');
      writes.push(text);
    } }
  });
  details.detail = 'diagnostic';
  assert.deepEqual(writes, []);
  details.copy(); assert.equal(details.copyFailed, true); assert.equal(details.copied, false);
  fail = false;
  details.copy(); assert.equal(details.copyFailed, false); assert.deepEqual(writes, ['diagnostic']);
  details.aboutToDisappear(); assert.equal(details.copied, false);
});

test('load failure details preserve unexpected reasons and never repeat the generic storage message', () => {
  const pane = component('WorkbenchLoadFailure');
  pane.reason = 'database busy'; assert.equal(pane.detail(), pane.reason);
  pane.kind = 'read'; assert.equal(pane.detail(), zh('app_workbench_reopen_hint'));
  pane.kind = 'version'; assert.equal(pane.detail(), zh('app_workbench_version_hint'));
});
