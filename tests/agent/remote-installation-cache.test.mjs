import assert from 'node:assert/strict';
import test from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const path = '/private/app/agent-installations-v1.json';
const host = { id: 'profile-1', name: 'Mac mini', hostname: 'Mac-Mini.local', port: 22,
  username: 'hanbing', authentication: 'privateKey', credentialId: 'key-1' };
const normalize = value => JSON.parse(JSON.stringify(value));
class Encoder { encodeInto(text) { return new Uint8Array(Buffer.from(text, 'utf8')); } }
function harness(initial, options = {}) {
  const files = new Map(); const handles = new Map(); const calls = [];
  if (initial !== undefined) files.set(path, Buffer.from(initial));
  let nextFd = 10; let failure = options.failure; let readCount = 0;
  const fail = operation => { if (failure === operation) throw Error(operation + ' failed'); };
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync(name) { fail('access'); return files.has(name); },
    statSync(name) { fail('stat'); return { size: options.reportedSize ?? files.get(name).length }; },
    readTextSync(name) { readCount++; fail('read'); return files.get(name).toString(); },
    openSync(name, mode) {
      calls.push('open'); fail('open'); assert.equal(mode, 7); files.set(name, Buffer.alloc(0));
      const fd = nextFd++; handles.set(fd, name); return {fd};
    },
    writeSync(fd, bytes) {
      calls.push('write'); fail('write');
      if (failure === 'zero-write') return 0;
      if (failure === 'invalid-write') return bytes.byteLength + 1;
      const chunk = Buffer.from(bytes).subarray(0, options.chunkSize ?? bytes.byteLength);
      const name = handles.get(fd); assert.ok(name); files.set(name, Buffer.concat([files.get(name), chunk]));
      return chunk.length;
    },
    fsyncSync(fd) { calls.push('fsync'); assert.ok(handles.has(fd)); fail('fsync'); },
    closeSync(fd) { calls.push('close'); fail('close'); handles.delete(fd); },
    renameSync(from, to) {
      calls.push('rename'); fail('rename'); assert.ok(files.has(from));
      files.set(to, files.get(from)); files.delete(from);
    },
    unlinkSync(name) { calls.push('unlink'); fail('unlink'); files.delete(name); }
  };
  const { RemoteInstallationCache, remoteInstallationKey } = loadEts(
    'entry/src/main/ets/core/agent/RemoteInstallationCache.ets', {
      '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: Encoder } }
    }, { Date, Math });
  const create = () => new RemoteInstallationCache({filesDir:'/private/app'});
  const record = (connection = host, patch = {}) => ({ key: remoteInstallationKey(connection), home: '/Users/hanbing',
    platform: 'darwin-arm64', version: '0.1.1', sha256: 'a'.repeat(64), verifiedAt: 1000, ...patch });
  return { cache: create(), create, key: remoteInstallationKey, record, files, handles, calls,
    fail: value => {failure = value;}, reads: () => readCount,
    saved: () => JSON.parse(files.get(path).toString()) };
}

test('HiShell has a distinct update identity and always rechecks the system Node', () => {
  const h = harness();
  const local = { ...host, hostname: '127.0.0.1', username: 'ohos', localEnvironment: 'hishell' };
  assert.notEqual(h.key(local), h.key({ ...local, localEnvironment: undefined }));
  assert.equal(h.key(local), h.key({ ...local, port: 8022, credentialId: undefined }));
  h.cache.put(local, h.record(local, { platform: 'openharmony-arm64' }));
  assert.equal(h.cache.get(local), undefined);
});

test('installation identity normalizes host aliases and excludes profile/project labels', () => {
  const h = harness();
  const alias = {...host, id:'profile-2', name:'Another project', hostname:'  MAC-MINI.LOCAL  ', projectId:'other', directory:'/other'};
  assert.equal(h.key(host), h.key(alias));
  h.cache.put(host, h.record());
  assert.deepEqual(normalize(h.cache.get(alias)), h.record());
  assert.deepEqual(h.saved(), [h.record()]);
  assert.deepEqual(normalize(h.create().get(alias)), h.record());
});

test('verified Linux ARM64 installations survive cache persistence and reload', () => {
  const h = harness();
  const record = h.record(host, {home:'/home/test', platform:'linux-arm64'});
  h.cache.put(host, record);
  assert.deepEqual(h.saved(), [record]);
  assert.deepEqual(normalize(h.create().get(host)), record);
});

test('port, SSH user, authentication method and credential identity remain isolated', () => {
  const h = harness(); h.cache.put(host, h.record());
  for (const patch of [{hostname:'other.local'}, {port:2222}, {username:'root'}, {authentication:'password'},
    {credentialId:'key-2'}, {credentialId:undefined}]) {
    const other = {...host, ...patch}; assert.notEqual(h.key(other), h.key(host));
    assert.equal(h.cache.get(other), undefined);
    h.cache.remove(other); assert.ok(h.cache.get(host));
  }
});

test('records are copied on get/put and unknown secret or command fields are not persisted', () => {
  const h = harness(); const record = {...h.record(), password:'secret-sentinel', command:'arbitrary-command'};
  h.cache.put(host, record); record.home = '/changed';
  const first = h.cache.get(host); first.home = '/changed-again';
  assert.equal(h.cache.get(host).home, '/Users/hanbing');
  const serialized = h.files.get(path).toString();
  assert.equal(serialized.includes('secret-sentinel'), false);
  assert.equal(serialized.includes('arbitrary-command'), false);
  assert.deepEqual(Object.keys(h.saved()[0]).sort(), ['key','home','platform','version','sha256','verifiedAt'].sort());
});

test('invalid or foreign records cannot replace a verified installation', () => {
  const h = harness(); h.cache.put(host, h.record());
  const changes = [{home:'relative'}, {home:'/bad\npath'}, {home:'/bad\u0085path'}, {home:'/'+'a'.repeat(4096)},
    {platform:'linux-riscv64'}, {version:'../other'}, {version:'; echo x'}, {version:''},
    {sha256:'A'.repeat(64)}, {sha256:'a'.repeat(63)}, {verifiedAt:-1}, {verifiedAt:1.2}, {verifiedAt:Infinity},
    {key:h.key({...host,username:'root'})}];
  for (const patch of changes) { h.cache.put(host, h.record(host, patch)); assert.deepEqual(normalize(h.cache.get(host)), h.record()); }
  h.cache.put(host, null); assert.deepEqual(normalize(h.cache.get(host)), h.record());
});

test('unavailable or malformed host identities are never cached', () => {
  const h = harness();
  for (const patch of [{removed:true}, {hostname:'ssh://host'}, {hostname:'host name'}, {hostname:''},
    {port:0}, {port:65536}, {username:'bad user'}, {username:''}, {authentication:'other'}, {credentialId:'bad\nkey'}]) {
    const other = {...host, ...patch}; h.cache.put(other, h.record(other)); assert.equal(h.cache.get(other), undefined);
  }
  assert.equal(h.files.has(path), false);
  assert.doesNotThrow(() => h.cache.get(null)); assert.doesNotThrow(() => h.cache.remove(null));
});

test('broken JSON, non-arrays, invalid records and duplicate identities fall back to an empty cache', () => {
  const seed = harness(); const record = seed.record();
  const payloads = ['{broken', '{}', 'null', JSON.stringify([null]), JSON.stringify([record, record]),
    JSON.stringify([{...record, sha256:'bad'}]), JSON.stringify([{...record,key:'not-json'}]),
    JSON.stringify([{...record,key:JSON.stringify(['MAC-MINI.LOCAL',22,'hanbing','privateKey','key-1'])}])];
  for (const payload of payloads) {
    const h = harness(payload); assert.equal(h.cache.get(host), undefined);
    assert.equal(h.files.get(path).toString(), payload);
    assert.doesNotThrow(() => h.cache.put(host, h.record())); assert.ok(h.create().get(host));
  }
});

test('oversized files and record lists are ignored before they become active', () => {
  const seed = harness(); const record = seed.record();
  const h = harness(JSON.stringify([record]), {reportedSize:256*1024+1});
  assert.equal(h.cache.get(host), undefined); assert.equal(h.reads(), 0);
  const tooMany = harness(JSON.stringify(Array.from({length:257}, (_,i) =>
    seed.record({...host,hostname:'host-'+i}, {verifiedAt:i}))));
  assert.equal(tooMany.cache.get(host), undefined);
  const tooMuchText = harness(' '.repeat(256*1024+1), {reportedSize:1});
  assert.equal(tooMuchText.cache.get(host), undefined);
});

test('load size is measured in UTF-8 bytes, not just string characters', () => {
  const seed = harness();
  const text = JSON.stringify(Array.from({length:100}, (_,i) => seed.record({...host,hostname:'host-'+i}, {home:'/'+'界'.repeat(1000)})));
  assert.ok(text.length < 256*1024); assert.ok(Buffer.byteLength(text) > 256*1024);
  const h = harness(text, {reportedSize:1}); assert.equal(h.cache.get({...host,hostname:'host-0'}), undefined);
});

test('read/access/stat errors do not block connection paths or retry the same bad file repeatedly', () => {
  const seed = harness(); const initial = JSON.stringify([seed.record()]);
  for (const operation of ['access','stat','read']) {
    const h = harness(initial, {failure:operation}); assert.doesNotThrow(() => h.cache.get(host));
    assert.equal(h.cache.get(host), undefined); assert.ok(h.reads() <= 1);
    h.fail(undefined); h.cache.put(host, h.record()); assert.ok(h.cache.get(host));
  }
});

test('atomic writes handle partial writes, fsync and close before replacing the old file', () => {
  const h = harness(undefined, {chunkSize:31}); h.cache.put(host, h.record());
  assert.deepEqual(h.saved(), [h.record()]); assert.ok(h.calls.filter(call => call === 'write').length > 1);
  assert.ok(h.calls.indexOf('fsync') < h.calls.indexOf('close'));
  assert.ok(h.calls.indexOf('close') < h.calls.indexOf('rename'));
  assert.equal(h.files.size, 1); assert.equal(h.handles.size, 0);
});

test('atomic open/write/fsync/close/rename failures preserve the previous complete file', () => {
  const seed = harness(); const original = JSON.stringify([seed.record()]);
  for (const operation of ['open','write','zero-write','invalid-write','fsync','close','rename']) {
    const h = harness(original); h.fail(operation);
    assert.doesNotThrow(() => h.cache.put(host, h.record(host, {version:'0.1.2',verifiedAt:2000})));
    assert.equal(h.files.get(path).toString(), original, operation);
    assert.equal([...h.files.keys()].some(name => name.includes('.tmp-')), false, operation);
    if (operation !== 'close') assert.equal(h.handles.size, 0, operation);
    h.fail(undefined); assert.equal(h.create().get(host).version, '0.1.1');
    h.cache.put(host, h.record(host, {version:'0.1.2',verifiedAt:2000}));
    assert.equal(h.create().get(host).version, '0.1.2');
  }
});

test('remove clears one identity, persists it, and invalidates memory despite a failed disk write', () => {
  const h = harness(); const other = {...host,username:'other'};
  h.cache.put(host, h.record()); h.cache.put(other, h.record(other));
  h.fail('rename'); assert.doesNotThrow(() => h.cache.remove(host));
  assert.equal(h.cache.get(host), undefined); assert.ok(h.cache.get(other));
  h.fail(undefined); h.cache.put(other, h.record(other, {verifiedAt:2000}));
  assert.equal(h.create().get(host), undefined); assert.ok(h.create().get(other));
});

test('record capacity evicts the oldest verification while updates keep only one identity', () => {
  const h = harness();
  for (let i=0;i<257;i++) {const next={...host,hostname:'host-'+i}; h.cache.put(next,h.record(next,{verifiedAt:i}));}
  assert.equal(h.saved().length, 256);
  assert.equal(h.cache.get({...host,hostname:'host-0'}), undefined);
  const newest = {...host,hostname:'host-256'};
  h.cache.put(newest,h.record(newest,{verifiedAt:1000,version:'0.1.2'}));
  assert.equal(h.saved().length, 256); assert.equal(h.cache.get(newest).version,'0.1.2');
});

test('byte capacity evicts old records and never writes beyond 256 KiB', () => {
  const h = harness();
  for (let i=0;i<100;i++) {
    const next = {...host,hostname:'host-'+i}; h.cache.put(next,h.record(next,{home:'/'+'界'.repeat(3500),verifiedAt:i}));
    assert.ok(h.files.get(path).length <= 256*1024);
  }
  assert.ok(h.saved().length < 100); assert.equal(h.cache.get({...host,hostname:'host-0'}), undefined);
  assert.ok(h.cache.get({...host,hostname:'host-99'}));
});
