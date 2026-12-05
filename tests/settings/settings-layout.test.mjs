import { zh } from '../helpers/localization.mjs';
import { beforeEach } from 'node:test';
import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
const settingsDrafts = memorySettingsDrafts();
beforeEach(() => settingsDrafts.reset());
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { applicationHosts } from '../helpers/application-hosts.mjs';
const nav = loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets');
const layout = loadEts('entry/src/main/ets/features/settings/model/SettingsLayout.ets');
const { ComponentMetrics: M } = loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets');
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

test('one content-width policy fills narrow panes and gives wider desktop lists and document editors more room', () => {
  const list = ['connections', 'local-environments', 'accounts', 'credentials', 'mcp'];
  const reading = ['overview', 'general', 'network', 'identity', 'cloud-sync', 'web-access', 'agent-browser', 'appearance', 'terminal', 'about'];
  for (const route of list) assert.equal(layout.settingsContentKind(route), 'list');
  for (const route of reading) assert.equal(layout.settingsContentKind(route), 'reading');
  assert.equal(layout.settingsContentKind('host'), 'form');
  assert.equal(layout.settingsContentKind('agents'), 'editor');
  for (const kind of ['list', 'reading', 'form', 'editor']) {
    for (const viewport of [320, 390, 599, 600, 840]) {
      const pane = viewport - nav.settingsSidebarWidth(viewport);
      assert.equal(layout.settingsContentWidth(pane, kind), pane, `${kind} at ${viewport} vp`);
    }
  }
  const gutter = 2 * M.pageInset;
  const wide = 1680 - nav.settingsSidebarWidth(1680);
  for (const [kind, cap] of [['list', M.settingsListMaxWidth], ['reading', M.settingsContentMaxWidth],
    ['form', M.formMaxWidth], ['editor', M.settingsEditorMaxWidth]]) {
    const content = layout.settingsContentWidth(wide, kind);
    assert.equal(content, cap + gutter);
    assert.ok(wide > content);
  }
  assert.ok(M.settingsEditorMaxWidth > M.settingsListMaxWidth && M.settingsListMaxWidth > M.settingsContentMaxWidth);
  assert.ok(M.settingsContentMaxWidth > M.formMaxWidth);
  assert.equal(layout.settingsContentWidth(850, 'list'), 850);
  assert.equal(layout.settingsContentWidth(NaN, 'form'), 0);
});

test('wide overview opens connections once; folding preserves the chosen category and editor route', () => {
  const root = ['overview']; assert.equal(nav.adaptSettingsPages(root, 390), root);
  const wide = nav.adaptSettingsPages(root, 940); assert.deepEqual(plain(wide), ['overview', 'connections']);
  assert.equal(nav.adaptSettingsPages(wide, 390), wide);
  for (const route of [['overview', 'identity'], ['overview', 'general'], ['overview', 'cloud-sync'], ['overview', 'connections', 'host'], ['overview', 'credentials'], ['overview', 'agents'], ['overview', 'connections', 'host', 'credentials']]) {
    assert.equal(nav.adaptSettingsPages(route, 390), route);
    assert.equal(nav.adaptSettingsPages(route, 940), route);
  }
});

test('primary navigation replaces the category stack and selecting the current category preserves its editor', () => {
  const editor = ['overview', 'connections', 'host'];
  assert.equal(nav.settingsCategory(editor), 'connections');
  assert.equal(nav.selectSettingsCategory(editor, 'connections'), editor);
  for (const category of ['identity', 'general', 'cloud-sync', 'credentials', 'terminal', 'about', 'agents']) {
    const next = nav.selectSettingsCategory(editor, category);
    assert.deepEqual(plain(next), ['overview', category]);
    assert.equal(nav.settingsCategory(next), category);
    assert.equal(nav.selectSettingsCategory(next, category), next);
    assert.equal(nav.settingsRootDetail(next), true);
  }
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

test('local development environments are a separate desktop category next to ordinary SSH', () => {
  const { desktopWindowChrome } = loadEts('entry/src/main/ets/shared/model/WindowChrome.ets');
  for (const kind of ['pc', '2in1', 'phone', 'tablet', '']) {
    const items = nav.settingsGroups(desktopWindowChrome(kind))[0].items;
    assert.equal(items[0].category, 'connections');
    assert.equal(items.filter(item => item.category === 'local-environments').length, ['pc', '2in1'].includes(kind) ? 1 : 0);
    if (desktopWindowChrome(kind)) assert.equal(items[1].title, zh('settings_local_development_environments'));
  }
  const root = nav.selectSettingsCategory(['overview', 'connections'], 'local-environments');
  const editor = nav.openSettingsPage(root, 'host', 'local-environments');
  const picker = nav.openSettingsPage(editor, 'credentials');
  assert.deepEqual(plain(root), ['overview', 'local-environments']);
  assert.deepEqual(plain(editor), ['overview', 'local-environments', 'host']);
  for (const width of [390, 940, 390]) {
    assert.equal(nav.adaptSettingsPages(picker, width), picker);
    assert.equal(nav.settingsCategory(picker), 'local-environments');
    assert.deepEqual(plain(nav.backSettingsPage(picker, width)), plain(editor));
    assert.deepEqual(plain(nav.backSettingsPage(editor, width)), plain(root));
  }
  assert.equal(nav.settingsRootDetail(root), true);
  assert.deepEqual(plain(nav.backSettingsPage(root, 390)), ['overview']);
  assert.deepEqual(plain(nav.backSettingsPage(root, 940)), []);
});

test('archives are a workspace destination rather than a settings category', () => {
  assert.equal(nav.settingsGroups().flatMap(g => g.items).some(i => i.category === 'archives'), false);
});

const observed = { Observed: value => value };
const { HostEditorState } = loadEts('entry/src/main/ets/features/settings/model/HostEditorState.ets', {
  '../../../core/storage/SettingsDrafts': { SettingsDrafts: settingsDrafts },
  '../../../core/application/ApplicationHosts': applicationHosts,
  '../../../core/ssh/HostProfile': loadEts('entry/src/main/ets/core/ssh/HostProfile.ets')
}, observed);
const { SettingsEditorState } = loadEts('entry/src/main/ets/features/settings/model/SettingsEditorState.ets', { './SettingsNavigation': loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets') }, observed);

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

test('local presets fix their loopback identity and keep three new-connection drafts separate', () => {
  const editor = new HostEditorState();
  editor.open(undefined, 'hishell', 'HiShell');
  assert.deepEqual([editor.address, editor.username, editor.port, editor.authentication], ['127.0.0.1', 'ohos', '8022', 'privateKey']);
  editor.chooseAuthentication('password');
  assert.equal(editor.authentication, 'privateKey');
  editor.port = '8122'; editor.keepDraft();
  editor.open(undefined, 'linux', 'Fusion Development Engine');
  assert.deepEqual([editor.address, editor.username, editor.port], ['127.0.0.1', '', '']);
  editor.username = 'developer'; editor.port = '8023'; editor.keepDraft();
  editor.open(); assert.equal(editor.address, '');
  editor.open(undefined, 'hishell', 'HiShell'); assert.equal(editor.profile().port, 8122);
  editor.clearDraft();
  editor.open(undefined, 'linux', 'Fusion Development Engine');
  assert.equal(editor.profile().localEnvironment, 'linux'); assert.equal(editor.username, 'developer');
  editor.clearDraft(); editor.baseline = editor.signature();
});

test('a password draft survives in memory but never enters the profile, settings draft or signature', () => {
  const draft = new HostEditorState();
  draft.open(); draft.name = 'My host'; draft.address = 'dev.example'; draft.username = 'dev';
  draft.chooseAuthentication('password');
  draft.password = 'must-not-persist';
  draft.keepDraft();
  assert.equal(draft.dirty(), true);
  for (const value of [draft.profile(), draft.signature(), settingsDrafts.read('hosts/draft/new')]) {
    assert.doesNotMatch(JSON.stringify(value), /must-not-persist/);
  }
  draft.open(); assert.equal(draft.password, ''); assert.equal(draft.name, 'My host');
  draft.clearDraft();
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


test('built-in features and network acceleration are top-level categories that keep their route across fold changes',()=>{
 for(const category of ['cloud-sync','web-access','agent-browser','network','appearance','terminal']){
  const pages=nav.selectSettingsCategory(['overview','connections'],category);
  assert.deepEqual(plain(pages),['overview',category]);assert.equal(nav.settingsCategory(pages),category);assert.equal(nav.settingsRootDetail(pages),true);
  for(const width of [390,940,390]){
   assert.equal(nav.adaptSettingsPages(pages,width),pages);
   assert.equal(nav.selectSettingsCategory(pages,category),pages);
  }
  assert.deepEqual(plain(nav.backSettingsPage(pages,390)),['overview']);assert.deepEqual(plain(nav.backSettingsPage(pages,940)),[]);
 }
 assert.deepEqual(plain(nav.settingsGroups().map(group=>group.items.map(item=>item.category))),
  [['connections','credentials','network'],['accounts','agents','mcp','web-access','agent-browser'],['identity','general','cloud-sync','appearance','terminal']]);
});


test('settings navigation translates at read time while keeping category and route identities', () => {
  const locale = { language: 'zh-CN' };
  const localizedNav = loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets', {}, { __testLocaleState: locale });
  const chinese = plain(localizedNav.settingsGroups());
  const route = ['overview', 'connections', 'host'];
  locale.language = 'en';
  const english = plain(localizedNav.settingsGroups());
  assert.equal(chinese.find(group => group.items.some(item => item.category === 'accounts')).items.find(item => item.category === 'accounts').title, zh('settings_model_services_52'));
  assert.equal(english.find(group => group.items.some(item => item.category === 'accounts')).items.find(item => item.category === 'accounts').title, 'Model Services');
  assert.deepEqual(english.flatMap(group => group.items.map(item => item.category)), chinese.flatMap(group => group.items.map(item => item.category)));
  assert.equal(localizedNav.adaptSettingsPages(route, 390), route);
  assert.equal(localizedNav.selectSettingsCategory(route, 'connections'), route);
});
