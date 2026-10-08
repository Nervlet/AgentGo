import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const util = {
  // HarmonyOS TextEncoder.encodeInto('') returns undefined instead of an empty array.
  TextEncoder: class { encodeInto(s) { return s.length ? new TextEncoder().encode(s) : undefined; } },
  TextDecoder: class { static create(label, options) { const decoder = new TextDecoder(label, options); return { decodeToString: b => decoder.decode(b) }; } },
  Base64Helper: class { decodeSync(s) { return new Uint8Array(Buffer.from(s, 'base64')); } }
};
const models = loadEts('entry/src/main/ets/features/workspace/model/WorkspaceModels.ets');
const editing = loadEts('entry/src/main/ets/features/workspace/service/RemoteTextFileService.ets', { '@kit.ArkTS': { util } });
const { WorkspaceController: Controller } = loadEts('entry/src/main/ets/features/workspace/service/WorkspaceController.ets', { '../model/WorkspaceModels': models });
const host = { id: 'host', hostname: 'remote', username: 'user', port: 22 };
const reply = (text = 'old', revision = 'a'.repeat(64)) => ({ stdout: revision + '\n' + Buffer.from(text).toString('base64'), stderr: '', exitCode: 0 });
function transport(result = reply()) {
  const calls = [], channels = [];
  const service = new editing.RemoteTextFileService(host, '~/repo', listener => {
    const channel = { ready: Promise.resolve(), done: Promise.resolve(result),
      async openTextFile(h, root) { calls.push(['sftp', h.id, root]); listener({ phase: 'ready' }); },
      async send(frame) { calls.push(['send', frame]); }, async finishInput() { calls.push(['eof']); },
      open() { assert.fail('must not execute a shell command'); }, close() { calls.push(['close']); } };
    channels.push(channel); return channel;
  });
  return { service, calls, channels };
}

test('text service uses only the SFTP channel and UTF-8 byte framing, preserving literal newline/quote filenames', async () => {
  const h = transport(reply('\ufeff中文\r\nnext'));
  const name = "中文 '\n$(touch BAD).txt", result = await h.service.read(name);
  assert.equal(result.text, '中文\nnext'); assert.equal(result.size, Buffer.byteLength('\ufeff中文\r\nnext'));
  assert.deepEqual(h.calls, [['sftp', 'host', '~/repo'], ['send', '\n' + Buffer.byteLength(name) + '\n' + name], ['eof'], ['close']]);
  const save = transport(reply('new', 'b'.repeat(64))); await save.service.save(name, 'a'.repeat(64), 'new');
  assert.equal(save.calls[1][1], 'a'.repeat(64) + '\n' + Buffer.byteLength(name) + '\n' + name + 'new');
});

test('service rejects bad paths, versions and oversized drafts before connecting', async () => {
  const h = transport();
  for (const name of ['', '../a', '/a', 'a//b', 'a/./b', 'a\0b']) await assert.rejects(h.service.read(name));
  await assert.rejects(h.service.save('file', '', 'x')); await assert.rejects(h.service.save('file', 'invalid', 'x'));
  await assert.rejects(h.service.save('file', 'a'.repeat(64), '中'.repeat(22000)), /64 KiB/);
  assert.equal(h.channels.length, 0);
});

test('empty read frames and empty drafts do not depend on an empty encodeInto result', async () => {
  const h = transport(reply(''));
  const read = await h.service.read('file');
  assert.equal(read.text, ''); assert.equal(read.size, 0);
  assert.deepEqual(h.calls[1], ['send', '\n4\nfile']);
  const save = transport(reply('', 'b'.repeat(64)));
  await save.service.save('file', 'a'.repeat(64), '');
  assert.deepEqual(save.calls[1], ['send', 'a'.repeat(64) + '\n4\nfile']);
});

test('invalid, partial, binary and mismatched SFTP replies never turn into successful saves', async () => {
  for (const result of [{ stdout: '', exitCode: -1 }, { stdout: 'bad\nYQ==', exitCode: 0 },
    { stdout: 'a'.repeat(64) + '\n!!!', exitCode: 0 }, reply('\0'), reply('a'.repeat(65537)),
    { stdout: 'a'.repeat(64) + '\n' + Buffer.from([0xff]).toString('base64'), exitCode: 0 }]) {
    const h = transport(result); await assert.rejects(h.service.read('file')); assert.equal(h.calls.at(-1)[0], 'close');
  }
  await assert.rejects(transport(reply('external')).service.save('file', 'a'.repeat(64), 'mine'), /不同/);
});

test('separate SFTP authentication, cancellation and stale connection callbacks cannot affect a later operation', async () => {
  let finish, oldListener; let count = 0; const calls = [];
  const service = new editing.RemoteTextFileService(host, '/', listener => {
    const held = ++count === 1; if (held) oldListener = listener;
    const ready = held ? new Promise((resolve, reject) => { finish = reject; }) : Promise.resolve();
    return { ready, done: Promise.resolve(reply()), async openTextFile() { listener({ phase: held ? 'verify' : 'ready', requiresInteraction: held }); },
      async send() { calls.push('send'); }, async finishInput() {}, async trust() { calls.push('trust'); },
      authenticate(...args) { calls.push(args); }, selectCredential(...args) { calls.push(args); }, async useSaved() { calls.push('saved'); },
      close() { if (held) finish(Error('cancelled')); } };
  });
  const pending = service.read('file'); await Promise.resolve(); assert.equal(service.state.requiresInteraction, true);
  await service.trust(); service.authenticate('password', 'secret', ''); service.selectCredential('id', 'password'); await service.useSaved();
  await assert.rejects(service.read('other'), /仍在进行/); service.cancel(); await assert.rejects(pending, /取消/);
  const next = service.read('file'); oldListener({ phase: 'auth', requiresInteraction: true }); await next;
  assert.equal(service.state.phase, 'ready'); assert.equal(calls.filter(c => c === 'send').length, 1);
});

function controller(editor = {}, preference = undefined) {
  const service = {selectDirectory:()=>false, file: async path => ({ path, text: 'old', size: 3, binary: false, truncated: false }),
    list: async path => ({ path: '/repo' + (path ? '/' + path : ''), entries: [], more: false }), status: async () => ({ root: '/repo', branch: 'main', changes: [] }) };
  return new Controller(service, { cancel() {}, read: async () => ({ text: 'old', revision: 'a'.repeat(64), size: 3 }),
    save: async (_p, _r, text) => ({ text, revision: 'b'.repeat(64), size: text.length }), ...editor }, undefined, preference);
}
const acceptingPreference = () => ({ accepted: () => true, accept: () => {} });
const flush = async () => { for (let i = 0; i < 8; i++) await Promise.resolve(); };
async function opened(editor) { const c = controller(editor, acceptingPreference()); await c.openFile('file'); await c.beginEditing(); c.confirmStandardSave(); return c; }

test('save requires the one-time acknowledgement and remembers it through the preference store', async () => {
  let writes = 0, accepted = 0;
  const preference = { accepted: () => false, accept: () => { accepted++; } };
  const c = controller({ save: async (_p, _r, text) => { writes++; return { text, revision: 'r', size: text.length }; } }, preference);
  await c.openFile('file'); await c.beginEditing();
  assert.equal(c.view.edit.standardSaveAccepted, false);
  c.updateFileDraft('new'); await c.saveEditing(); assert.equal(writes, 0);
  c.confirmStandardSave(); assert.equal(accepted, 1); assert.equal(c.view.edit.standardSaveAccepted, true);
  await c.saveEditing(); assert.equal(writes, 1); assert.equal(c.hasFileEdits(), false);
  c.invalidateEditor(); assert.equal(c.view.edit.standardSaveAccepted, false);
  const remembered = controller({}, acceptingPreference()); await remembered.openFile('file'); await remembered.beginEditing();
  assert.equal(remembered.view.edit.standardSaveAccepted, true);
});

test('draft survives refresh, tab activation and disclosure; file replacement or reload requires explicit discard', async () => {
  const c = await opened(); c.updateFileDraft('mine'); c.refresh('tree'); c.activate('diff'); await Promise.resolve();
  assert.equal(c.view.edit.text, 'mine'); await c.openFile('other'); assert.equal(c.view.filePath, 'file'); assert.equal(c.view.edit.discardPending, true);
  c.keepEditing(); c.reloadEditor(); assert.equal(c.view.edit.text, 'mine'); c.keepEditing(); c.closeFile(); c.discardAndContinue();
  assert.equal(c.view.filePath, ''); assert.equal(c.view.edit.open, false);
  await c.openFile('file'); await c.beginEditing(); c.updateFileDraft('again'); await c.list('folder'); assert.equal(c.view.path, '');
  c.discardAndContinue(); await Promise.resolve(); assert.equal(c.view.path, 'folder'); assert.equal(c.view.filePath, '');
});

test('in-flight save pins the file but preserves newer typing and history when a late acknowledgement arrives', async () => {
  let done; const c = await opened({ save: (_p, _r, text) => new Promise(resolve => { done = () => resolve({ text, revision: 'new', size: text.length }); }) });
  c.updateFileDraft('first'); const saving = c.saveEditing(); c.updateFileDraft('later'); await c.openFile('other');
  assert.equal(c.view.filePath, 'file'); c.finishEditing(); assert.equal(c.view.edit.open, true); done(); await saving;
  assert.equal(c.view.edit.text, 'later'); assert.equal(c.view.edit.original, 'first'); assert.equal(c.view.file.text, 'first'); assert.match(c.view.edit.message, /后续/);
});

test('lost save acknowledgements reconcile the baseline automatically without replaying a write', async () => {
  let writes = 0, remote = 'old'; const c = await opened({ read: async () => ({ text: remote, revision: remote, size: remote.length }),
    save: async (_p, _r, text) => { writes++; remote = text; throw Error('connection lost'); } });
  c.updateFileDraft('mine'); await c.saveEditing(); assert.equal(c.view.edit.original, 'mine'); assert.equal(c.hasFileEdits(), false); assert.equal(writes, 1);
  assert.equal(c.view.edit.error, ''); assert.match(c.view.edit.message, /一致/);
  c.updateFileDraft('next'); remote = 'external'; const before = c.view.edit.revision;
  await c.checkEditedFile(); assert.equal(c.view.edit.text, 'next'); assert.equal(c.view.edit.revision, before);
  assert.equal(c.view.edit.conflict, true); assert.equal(c.view.edit.remoteText, 'external');
});

test('remote changes surface as a resolvable conflict with overwrite and discard recovery', async () => {
  let remote = 'old', revision = 'r1', writes = 0;
  const c = controller({ read: async () => ({ text: remote, revision, size: remote.length }),
    save: async (_p, expected, text) => {
      if (expected !== revision) throw Error('remote changed');
      writes++; remote = text; revision = 'r' + (writes + 1); return { text, revision, size: text.length };
    } }, acceptingPreference());
  await c.openFile('file'); await c.beginEditing();
  c.updateFileDraft('mine'); remote = 'external'; revision = 'r2';
  await c.saveEditing();
  assert.equal(writes, 0); assert.equal(c.view.edit.conflict, true); assert.equal(c.view.edit.remoteText, 'external');
  assert.equal(c.view.edit.text, 'mine'); assert.match(c.view.edit.error, /覆盖|比较/);
  await c.overwriteRemote();
  assert.equal(writes, 1); assert.equal(remote, 'mine'); assert.equal(c.view.edit.conflict, false); assert.equal(c.view.edit.original, 'mine');
  remote = 'external-2'; revision = 'r9';
  await c.checkEditedFile(); assert.equal(c.view.edit.conflict, true);
  c.discardConflict(); assert.equal(c.view.edit.discardPending, true);
  c.discardAndContinue(); await flush();
  assert.equal(c.view.edit.open, true); assert.equal(c.view.edit.conflict, false); assert.equal(c.view.edit.text, 'external-2'); assert.equal(c.view.edit.text, c.view.edit.original);
});

test('conflict diff marks changed lines with both line numbers', () => {
  const rows = models.lineDiff('a\nb\nc', 'a\nx\nc\nd');
  assert.deepEqual(Array.from(rows, r => r.kind + ':' + r.text), ['context:a', 'delete:b', 'add:x', 'context:c', 'add:d']);
  assert.deepEqual(Array.from(rows, r => r.oldLine + '/' + r.newLine), ['1/1', '2/', '/2', '3/3', '/4']);
  assert.deepEqual(Array.from(models.lineDiff('one\ntwo', 'one\ntwo'), r => r.kind), ['context', 'context']);
  const coarse = models.lineDiff(Array.from({ length: 700 }, (_, i) => 'r' + i).join('\n'), Array.from({ length: 700 }, (_, i) => 'd' + i).join('\n'));
  assert.equal(coarse.filter(r => r.kind === 'delete').length, 700);
  assert.equal(coarse.filter(r => r.kind === 'add').length, 700);
});

test('late TextArea callbacks and reads cannot reopen an editor or contaminate a new path or rebound host', async () => {
  let done; const pendingController = controller({ read: () => new Promise(resolve => { done = resolve; }) });
  await pendingController.openFile('file'); const reading = pendingController.beginEditing(); pendingController.closeFile();
  done({ text: 'late', revision: 'r', size: 4 }); await reading; assert.equal(pendingController.view.edit.open, false);
  const c = await opened(), old = c.view.edit.identity; c.finishEditing(); await c.openFile('other'); await c.beginEditing();
  c.updateFileDraft('old callback', old); assert.equal(c.view.edit.text, 'old'); c.updateFileDraft('mine');
  await assert.rejects(c.switchBranch('next', 'main', 'hash'), /未保存/); const identity = c.view.edit.identity;
  c.invalidateEditor(); c.updateFileDraft('late', identity); assert.equal(c.view.edit.text, 'mine');
  const replacement = controller(); replacement.inheritEditor(c); assert.equal(replacement.view.edit.text, 'mine'); assert.equal(replacement.view.edit.blocked, true);
});

test('system back dismisses discard confirmation first, and edit capacity refusal leaves preview intact', async () => {
  const c = await opened(); c.updateFileDraft('mine'); assert.equal(c.back('tree'), true); assert.equal(c.view.edit.discardPending, true);
  assert.equal(c.back('tree'), true); assert.equal(c.view.edit.discardPending, false); assert.equal(c.view.edit.text, 'mine');
  c.finishEditing(); c.discardAndContinue(); await c.openFile('file'); c.canEdit = () => false; await c.beginEditing();
  assert.equal(c.view.edit.open, false); assert.equal(c.view.filePath, 'file'); assert.match(c.view.edit.error, /8/);
});

test('runtime retains eight editing workspaces through eviction/pause and cancels each independent SFTP channel', async () => {
  let saves = 0, cancellations = 0;
  class Connection { close() {} }
  class Service { async file(path) { return { path, text: 'old', size: 3, binary: false, truncated: false }; } }
  class Editor { state = { requiresInteraction: false }; cancel() { cancellations++; } async read() { return { text: 'old', revision: 'r', size: 3 }; } async save() { saves++; } }
  const { WorkspaceRuntime: R } = loadEts('entry/src/main/ets/features/workspace/service/WorkspaceRuntime.ets', {
    '../../../core/ssh/SshCommandSession': { SshCommandSession: Connection }, '../../../core/ssh/SshExecChannel': { SshExecChannel: class {} },
    '../../../core/ssh/SshCore': { nativeSshDataTransport: () => ({}) }, '../../../core/ssh/KnownHostsStore': { KnownHostsStore: class {} },
    '../../../core/credentials/CredentialRuntime': { CredentialRuntime: { configure() {}, connections() { return {}; } } },
    './LocalWorkspaceFiles':{LocalWorkspaceFiles:class {}},'./LinuxWorkspaceConnection':{LinuxWorkspaceConnection:class {}},'../../../core/files/LocalFilesRuntime':{LocalFilesRuntime:{}},
  './WorkspaceService': { WorkspaceService: Service }, './RemoteTextFileService': { RemoteTextFileService: Editor },
    './WorkspaceController': { WorkspaceController: Controller }, './DeviceDownloadFiles': { DeviceDownloadFiles: class {} },
    './RemoteEditorPreferences': { RemoteEditorPreferences: class { accepted() { return false; } accept() {} } },
    './RemoteFileDownload': { RemoteFileDownload: class { cancel() {} dispose() {} snapshot() { return { busy: false }; } } }
  });
  const h = { ...host, authentication: 'password' }, handles = [];
  for (let i = 0; i < 8; i++) {
    const value = R.open({}, h, 'w' + i, '/repo' + i); handles.push(value); await value.controller.openFile('file'); await value.controller.beginEditing(); value.controller.updateFileDraft('draft ' + i);
  }
  const extra = R.open({}, h, 'extra', '/extra'); await extra.controller.openFile('file'); await extra.controller.beginEditing(); assert.match(extra.controller.view.edit.error, /8/);
  R.pause(); assert.ok(cancellations >= 9); assert.equal(R.hasFileEdits(h.id), true);
  for (let i = 0; i < 8; i++) { assert.equal(R.open({}, h, 'w' + i, '/repo' + i), handles[i]); assert.equal(handles[i].controller.view.edit.text, 'draft ' + i); }
  handles[0].editor.state.requiresInteraction = true; assert.equal(R.back(h, 'w0', '/repo0', 'tree'), true); assert.equal(handles[0].controller.view.edit.text, 'draft 0');
  const changed = R.open({}, { ...h, hostname: 'new' }, 'w0', '/repo0'); assert.equal(changed.controller.view.edit.text, 'draft 0');
  await changed.controller.saveEditing(); assert.equal(saves, 0); assert.equal(changed.controller.view.edit.blocked, true); R.dispose();
});
