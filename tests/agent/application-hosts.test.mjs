import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const profile = loadEts('entry/src/main/ets/core/ssh/HostProfile.ets');
const removal = loadEts('entry/src/main/ets/core/ssh/HostRemoval.ets');
const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': model });
const onboarding = loadEts('entry/src/main/ets/core/workspace/Onboarding.ets', { './WorkbenchModels': model });
const handoff = loadEts('entry/src/main/ets/core/workspace/TerminalHandoff.ets', { './WorkbenchModels': model });
const hosts = loadEts('entry/src/main/ets/core/application/ApplicationHosts.ets', { '../ssh/HostProfile': profile, '../ssh/HostRemoval': removal,
  '../workspace/Onboarding': onboarding });
const records = loadEts('entry/src/main/ets/core/application/ApplicationManagement.ets', { '../workspace/WorkbenchModels': model,
  '../workspace/WorkbenchManagement': management, '../workspace/Onboarding': onboarding, '../workspace/TerminalHandoff': handoff });
const copy = value => JSON.parse(JSON.stringify(value));
function harness() {
  let state = model.emptyWorkbench(), fail = false, failVault = false, dirty = false, counter = 0;
  const events = [], credentials = [{ id: 'key', kind: 'privateKey' }, { id: 'password', kind: 'password' }];
  const context = { snapshot: () => copy(state), ready: () => true, commit: async (_, next) => {
    events.push('persist'); if (fail) throw Error('disk full'); state = copy(next);
  }, newId: () => 'host-' + ++counter, credentials: async () => credentials, hasFileEdits: () => dirty,
  savePassword: async (name, password, deviceOnly) => {
    events.push('vault-save'); assert.equal(password, 'typed-secret');
    if (failVault) throw Error('vault write failed');
    const credential = { id: 'inline-' + ++counter, name, kind: 'password', deviceOnly }; credentials.push(credential); return credential;
  },
  discardPassword: async id => { events.push('vault-discard'); credentials.splice(credentials.findIndex(c => c.id === id), 1); },
  updated: () => events.push('updated'), removed: async () => events.push('removed'), deleteSessions: async (ids, single) => events.push({ ids, single }) };
  return { service: new hosts.ApplicationHosts(context), records: new records.ApplicationManagement(context), state: () => copy(state), events,
    replace: value => { state = copy(value); }, fail: value => { fail = value; }, dirty: value => { dirty = value; },
    failVault: value => { failVault = value; }, credentials };
}
const draft = { name: 'aliyun', hostname: 'example.test', username: 'root', port: '22', authentication: 'privateKey' };
test('UI and tool connection saves share validation, credential references and persistence before effects', async () => {
  const h = harness(); const saved = await h.service.save(draft);
  assert.equal(saved.needsCredential, true); assert.equal(h.state().hosts[0].hostname, 'example.test');
  assert.deepEqual(h.events, ['persist', 'updated']);
  await assert.rejects(h.service.save({ ...draft, credentialId: 'password' }), /不匹配/);
  await assert.rejects(h.service.save({ ...draft, port: '70000' }), /端口/);
  assert.equal(h.state().hosts.length, 1);
  const bound = await h.service.save({ ...draft, credentialId: 'key' }, saved.host.id, saved.revision);
  assert.equal(bound.needsCredential, false); assert.equal(bound.host.credentialId, 'key');
  await assert.rejects(h.service.save({ ...draft, name: 'stale' }, saved.host.id, saved.revision), /其他位置/);
});
test('saving a typed password seals it before binding the connection; a failed bind keeps any previous password intact', async () => {
  const h = harness(); const passwordDraft = { ...draft, authentication: 'password', credentialId: 'password' };
  const original = await h.service.save(passwordDraft); h.events.length = 0;
  h.failVault(true);
  await assert.rejects(h.service.save(passwordDraft, original.host.id, original.revision, 'typed-secret'), /vault write failed/);
  assert.deepEqual(h.events, ['vault-save']); assert.equal(h.state().hosts[0].credentialId, 'password');
  h.failVault(false); h.fail(true); h.events.length = 0;
  await assert.rejects(h.service.save(passwordDraft, original.host.id, original.revision, 'typed-secret'), /disk full/);
  assert.deepEqual(h.events, ['vault-save', 'persist', 'vault-discard']);
  assert.deepEqual(h.credentials.map(c => c.id), ['key', 'password']);
  h.fail(false); h.events.length = 0;
  const saved = await h.service.save(passwordDraft, original.host.id, original.revision, 'typed-secret');
  assert.deepEqual(h.events, ['vault-save', 'persist', 'updated']);
  assert.equal(saved.needsCredential, false); assert.match(h.state().hosts[0].credentialId, /^inline-/);
  assert.doesNotMatch(JSON.stringify(h.state()), /typed-secret/);
  assert.ok(h.credentials.some(c => c.id === 'password'));
});

test('loopback presets keep explicit identity and device-only credentials through host edits and setup', async () => {
  const h = harness();
  const loopback = { ...draft, hostname: '127.0.0.1', port: '8022', username: 'ohos' };
  const ordinary = (await h.service.save(loopback)).host;
  assert.equal(ordinary.localEnvironment, undefined);
  const hishell = await h.service.save({ ...loopback, localEnvironment: 'hishell', credentialId: 'key' });
  assert.equal(hishell.host.localEnvironment, 'hishell');
  assert.equal(hishell.host.credentialId, undefined);
  assert.equal(hishell.needsCredential, false);
  assert.equal(h.credentials.find(c => c.id === 'key').deviceOnly, undefined, 'a selected shared key stays shared');
  await assert.rejects(h.service.save({ ...loopback, localEnvironment: 'hishell', username: 'root' }), /ohos/);
  await assert.rejects(h.service.save({ ...loopback, localEnvironment: 'hishell', hostname: 'example.test' }), /127\.0\.0\.1/);
  const fusion = await h.service.save({ ...loopback, localEnvironment: 'linux' });
  assert.equal(fusion.host.localEnvironment, 'linux');
  await assert.rejects(h.service.save({ ...loopback, localEnvironment: 'linux' }), /已使用此端口/);
  await assert.rejects(h.service.save({ ...loopback, localEnvironment: 'hishell' }, ordinary.id), /127\.0\.0\.1/);
  await assert.rejects(h.service.save({ ...loopback, hostname: 'example.test' }, hishell.host.id, hishell.revision), /127\.0\.0\.1/);
  const localSetup = await h.service.prepareSetup({ ...onboarding.emptySetup(), hostId: hishell.host.id });
  assert.equal(localSetup.host.localEnvironment, 'hishell');
  const project = model.bindProjectLocation(model.newProject('test'), localSetup.host, '/repo');
  await h.records.saveProject(project);
  assert.equal(model.newProjectTask(project, project.locations[0], localSetup.host, 'Local chat').hostId, hishell.host.id);
  await h.service.detachCredential('key');
  assert.equal(h.state().hosts.find(host => host.id === hishell.host.id).localEnvironment, 'hishell');
  const linux = await h.service.save({ ...loopback, port: '8023', username: 'dev', localEnvironment: 'linux',
    authentication: 'password' }, undefined, undefined, 'typed-secret');
  assert.equal(h.credentials.find(c => c.id === linux.host.credentialId).deviceOnly, true);
  await assert.rejects(h.service.save({ ...draft, authentication: 'password', credentialId: linux.host.credentialId }), /不匹配/);
  const setup = await h.service.prepareSetup({ ...onboarding.emptySetup(), hostId: linux.host.id });
  assert.equal(setup.host.localEnvironment, 'linux');
  assert.equal(setup.host.credentialId, linux.host.credentialId);
});

test('failed save/removal and dirty editor never disconnect or erase persisted data', async () => {
  const h = harness(); const saved = await h.service.save(draft); h.events.length = 0; h.fail(true);
  await assert.rejects(h.service.save({ ...draft, hostname: 'changed.test' }, saved.host.id, saved.revision), /disk full/);
  assert.deepEqual(h.events, ['persist']); assert.equal(h.state().hosts[0].hostname, 'example.test');
  h.events.length = 0; await assert.rejects(h.service.remove(saved.host.id, saved.revision), /disk full/);
  assert.deepEqual(h.events, ['persist']); assert.equal(h.state().hosts.length, 1);
  h.fail(false); h.dirty(true); h.events.length = 0;
  await assert.rejects(h.service.remove(saved.host.id), /未保存文件/); assert.deepEqual(h.events, []);
});
test('connection removal keeps unrelated hosts, global sessions and shared credentials', async () => {
  const h = harness(); const a = await h.service.save({ ...draft, credentialId: 'key' }); const b = await h.service.save({ ...draft, name: 'other' });
  const project = model.bindProjectLocation(model.newProject('project'), a.host, '/repo');
  const remote = model.newProjectTask(project, project.locations[0], a.host, 'remote'), global = model.newGlobalTask();
  h.replace({ ...h.state(), projects: [project], tasks: [remote, global] }); h.events.length = 0;
  assert.equal(h.service.impact(a.host.id).taskCount, 1);
  await h.service.remove(a.host.id, a.revision);
  assert.deepEqual(h.state().hosts.map(host => host.id), [b.host.id]); assert.deepEqual(h.state().tasks.map(task => task.id), [global.id]);
  assert.deepEqual(h.events, ['persist', 'removed']);
});
test('shared history rename conflicts preserve the user draft and project bindings are immutable', async () => {
  const h = harness(); const host = (await h.service.save(draft)).host;
  const project = model.bindProjectLocation(model.newProject('original'), host, '/repo');
  const task = model.newProjectTask(project, project.locations[0], host, 'original'); task.draft = 'unsent';
  h.replace({ ...h.state(), projects: [project], tasks: [task] });
  await h.records.rename('task', task.id, 'updated', 'original');
  await assert.rejects(h.records.rename('task', task.id, 'stale', 'original'), /其他位置/);
  assert.equal(h.state().tasks[0].draft, 'unsent');
  await assert.rejects(h.records.saveProject({ ...project, locations: [{ ...project.locations[0], directory: '/other' }] }), /新建项目/);
  await h.records.saveProject({ ...project, name: 'renamed' }); assert.equal(h.state().tasks[0].project, 'renamed');
});
