import { cloudflareHarness } from '../helpers/cloudflare-harness.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { models, harness, enabled } from '../helpers/network-proxy-harness.mjs';

const plugin = 'network-proxy';
const secretUrl = 'https://subscription.example/config?token=secret-token';
const secretContent = 'proxies: [{name: node-a, password: secret-password}]';
function serviceHarness(saved = {}, cloudflareSaved = {}) {
  const runtime = harness(saved), cloudflare = cloudflareHarness(cloudflareSaved);
  let namingDisk;
  const { SessionNamingPreferences } = loadEts('entry/src/main/ets/core/application/SessionNamingPreferences.ets', {
    '../storage/SettingsFile': { readSettingsFile: () => namingDisk, writeSettingsFile: (_path, value) => { namingDisk = value; } }
  });
  const { PluginService: service } = loadEts('entry/src/main/ets/core/application/PluginService.ets', {
    '../plugins/CuratedPluginRuntime': { CuratedPluginRuntime: { configure() {}, setHosts() {}, subscribe: () => () => {} } },
    '../plugins/CuratedPluginModels': { isCuratedPlugin: id => ['web-access','browser-use'].includes(id) },
    '../cloudflare/CloudflareRuntime': { CloudflareRuntime: cloudflare.runtime },
    './SessionNamingPreferences': { SessionNamingPreferences },
    '../network/NetworkProxyRuntime': { NetworkProxyRuntime: runtime.runtime }, '../network/NetworkProxyModels': models
  });
  service.initialize({ filesDir: '/private' });
  service.setHosts([{ id: 'ssh-1', name: 'Server', hostname: 'host', port: 22, username: 'me' },
    { id: 'removed-host', name: 'Deleted', removed: true }]);
  return { service, runtime, cloudflare };
}

test('plugin discovery and public reads never return subscription secrets or connect to SSH', async () => {
  const h = serviceHarness({ 'ssh-1': enabled({ subscriptionUrl: secretUrl, subscriptionContent: secretContent, revision: 4 }) });
  const list = await h.service.list();
  assert.deepEqual(Array.from(list[0].targets, value => value.targetId), ['local', 'ssh-1']);
  const state = await h.service.get(plugin, 'ssh-1');
  assert.equal(state.revision, '4');
  assert.equal(state.config.hasSubscriptionUrl, true); assert.equal(state.config.hasSubscriptionContent, true);
  assert.equal(state.status.state, 'idle'); assert.equal(h.runtime.remoteCalls.length, 0);
  assert.ok(!JSON.stringify([list, state]).includes('secret-'));
  assert.equal('subscriptionUrl' in state.config, false); assert.equal('subscriptionContent' in state.config, false);
});

test('partial changes preserve encrypted subscription secrets and return the committed revision', async () => {
  const h = serviceHarness({ local: enabled({ subscriptionUrl: secretUrl, subscriptionContent: secretContent, revision: 7 }) });
  const events = []; const off = h.service.subscribe(value => events.push(value));
  const result = await h.service.configure(plugin, 'local', { mode: 'global' }, '7');
  assert.equal(result.applied, true); assert.equal(result.snapshot.revision, '8'); assert.equal(result.snapshot.config.mode, 'global');
  assert.equal(h.runtime.disk.get('local').subscriptionUrl, secretUrl); assert.equal(h.runtime.disk.get('local').subscriptionContent, secretContent);
  assert.equal(events.at(-1).revision, '8'); assert.equal(events.at(-1).config.mode, 'global');
  assert.ok(!JSON.stringify([result, events]).includes('secret-'));
  const disabled = await h.service.setEnabled(plugin, 'local', false, '8');
  assert.equal(disabled.applied, true); assert.equal(disabled.snapshot.revision, '9');
  assert.equal(h.runtime.disk.get('local').subscriptionContent, secretContent); off();
});

test('concurrent mutations check revisions inside the target queue and only one may commit', async () => {
  const h = serviceHarness({ local: enabled({ revision: 2 }) });
  const [first, second] = await Promise.all([
    h.service.configure(plugin, 'local', { mode: 'global' }, '2'), h.service.setEnabled(plugin, 'local', false, '2')
  ]);
  assert.equal(first.applied, true); assert.equal(first.snapshot.revision, '3');
  assert.equal(second.applied, false); assert.equal(second.errorCode, 'REVISION_CONFLICT'); assert.equal(second.snapshot.revision, '3');
  assert.equal(h.runtime.disk.get('local').enabled, true); assert.equal(h.runtime.calls.length, 1);
});

test('revision tokens are canonical strings and never silently coerced', async () => {
  const h = serviceHarness({ local: enabled() });
  for (const revision of [0, '', '00', ' 0', '0.0', '1e0', '-1', '9007199254740992']) {
    const result = await h.service.configure(plugin, 'local', { mode: 'global' }, revision);
    assert.equal(result.applied, false, String(revision)); assert.equal(result.errorCode, 'INVALID_ARGUMENT');
  }
  assert.equal(h.runtime.calls.length, 0); assert.equal((await h.service.get(plugin, 'local')).revision, '0');
});

test('failed persistence and local model leases return applied false without advancing revisions', async () => {
  const h = serviceHarness({ local: enabled({ revision: 5 }) });
  const lease = await h.runtime.runtime.acquireLocal();
  const busy = await h.service.selectNode(plugin, 'local', 'node-b', '5');
  assert.equal(busy.applied, false); assert.equal(busy.errorCode, 'LOCAL_PROXY_BUSY'); assert.equal(busy.snapshot.revision, '5');
  lease.release(); h.runtime.writeError = true;
  const failed = await h.service.setEnabled(plugin, 'local', false, '5');
  assert.equal(failed.applied, false); assert.equal(failed.snapshot.revision, '5'); assert.equal(failed.snapshot.config.enabled, true);
  assert.equal(h.runtime.running, true);
});

test('different machine revisions remain independent and stale node selection cannot overwrite a newer update', async () => {
  const h = serviceHarness({ local: enabled({ revision: 1 }), 'ssh-1': enabled({ revision: 3, subscriptionUrl: secretUrl }) });
  const remote = await h.service.update(plugin, 'ssh-1', '3');
  assert.equal(remote.applied, true); assert.equal(remote.snapshot.revision, '4'); assert.equal((await h.service.get(plugin, 'local')).revision, '1');
  const stale = await h.service.selectNode(plugin, 'ssh-1', 'remote-node', '3');
  assert.equal(stale.applied, false); assert.equal(stale.errorCode, 'REVISION_CONFLICT');
  const invalid = await h.service.setEnabled(plugin, 'removed-host', true, '0');
  assert.equal(invalid.applied, false); assert.equal(invalid.errorCode, 'TARGET_NOT_FOUND');
});

test('public results and listener payloads are copies and cannot mutate runtime state', async () => {
  const h = serviceHarness({ local: enabled() });
  const off = h.service.subscribe(state => { state.config.enabled = false; state.status.nodes.splice(0); });
  const result = await h.service.configure(plugin, 'local', { mode: 'global' }, '0');
  assert.equal(result.snapshot.config.enabled, true); assert.equal(result.snapshot.status.nodes.length, 2);
  result.snapshot.status.nodes[0].name = 'tampered';
  assert.equal((await h.service.get(plugin, 'local')).status.nodes[0].name, 'node-a');off();
});

test('a public read model cannot be written back as a secret-clearing configuration', async () => {
  const h = serviceHarness({ local: enabled({ subscriptionUrl: secretUrl, subscriptionContent: secretContent }) });
  const state = await h.service.get(plugin, 'local');
  const result = await h.service.configure(plugin, 'local', state.config, '0');
  assert.equal(result.applied, false); assert.equal(result.errorCode, 'INVALID_ARGUMENT');
  assert.equal(h.runtime.disk.get('local').subscriptionContent, secretContent); assert.equal(h.runtime.calls.length, 0);
});

 test('session naming defaults on, changes are revision guarded and visible to subscribers',async()=>{
  const h=serviceHarness();const id='session-naming';const list=await h.service.list();assert.ok(list.some(p=>p.id===id));
  assert.equal((await h.service.get(id,'local')).config.enabled,true);const events=[];const off=h.service.subscribe(s=>events.push(s));
  const changed=await h.service.setEnabled(id,'local',false,'0');assert.equal(changed.applied,true);assert.equal(changed.snapshot.revision,'1');assert.equal(events.at(-1).pluginId,id);
  assert.equal((await h.service.setEnabled(id,'local',true,'0')).applied,false);assert.equal((await h.service.get(id,'local')).config.enabled,false);
  assert.equal((await h.service.configure(id,'local',{mode:'global'},'1')).applied,false);
  await assert.rejects(h.service.get(id,'ssh-1'),/统一设置/);assert.equal(h.runtime.remoteCalls.length,0);off();
 });

test('Cloudflare tools discover only SSH targets, expose no token halves, and mutate only the saved switch',async()=>{
 const config={enabled:true,hostname:'ssh.example.com',clientId:'private-id',clientSecret:'private-secret',revision:3};
 const h=serviceHarness({}, {'ssh-1':config}),id='cloudflare-tunnel',events=[];
 const listed=(await h.service.list()).find(p=>p.id===id);assert.deepEqual(Array.from(listed.targets,t=>t.targetId),['ssh-1']);
 const snapshot=await h.service.get(id,'ssh-1');assert.equal(snapshot.cloudflare.hasServiceToken,true);assert.equal(snapshot.revision,'3');
 assert.ok(!JSON.stringify(snapshot).includes('private-'));await assert.rejects(h.service.get(id,'local'));
 const off=h.service.subscribe(value=>events.push(value));
 for(const patch of [{mode:'rule'},{enabled:false,subscriptionUrl:'https://example.com'},{enabled:false,selectedNode:'a'}])
  assert.equal((await h.service.configure(id,'ssh-1',patch,'3')).applied,false);
 const disabled=await h.service.setEnabled(id,'ssh-1',false,'3');assert.equal(disabled.applied,true);assert.equal(disabled.snapshot.revision,'4');
 assert.equal(h.cloudflare.disk.get('ssh-1').clientSecret,'private-secret');assert.equal((await h.service.setEnabled(id,'ssh-1',true,'3')).applied,false);
 assert.equal((await h.service.test(id,'ssh-1','4')).applied,true);assert.equal(h.cloudflare.state.tests,1);
 assert.ok(!JSON.stringify([disabled,events]).includes('private-'));assert.equal(h.runtime.remoteCalls.length,0);off();
});
