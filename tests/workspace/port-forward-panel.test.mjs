import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
const domain = loadEts('entry/src/main/ets/core/forwarding/PortForwarding.ets');
const model = loadEts('entry/src/main/ets/features/workspace/model/PortForwardPanelState.ets', {
  '../../../core/forwarding/PortForwarding': domain
}, { Observed: value => value });
const { PortForwardPanelState, draftForwardRule, forwardBrowserUrl, forwardEndpoint } = model;
const rule = { id: 'a', hostId: 'one', name: 'Dev', direction: 'local', listenPort: 8080, targetHost: 'localhost', targetPort: 3000, bindAddress: '127.0.0.1' };
test('each SSH host keeps its own unsaved form through tool, project and width changes', () => {
  const drafts = new PortForwardPanelState(); drafts.begin('one', 'a'); drafts.update('one', { targetPort: '3000' });
  drafts.begin('two', 'b'); drafts.update('two', { direction: 'remote', targetPort: '8000', listenPort: '9000' });
  drafts.begin('one', 'replacement'); assert.equal(drafts.get('one').id, 'a');
  assert.equal(drafts.get('one').targetPort, '3000'); assert.equal(drafts.get('two').direction, 'remote');
  assert.equal(drafts.dirty('one'), true); drafts.discard('one'); assert.equal(drafts.get('one'), undefined);
  assert.equal(drafts.get('two').targetPort, '8000');
});
test('quick forward defaults to matching ports and loopback, advanced expansion alone is not an edit', () => {
  const drafts = new PortForwardPanelState(); drafts.begin('one', 'a'); drafts.update('one', { advanced: true });
  assert.equal(drafts.dirty('one'), false); drafts.update('one', { targetPort: '3000' });
  const saved = draftForwardRule(drafts.get('one')); assert.equal(saved.listenPort, 3000); assert.equal(saved.targetPort, 3000);
  assert.equal(saved.name, '端口 3000'); assert.equal(saved.bindAddress, '127.0.0.1');
  drafts.update('one', { targetPort: '0' }); assert.throws(() => draftForwardRule(drafts.get('one')), /端口/);
});
test('editing preserves non-default targets and only phone listeners get a local browser URL', () => {
  const drafts = new PortForwardPanelState(); drafts.begin('one', 'a', rule); assert.equal(drafts.dirty('one'), false);
  assert.equal(draftForwardRule(drafts.get('one')).listenPort, 8080);
  assert.equal(forwardBrowserUrl(rule), 'http://127.0.0.1:8080');
  assert.equal(forwardBrowserUrl({ ...rule, direction: 'remote' }), '');
  assert.equal(forwardEndpoint('::1', 3000), '[::1]:3000');
});

const code = compileArkUIController(readFileSync(new URL('../../entry/src/main/ets/features/workspace/components/PortForwardingPane.ets', import.meta.url), 'utf8'), 'PortForwardingPane');
function harness() {
  let dialog, saved, starts = 0, stops = 0, detached = false;
  const manager = { list: () => [], subscribe: () => () => { detached = true; },
    save: rule => { saved = rule; }, start: async () => { starts++; }, stop: () => { stops++; }, connection: () => undefined };
  const exports = {};
  runEts(code, { exports, require: name => {
    if (name === '@kit.ArkTS') return { util: { generateRandomUUID: () => 'new-rule' } };
    if (name === '@kit.BasicServicesKit') return { pasteboard: {} };
    if (name.endsWith('/PortForwardRuntime')) return { PortForwardRuntime: { manager: () => manager } };
    if (name.endsWith('/PortForwarding')) return domain;
    if (name.endsWith('/PortForwardPanelState')) return model;
    if (name.endsWith('/ComponentMetrics')) return loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets');
    throw Error(name);
  } });
  const page = new exports.PortForwardingPane(); page.host = { id: 'one', name: 'Server' }; page.drafts = new PortForwardPanelState();
  page.actions = { saveForward: async (rule, revision) => manager.save(rule, revision), startForward: id => manager.start(id),
    stopForward: id => manager.stop(id), removeForward: (id, revision) => manager.remove(id, revision) };
  page.getUIContext = () => ({ showAlertDialog: value => { dialog = value; } }); page.aboutToAppear();
  return { page, manager, dialog: () => dialog, saved: () => saved, starts: () => starts, stops: () => stops, detached: () => detached };
}
test('failed persistence leaves the draft and never starts forwarding; new rules start only after saving', async () => {
  const h = harness(); h.page.edit(); h.page.change({ targetPort: '3000' });
  const save = h.manager.save; h.manager.save = () => { throw Error('disk full'); }; await h.page.save();
  assert.equal(h.page.draft().targetPort, '3000'); assert.equal(h.page.error, 'disk full'); assert.equal(h.starts(), 0);
  h.manager.save = save; await h.page.save(); assert.equal(h.page.draft(), undefined); assert.equal(h.saved().hostId, 'one'); assert.equal(h.starts(), 1);
});
test('explicit cancel guards dirty input; switching hosts or unmounting does not stop a tunnel or discard drafts', () => {
  const h = harness(); h.page.edit(); h.page.change({ targetPort: '3000' }); h.page.cancelEdit();
  h.dialog().primaryButton.action(); assert.equal(h.page.draft().targetPort, '3000');
  h.page.host = { id: 'two', name: 'Other' }; h.page.hostChanged(); assert.equal(h.page.draft(), undefined);
  h.page.aboutToDisappear(); assert.equal(h.detached(), true); assert.equal(h.stops(), 0);
  h.page.host = { id: 'one', name: 'Server' }; h.page.hostChanged(); assert.equal(h.page.draft().targetPort, '3000');
  h.page.cancelEdit(); h.dialog().secondaryButton.action(); assert.equal(h.page.draft(), undefined);
});

test('a newly started forward opens delayed SSH verification and stays attached across same-host refreshes', async () => {
  const h = harness(); let phase = 'connecting';
  h.manager.connection = () => ({});
  h.manager.list = () => [{ rule, state: { phase, requiresInteraction: phase === 'verify' } }];
  await h.page.start('a'); h.page.refresh(); assert.equal(h.page.authId, 'a');
  h.page.host = { id: 'one', name: 'Renamed' }; h.page.hostChanged(); assert.equal(h.page.authId, 'a');
  phase = 'verify'; h.page.refresh(); assert.equal(h.page.authView().state.requiresInteraction, true);
  phase = 'ready'; h.page.refresh(); assert.equal(h.page.authId, '');
});
test('system back returns from the editor or auth surface before closing the ports tool', () => {
  const h = harness(); let returned = 0; h.page.onReturnChat = () => returned++;
  h.page.edit(); h.page.back(); assert.equal(h.page.draft(), undefined); assert.equal(returned, 0);
  h.page.authId = 'a'; h.page.back(); assert.equal(h.page.authId, ''); assert.equal(returned, 0);
  h.page.back(); assert.equal(returned, 1);
});
