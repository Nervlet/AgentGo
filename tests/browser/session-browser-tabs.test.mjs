import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const { sessionBrowserTab, showSessionBrowser: show, hideSessionBrowser: hide, MAX_RESIDENT_BROWSER_TABS: limit } =
  loadEts('entry/src/main/ets/core/browser/SessionBrowserTabs.ets');

test('retains the three most recently used pages and marks an evicted chat without retaining a URL', () => {
  let tabs = [];
  for (let i = 0; i < limit; i++) tabs = show(tabs, `chat${i}`, 'host');
  tabs = show(tabs, 'chat0', 'host');
  tabs = show(tabs, 'next', 'host');
  const resident = id => sessionBrowserTab(tabs, id, 'host')?.resident;
  assert.equal(resident('chat0'), true);
  assert.equal(resident('chat1'), false);
  assert.equal(tabs.filter(tab => tab.resident).length, limit);
  tabs = show(tabs, 'chat1', 'host');
  assert.equal(resident('chat1'), true);
  assert.equal(sessionBrowserTab(tabs, 'chat1', 'host').released, true);
  assert.equal(tabs.filter(tab => tab.resident).length, limit);
  assert.ok(tabs.every(tab => !('url' in tab)));
});

test('hidden preparation never evicts the browser belonging to the viewed chat', () => {
  let tabs = show([], 'viewed', 'host');
  tabs = show(tabs, 'old', 'host');
  tabs = show(tabs, 'newer', 'host');
  tabs = show(tabs, 'hidden', 'host', 'viewed');
  assert.equal(sessionBrowserTab(tabs, 'viewed', 'host').resident, true);
  assert.equal(sessionBrowserTab(tabs, 'old', 'host').resident, false);
  assert.equal(tabs.filter(tab => tab.resident).length, limit);
});

test('collapse and another tool preserve the mounted page but a host change never reuses it', () => {
  let tabs = show([], 'chat', 'host');
  tabs = hide(tabs, tabs[0], true);
  assert.equal(tabs[0].selected, true);
  assert.equal(tabs[0].expanded, false);
  assert.equal(tabs[0].resident, true);
  tabs = hide(tabs, tabs[0], false);
  assert.equal(tabs[0].selected, false);
  tabs = show(tabs, 'chat', 'new-host');
  assert.equal(sessionBrowserTab(tabs, 'chat', 'host'), undefined);
  assert.equal(tabs.length, 1);
  assert.equal(tabs[0].released, false);
});
