import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { applicationHosts } from '../helpers/application-hosts.mjs';
const nav = loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets');
const plain = value => JSON.parse(JSON.stringify(value));

test('wide settings reserve a narrow navigation column and usable editor width; compact screens remain one page', () => {
  for (const width of [320, 375, 480, 599]) {
    assert.equal(nav.settingsUseSplit(width), false); assert.equal(nav.settingsSidebarWidth(width), 0);
  }
  for (const width of [600, 700, 940, 1200]) {
    const left = nav.settingsSidebarWidth(width);
    assert.equal(nav.settingsUseSplit(width), true); assert.ok(left >= 176 && left <= 224);
    assert.ok(width - left >= 424); assert.ok(left < width - left);
  }
  assert.equal(nav.settingsUseSplit(NaN), false);
});

test('wide overview opens connections once; folding preserves the chosen category and editor route', () => {
  const root = ['overview']; assert.equal(nav.adaptSettingsPages(root, 390), root);
  const wide = nav.adaptSettingsPages(root, 940); assert.deepEqual(plain(wide), ['overview', 'connections']);
  assert.equal(nav.adaptSettingsPages(wide, 390), wide);
  for (const route of [['overview', 'connections', 'host'], ['overview', 'credentials'], ['overview', 'connections', 'host', 'credentials']]) {
    assert.equal(nav.adaptSettingsPages(route, 390), route);
    assert.equal(nav.adaptSettingsPages(route, 940), route);
  }
});

test('primary navigation replaces the category stack and selecting the current category preserves its editor', () => {
  const editor = ['overview', 'connections', 'host'];
  assert.equal(nav.settingsCategory(editor), 'connections');
  assert.equal(nav.selectSettingsCategory(editor, 'connections'), editor);
  const next = nav.selectSettingsCategory(editor, 'credentials'); assert.deepEqual(plain(next), ['overview', 'credentials']);
  assert.equal(nav.settingsCategory(next), 'credentials');
  assert.equal(nav.selectSettingsCategory(next, 'credentials'), next);
});

test('back returns from details, exits wide root settings, and preserves compact overview navigation', () => {
  assert.deepEqual(plain(nav.backSettingsPage(['overview', 'connections', 'host'], 940)), ['overview', 'connections']);
  assert.deepEqual(plain(nav.backSettingsPage(['overview', 'connections'], 940)), []);
  assert.deepEqual(plain(nav.backSettingsPage(['overview', 'credentials'], 940)), []);
  assert.deepEqual(plain(nav.backSettingsPage(['overview', 'credentials'], 390)), ['overview']);
  const credentialPicker = ['overview', 'connections', 'host', 'credentials'];
  assert.equal(nav.settingsRootDetail(credentialPicker), false);
  assert.deepEqual(plain(nav.backSettingsPage(credentialPicker, 940)), ['overview', 'connections', 'host']);
  assert.deepEqual(plain(nav.backSettingsPage(['host'], 940)), []);
});

test('terminal appearance is an independent settings category and folding preserves its route', () => {
  const terminal = nav.selectSettingsCategory(['overview', 'connections', 'host'], 'terminal');
  assert.deepEqual(plain(terminal), ['overview', 'terminal']);
  assert.equal(nav.settingsCategory(terminal), 'terminal');
  assert.equal(nav.selectSettingsCategory(terminal, 'terminal'), terminal);
  assert.equal(nav.settingsRootDetail(terminal), true);
  assert.equal(nav.adaptSettingsPages(terminal, 390), terminal);
  assert.equal(nav.adaptSettingsPages(terminal, 940), terminal);
  assert.deepEqual(plain(nav.backSettingsPage(terminal, 390)), ['overview']);
  assert.deepEqual(plain(nav.backSettingsPage(terminal, 940)), []);
});

test('archives are a workspace destination rather than a settings category', () => {
  assert.equal(nav.SETTINGS_GROUPS.flatMap(g => g.items).some(i => i.category === 'archives'), false);
});

const observed = { Observed: value => value };
const { HostEditorState } = loadEts('entry/src/main/ets/features/settings/model/HostEditorState.ets', {
  '../../../core/application/ApplicationHosts': applicationHosts,
  '../../../core/ssh/HostProfile': loadEts('entry/src/main/ets/core/ssh/HostProfile.ets')
}, observed);
const { SettingsEditorState } = loadEts('entry/src/main/ets/features/settings/model/SettingsEditorState.ets', {}, observed);

test('connection drafts retain edits independently of credential child pages and report exactly what must be saved', () => {
  const draft = new HostEditorState();
  const host = { id: 'saved', name: 'Mac mini', hostname: 'mini.local', username: 'dev', port: 22, authentication: 'privateKey', credentialId: 'key' };
  draft.open(host); assert.equal(draft.dirty(), false);
  draft.name = 'Edited'; draft.address = 'other.local'; draft.port = '2222';
  const editors = new SettingsEditorState(); editors.credentialSelectionMode = true; editors.credentialSelectionKind = 'privateKey';
  const route = ['overview', 'connections', 'host', 'credentials'];
  for (const width of [390, 940, 390]) {
    assert.equal(nav.adaptSettingsPages(route, width), route);
    assert.equal(draft.dirty(), true);
    assert.equal(draft.name, 'Edited'); assert.equal(draft.address, 'other.local');
    assert.equal(editors.credentialSelectionMode, true);
  }
  draft.credentialId = 'new-key';
  assert.deepEqual(plain(draft.profile()), { ...host, name: 'Edited', hostname: 'other.local', port: 2222, credentialId: 'new-key' });
  assert.equal(host.name, 'Mac mini');
  draft.baseline = draft.signature(); assert.equal(draft.dirty(), false);
});

test('changing authentication clears incompatible credentials while keeping an unchanged method and draft intact', () => {
  const draft = new HostEditorState();
  draft.open({ id: 'saved', name: 'Dev', hostname: 'dev.local', username: 'dev', port: 22, authentication: 'privateKey', credentialId: 'key' });
  draft.chooseAuthentication('privateKey'); assert.equal(draft.credentialId, 'key');
  draft.chooseAuthentication('password'); assert.equal(draft.credentialId, '');
  draft.credentialId = 'password'; draft.chooseAuthentication('password'); assert.equal(draft.credentialId, 'password');
  assert.equal(draft.dirty(), true);
  draft.port = 'not-a-port'; assert.throws(() => draft.profile(), /端口/);
  assert.equal(draft.name, 'Dev'); assert.equal(draft.credentialId, 'password');
});


test('network plugin detail keeps its category and returns to the catalog across fold changes',()=>{
 const pages=nav.openSettingsPage(['overview','plugins'],'plugin-proxy');
 assert.equal(nav.settingsCategory(pages),'plugins');assert.equal(nav.settingsRootDetail(pages),false);
 for(const width of [390,940,390]){
  assert.equal(nav.adaptSettingsPages(pages,width),pages);
  assert.equal(nav.selectSettingsCategory(pages,'plugins'),pages);
  assert.deepEqual(plain(nav.backSettingsPage(pages,width)),['overview','plugins']);
 }
});

test('about versions opens from the brand and keeps its route across folded layouts', () => {
  const pages = nav.selectSettingsCategory(['overview', 'accounts'], 'about');
  assert.deepEqual(plain(pages), ['overview', 'about']);
  assert.equal(nav.settingsCategory(pages), 'about');
  assert.equal(nav.settingsRootDetail(pages), true);
  for (const width of [390, 940, 390]) assert.equal(nav.adaptSettingsPages(pages, width), pages);
  assert.deepEqual(plain(nav.backSettingsPage(pages, 390)), ['overview']);
  assert.deepEqual(plain(nav.backSettingsPage(pages, 940)), []);
});
