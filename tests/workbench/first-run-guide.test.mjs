import assert from 'node:assert/strict';
import { test } from 'node:test';
import { fixture, harness, model, plain, settingsDrafts } from '../helpers/workbench-harness.mjs';

test('first launch opens a conversation and resumes setup without losing an SSH draft', async () => {
  const h = harness();
  await h.index.restore();
  assert.equal(h.index.firstRunStep, 1);
  assert.ok(h.index.selectedTaskId);
  h.index.openFirstRunConfiguration();
  h.index.hostEditor.address = 'draft.example.com';
  h.index.hostEditor.username = 'developer';
  h.index.returnFromSettingsPage();
  await h.index.advanceFirstRun();
  assert.equal(h.index.firstRunStep, 2);
  assert.equal(settingsDrafts.get('first-run/progress'), 'model');
  assert.equal(settingsDrafts.read('hosts/draft/new').address, 'draft.example.com');
  await h.index.restore();
  assert.equal(h.index.firstRunStep, 2);
  h.index.backFirstRun();
  h.index.openFirstRunConfiguration();
  assert.equal(h.index.hostEditor.address, 'draft.example.com');
  assert.equal(h.index.firstRunGuideVisible(), false, 'configuration temporarily covers the card');
  assert.equal(h.calls.connects.length, 0);
});

test('closing the guide keeps the same conversation and draft and does not repeat on restart', async () => {
  const h = harness();
  await h.index.restore();
  const selected = h.index.selectedTaskId;
  const count = h.index.tasks.length;
  h.index.setDraft('Keep my input');
  await h.index.finishFirstRun();
  assert.equal(h.index.firstRunStep, 0);
  assert.equal(settingsDrafts.get('first-run/progress'), 'done');
  assert.ok(h.index.selectedTaskId);
  assert.equal(model.isGlobalTask(h.index.task()), true);
  assert.equal(h.index.selectedTaskId, selected);
  assert.equal(h.index.tasks.length, count);
  assert.equal(h.index.task().draft, 'Keep my input');
  assert.equal(h.calls.agentSends.length, 0);
  assert.equal(h.calls.connects.length, 0);
  await h.index.restore();
  assert.equal(h.index.firstRunStep, 0);
});

test('saving an SSH machine advances onboarding without initiating a connection', async () => {
  const h = harness();
  await h.index.restore();
  h.index.openFirstRunConfiguration();
  Object.assign(h.index.hostEditor, { name: 'Test server', address: 'dev.example.com', username: 'developer', port: '22' });
  await h.index.saveHost();
  assert.equal(h.index.hostEditor.error, '');
  assert.equal(h.index.firstRunStep, 2);
  assert.deepEqual(plain(h.index.settingsPages), []);
  assert.equal(h.index.configuredHosts()[0].hostname, 'dev.example.com');
  assert.equal(settingsDrafts.get('first-run/progress'), 'model');
  assert.equal(h.calls.connects.length, 0);
  await h.index.restore();
  assert.equal(h.index.firstRunStep, 2);
});

test('reopening setup from settings preserves existing sessions and uses the saved host', async () => {
  const h = harness();
  const state = h.open(fixture());
  h.index.settingsPages = ['overview', 'general'];
  const tasks = plain(h.index.tasks);
  h.index.startFirstRun();
  assert.equal(h.index.firstRunStep, 1);
  h.index.openFirstRunConfiguration();
  assert.equal(h.index.activeSettingsPage(), 'host');
  h.index.returnFromSettingsPage();
  assert.deepEqual(plain(h.index.settingsPages), []);
  assert.deepEqual(plain(h.index.tasks), tasks);
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.equal(h.calls.connects.length, 0);
});

test('saving a model returns to the existing conversation while unrelated background changes keep their page', async () => {
  for (const leaveAccounts of [false, true]) {
    settingsDrafts.reset();
    const h = harness();
    await h.index.restore();
    const selected = h.index.selectedTaskId;
    h.index.setDraft('Keep my input');
    await h.index.advanceFirstRun();
    h.index.openFirstRunConfiguration();
    if (leaveAccounts) h.index.settingsPages = ['general'];
    h.behavior.accounts = [{ id: 'model', provider: 'openai', updatedAt: 1 }];
    await h.index.firstRunAccountsChanged();
    assert.equal(h.index.selectedTaskId, selected);
    assert.equal(h.index.task().draft, 'Keep my input');
    assert.equal(h.index.firstRunStep, leaveAccounts ? 2 : 0);
    assert.deepEqual(plain(h.index.settingsPages), leaveAccounts ? ['general'] : []);
  }
});

test('the guide fits the conversation across widths and yields space to the keyboard and configuration pages', async () => {
  const h = harness();
  await h.index.restore();
  h.index.toolsOpen = false;
  h.index.viewportHeight = 800;
  const selected = h.index.selectedTaskId;
  for (const width of [940, 390, 300, 940]) {
    h.index.viewportWidth = width;
    assert.equal(h.index.firstRunGuideVisible(), true);
    assert.ok(h.index.firstRunGuideWidth() <= width - 32);
    assert.ok(h.index.firstRunGuideX() >= 16);
    assert.ok(h.index.firstRunGuideX() + h.index.firstRunGuideWidth() <= width - 16);
    assert.equal(h.index.selectedTaskId, selected);
  }
  h.index.workbenchForeground = false;
  assert.equal(h.index.firstRunGuideVisible(), true, 'a visible inactive desktop window keeps its guide');
  h.index.workbenchForeground = true;
  h.index.keyboardVisible = true;
  assert.equal(h.index.firstRunGuideVisible(), false);
  h.index.keyboardVisible = false;
  h.index.openFirstRunConfiguration();
  assert.equal(h.index.firstRunGuideVisible(), false);
  h.index.returnFromSettingsPage();
  assert.equal(h.index.firstRunGuideVisible(), true);
});
