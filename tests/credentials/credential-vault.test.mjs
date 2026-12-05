import { zh } from '../helpers/localization.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
const credentialModel = loadEts('entry/src/main/ets/core/credentials/Credential.ets');
const { CredentialReadInterruptedError } = credentialModel;
const { CredentialVault } = loadEts('entry/src/main/ets/core/credentials/CredentialVault.ets', { './Credential': credentialModel });
function harness() {
  let records = [], time = 1000, authCalls = 0, failWrite = false, approve = async () => {};
  const key = randomBytes(32);
  const storage = { async read() { return structuredClone(records); }, async write(value) {
    if (failWrite) throw Error('disk full'); records = structuredClone(value);
  } };
  const cipher = {
    async seal(id, value) {
      const nonce = randomBytes(12), cipher = createCipheriv('aes-256-gcm', key, nonce); cipher.setAAD(Buffer.from(id));
      const ciphertext = Buffer.concat([cipher.update(value, 'utf8'), cipher.final(), cipher.getAuthTag()]);
      return { nonce: nonce.toString('base64'), ciphertext: ciphertext.toString('base64') };
    },
    async open(record) {
      const bytes = Buffer.from(record.ciphertext, 'base64'), decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(record.nonce, 'base64'));
      decipher.setAAD(Buffer.from(record.info.id)); decipher.setAuthTag(bytes.subarray(-16));
      return Buffer.concat([decipher.update(bytes.subarray(0, -16)), decipher.final()]).toString('utf8');
    }
  };
  const access = { async authenticate() { authCalls++; await approve(); } };
  return { vault: new CredentialVault(storage, cipher, access, () => time), cipher, storage, records: () => records,
    time: value => { time = value; }, authCalls: () => authCalls, approve: value => { approve = value; }, failWrite: value => { failWrite = value; } };
}
const info = (id = 'credential-test', kind = 'password') => ({ id, kind, name: 'Test', publicKey: '', fingerprint: '', algorithm: '', encryptedKey: false, createdAt: 1000 });
const value = { kind: 'password', secret: 'sensitive-password', passphrase: '' };
const { ConnectionCredentials } = loadEts('entry/src/main/ets/core/credentials/ConnectionCredentials.ets');

test('foreground SSH and Chat use saved credentials without authentication or unlocking management', async () => {
  const h = harness();
  for (const kind of ['password', 'privateKey', 'apiKey']) {
    await h.vault.save(info('credential-' + kind, kind), { kind, secret: 'fixture-' + kind, passphrase: '' });
  }
  h.vault.lock(); h.time(900000);
  h.approve(async () => { throw Error('management authentication required'); });
  const provider = new ConnectionCredentials(h.vault);
  const secrets = await Promise.all(['password', 'privateKey', 'apiKey'].map(kind => provider.read('credential-' + kind, kind, true)));
  assert.deepEqual(secrets.map(s => s.secret), ['fixture-password', 'fixture-privateKey', 'fixture-apiKey']);
  assert.equal(h.authCalls(), 1); assert.equal(h.vault.isUnlocked(), false);
  await assert.rejects(h.vault.read('credential-password', 'password', false), /锁定/);
  await assert.rejects(h.vault.rename('credential-password', 'changed'), /authentication required/);
  await assert.rejects(h.vault.remove('credential-password'), /authentication required/);
  await assert.rejects(h.vault.save(info(), value), /authentication required/);
  assert.equal(JSON.stringify(h.records()).includes('fixture-password'), false);
});

test('returning to the App resumes direct use, while background and stale reads release no secret', async () => {
  const h = harness(); await h.vault.save(info(), value); h.vault.lock();
  h.vault.foreground(false); h.time(1000000);
  await assert.rejects(h.vault.readForConnection(info().id, 'password'), error =>
    error instanceof CredentialReadInterruptedError && error.code === 'BACKGROUND' && /返回 App/.test(error.message));
  h.vault.foreground(true);
  assert.equal((await h.vault.readForConnection(info().id, 'password')).secret, value.secret);
  const open = h.cipher.open; let release, entered;
  const waiting = new Promise(resolve => { entered = resolve; });
  h.cipher.open = async record => { entered(); await new Promise(resolve => { release = resolve; }); return open(record); };
  const reading = h.vault.readForConnection(info().id, 'password'); await waiting;
  h.vault.foreground(false); h.vault.foreground(true); release();
  await assert.rejects(reading, error => error instanceof CredentialReadInterruptedError && error.code === 'INTERRUPTED');
  h.cipher.open = open;
  assert.equal((await h.vault.readForConnection(info().id, 'password')).secret, value.secret);
  assert.equal(h.vault.isUnlocked(), false);
  assert.equal(h.authCalls(), 1);
});

test('connection reads validate purpose, deletion and ciphertext and never reuse cached plaintext', async () => {
  const h = harness(); await h.vault.save(info(), value); h.vault.lock();
  await assert.rejects(h.vault.readForConnection(info().id, 'pluginToken'), /类型/);
  await assert.rejects(h.vault.readForConnection(info().id, 'privateKey'), /不匹配/);
  const first = await h.vault.readForConnection(info().id, 'password'); first.secret = '';
  assert.equal((await h.vault.readForConnection(info().id, 'password')).secret, value.secret);
  const bytes = Buffer.from(h.records()[0].ciphertext, 'base64'); bytes[0] ^= 1;
  h.records()[0].ciphertext = bytes.toString('base64');
  await assert.rejects(h.vault.readForConnection(info().id, 'password'));
  h.records().length = 0; await assert.rejects(h.vault.readForConnection(info().id, 'password'), /删除/);
  assert.equal(h.authCalls(), 1);
});
test('only authenticated ciphertext persists; metadata is readable while locked and credentials are not', async () => {
  const h = harness(); await h.vault.save(info(), value);
  assert.equal(h.authCalls(), 1); assert.ok(!JSON.stringify(h.records()).includes(value.secret));
  assert.equal((await h.vault.read(info().id, 'password', false)).secret, value.secret);
  h.vault.lock(); assert.equal((await h.vault.list()).length, 1);
  await assert.rejects(h.vault.read(info().id, 'password', false), /锁定/);
  await assert.rejects(h.vault.read(info().id, 'privateKey', true), /不匹配/);
});
test('concurrent unlocks share one prompt, cancellation stays locked, explicit locking invalidates in-flight approval', async () => {
  const h = harness(); let resolve; h.approve(() => new Promise(r => { resolve = r; }));
  const first = h.vault.unlock(), second = h.vault.unlock(); assert.equal(h.authCalls(), 1);
  h.vault.lock(); resolve(); await assert.rejects(first, /取消/); await assert.rejects(second, /取消/);
  assert.equal(h.vault.isUnlocked(), false);
  h.approve(async () => { throw Error('cancelled'); }); await assert.rejects(h.vault.unlock());
  assert.equal(h.vault.isUnlocked(), false);
});
test('lease expires in five minutes and background grace cannot revive an expired unlock', async () => {
  const h = harness(); await h.vault.unlock(); h.time(301001); assert.equal(h.vault.isUnlocked(), false);
  await h.vault.unlock(); h.vault.foreground(false); h.time(331002); assert.equal(h.vault.isUnlocked(), false);
  h.vault.foreground(true); assert.equal(h.vault.isUnlocked(), false);
  await h.vault.unlock(); h.vault.foreground(false); h.time(332000); h.vault.foreground(true); assert.equal(h.vault.isUnlocked(), true);
});
test('tampered ciphertext and swapping record ids fail authentication', async () => {
  const h = harness(); await h.vault.save(info(), value);
  h.records()[0].info.id = 'credential-swapped'; await assert.rejects(h.vault.read('credential-swapped', 'password', false));
  h.records()[0].info.id = info().id;
  const b = Buffer.from(h.records()[0].ciphertext, 'base64'); b[0] ^= 1; h.records()[0].ciphertext = b.toString('base64');
  await assert.rejects(h.vault.read(info().id, 'password', false));
});
test('concurrent updates do not lose records; failed writes preserve previous disk data and explicit retry succeeds', async () => {
  const h = harness(); await Promise.all(Array.from({ length: 8 }, (_, i) => h.vault.save(info('credential-' + i), value)));
  assert.equal(h.records().length, 8);
  h.failWrite(true); await assert.rejects(h.vault.rename('credential-0', 'changed'));
  assert.equal(h.records().find(r => r.info.id === 'credential-0').info.name, 'Test'); h.failWrite(false);
  await h.vault.rename('credential-0', 'changed'); assert.equal(h.records().find(r => r.info.id === 'credential-0').info.name, 'changed');
  await h.vault.remove('credential-0'); await assert.rejects(h.vault.read('credential-0', 'password', false), /删除/);
});


test('SSH and Agent credential reads share one system unlock and receive independent secret values', async () => {
  const h = harness(); await h.vault.save(info(), value); h.vault.lock();
  let resolve; h.approve(() => new Promise(done => { resolve = done; }));
  const ssh = h.vault.read(info().id, 'password', true);
  const agent = h.vault.read(info().id, 'password', true);
  assert.equal(h.authCalls(), 2); resolve();
  const [sshValue, agentValue] = await Promise.all([ssh, agent]);
  assert.equal(sshValue.secret, value.secret); assert.equal(agentValue.secret, value.secret);
  sshValue.secret = ''; assert.equal(agentValue.secret, value.secret);
  await h.vault.read(info().id, 'password', true); assert.equal(h.authCalls(), 2);
});
test('cancelling the shared unlock rejects both connection reads without exposing a secret', async () => {
  const h = harness(); await h.vault.save(info(), value); h.vault.lock();
  let reject; h.approve(() => new Promise((_done, fail) => { reject = fail; }));
  const ssh = h.vault.read(info().id, 'password', true);
  const agent = h.vault.read(info().id, 'password', true);
  assert.equal(h.authCalls(), 2); reject(Error('cancelled'));
  await assert.rejects(ssh, /cancelled/); await assert.rejects(agent, /cancelled/);
  assert.equal(h.vault.isUnlocked(), false); assert.equal(h.authCalls(), 2);
});


test('a late decrypt result or native failure during background is an interruption, never a bad credential', async () => {
  for (const decryptFails of [false, true]) {
    const h = harness(); await h.vault.save(info(), value); h.vault.lock();
    const open = h.cipher.open; let release, entered;
    const waiting = new Promise(resolve => { entered = resolve; });
    h.cipher.open = async record => {
      entered(); await new Promise(resolve => { release = resolve; });
      if (decryptFails) throw Error('native lifecycle interrupted');
      return open(record);
    };
    const provider = new ConnectionCredentials(h.vault);
    const reading = provider.read(info().id, 'password', true); await waiting;
    h.vault.foreground(false); release();
    await assert.rejects(reading, error => error instanceof CredentialReadInterruptedError && error.code === 'BACKGROUND');
    h.vault.foreground(true); h.cipher.open = open;
    assert.equal((await provider.read(info().id, 'password', true)).secret, value.secret);
    assert.equal(h.vault.isUnlocked(), false); assert.equal(h.authCalls(), 1);
  }
});

test('a ciphertext read invalidated by background never starts decryption after returning', async () => {
  const h = harness(); await h.vault.save(info(), value); h.vault.lock();
  const read = h.storage.read; let release, entered, decryptCalls = 0;
  const waiting = new Promise(resolve => { entered = resolve; });
  h.storage.read = async () => { entered(); await new Promise(resolve => { release = resolve; }); return read(); };
  h.cipher.open = async () => { decryptCalls++; throw Error('unexpected decrypt'); };
  const reading = h.vault.readForConnection(info().id, 'password'); await waiting;
  h.vault.foreground(false); h.vault.foreground(true); release();
  await assert.rejects(reading, error => error instanceof CredentialReadInterruptedError && error.code === 'INTERRUPTED');
  assert.equal(decryptCalls, 0); assert.equal(h.vault.isUnlocked(), false);
});

test('foreground reported before configure is retained without unlocking credential management', async () => {
  let storageReads = 0, authentications = 0, decryptions = 0;
  const { CredentialRuntime } = loadEts('entry/src/main/ets/core/credentials/CredentialRuntime.ets', {
    '@kit.ArkTS': { util: { generateRandomUUID: () => 'unused' } },
    './CredentialVault': { CredentialVault },
    './DeviceCredentialStorage': { DeviceCredentialStorage: class {
      async read() { storageReads++; return []; }
      async write() {}
    } },
    './HuksCredentialCipher': { HuksCredentialCipher: class {
      async open() { decryptions++; throw Error('unexpected decrypt'); }
      async seal() { throw Error('unexpected write'); }
    } },
    './DeviceVaultAccess': { DeviceVaultAccess: class { async authenticate() { authentications++; } } },
    './ConnectionCredentials': { ConnectionCredentials }
  });
  CredentialRuntime.foreground(false); CredentialRuntime.configure({});
  await assert.rejects(CredentialRuntime.connections().read(info().id, 'password', true), error =>
    error instanceof CredentialReadInterruptedError && error.code === 'BACKGROUND');
  assert.equal(storageReads, 0); assert.equal(authentications, 0); assert.equal(decryptions, 0);
  CredentialRuntime.foreground(true);
  await assert.rejects(CredentialRuntime.connections().read(info().id, 'password', true), /删除/);
  assert.equal(storageReads, 1); assert.equal(CredentialRuntime.vault().isUnlocked(), false);
  assert.equal(authentications, 0); assert.equal(decryptions, 0);
});

test('system granted background execution permits connection use but never unlocks management, and expiry invalidates guards',async()=>{const h=harness();await h.vault.save(info(),value);h.vault.lock();h.vault.setBackgroundExecution(true);const guard=h.vault.connectionGuard();h.vault.foreground(false);guard();assert.equal((await h.vault.readForConnection(info().id,'password')).secret,value.secret);await assert.rejects(h.vault.read(info().id,'password',false),{message:zh('settings_core_credential_store_is_locked_unlock_to_continue_17')});h.vault.setBackgroundExecution(false);assert.throws(guard,/返回 App|取消/);await assert.rejects(h.vault.readForConnection(info().id,'password'),/返回 App/);});

test('synchronized credentials are re-encrypted by the receiving device and remain protected from orphan cleanup',async()=>{
 const a=harness(),b=harness();await a.vault.save(info('agent-key-shared','apiKey'),{kind:'apiKey',secret:'fixture-shared-key',passphrase:''});
 await a.vault.protectForSync(['agent-key-shared'],()=>{});assert.equal((await a.vault.list(['apiKey']))[0].syncProtected,true);
 const sharedInfo=credentialModel.syncCredentialInfo((await a.vault.list(['apiKey']))[0]);
 assert.equal('syncProtected' in sharedInfo,false);
 a.vault.lock();const secret=await a.vault.readForSync(sharedInfo.id,'apiKey',()=>{});
 await assert.rejects(b.vault.applySynced(sharedInfo.id,sharedInfo,secret,'',()=>{throw Error('SYNC_CANCELLED');}),/SYNC_CANCELLED/);
 await b.vault.authorizeSync();assert.equal(b.vault.isUnlocked(),false);
 assert.equal(await b.vault.applySynced(sharedInfo.id,sharedInfo,secret,'',()=>{}),true);
 assert.equal((await b.vault.readForSync(sharedInfo.id,'apiKey',()=>{})).secret,'fixture-shared-key');
 assert.notEqual(a.records()[0].ciphertext,b.records()[0].ciphertext);
 assert.ok(!JSON.stringify(b.records()).includes('fixture-shared-key'));
 assert.equal((await b.vault.list(['apiKey']))[0].syncProtected,true);
 const expected=JSON.stringify({info:sharedInfo,secret});
 await b.vault.save({...sharedInfo,name:'Locally changed'},{kind:'apiKey',secret:'fixture-local-key',passphrase:''});
 assert.equal(await b.vault.applySynced(sharedInfo.id,sharedInfo,secret,expected,()=>{}),false);
 assert.equal((await b.vault.read(sharedInfo.id,'apiKey',false)).secret,'fixture-local-key');
});

test('device-only credentials allow local connections but never export or accept cloud replacements', async () => {
  const h = harness(), local = { ...info(), deviceOnly: true };
  await h.vault.save(local, value);
  await h.vault.save({ ...info(), name: 'Renamed' }, value);
  assert.equal((await h.vault.list())[0].deviceOnly, true, 'editing metadata cannot clear scope');
  h.vault.lock(); await h.vault.authorizeSync();
  const guard = () => {};
  await assert.rejects(h.vault.readForConnection(local.id, 'password'), /仅可用于本机/);
  assert.equal((await h.vault.readForConnection(local.id, 'password', true)).secret, value.secret);
  await assert.rejects(h.vault.readForSync(local.id, 'password', guard), /SYNC_INVALID/);
  await h.vault.protectForSync([local.id], guard);
  assert.equal((await h.vault.list())[0].syncProtected, undefined);
  assert.equal(await h.vault.applySynced(local.id, undefined, undefined, '', guard), false);
  assert.equal(await h.vault.applySynced(local.id, info(), value, '', guard), false);
  assert.equal((await h.vault.list())[0].name, 'Renamed');
});

test('malformed cloud credential values cannot replace a saved credential',async()=>{
 const h=harness();await h.vault.save(info(),value);
 const expected=JSON.stringify({info:credentialModel.syncCredentialInfo(info()),secret:value});
 for(const malformed of [{...value,secret:123},{...value,passphrase:12}]){
  await assert.rejects(h.vault.applySynced(info().id,info(),malformed,expected,()=>{}),/SYNC_INVALID/);
  assert.equal((await h.vault.read(info().id,'password',false)).secret,value.secret);
 }
});


test('sync authorization does not unlock management and foreground sync survives the management timeout',async()=>{
 const h=harness();await h.vault.save(info(),value);h.vault.lock();
 await h.vault.authorizeSync();assert.equal(h.vault.isUnlocked(),false);const authentications=h.authCalls();
 h.time(900000);h.vault.foreground(false);h.time(1000000);h.vault.foreground(true);
 const guard=()=>{};
 assert.equal((await h.vault.readForSync(info().id,'password',guard)).secret,value.secret);
 await h.vault.protectForSync([info().id],guard);
 assert.equal(h.authCalls(),authentications);assert.equal(h.vault.isUnlocked(),false);
 await assert.rejects(h.vault.read(info().id,'password',false),{message:zh('settings_core_credential_store_is_locked_unlock_to_continue_17')});
 h.approve(async()=>{throw Error('management authentication required');});
 for(const operation of [()=>h.vault.rename(info().id,'Rename'),()=>h.vault.remove(info().id),()=>h.vault.save(info(),value)])
  await assert.rejects(operation(),/management authentication required/);
 await assert.rejects(h.vault.readForSync(info().id,'pluginToken',guard),/SYNC_INVALID/);
});

test('revoked sync authorization or a foreground roundtrip discards an in-flight plaintext read',async()=>{
 for(const interruption of ['revoke','background']){
  const h=harness();await h.vault.save(info(),value);h.vault.lock();h.vault.setBackgroundExecution(true);
  let allowed=true,release,entered;const waiting=new Promise(resolve=>{entered=resolve;}),open=h.cipher.open;
  h.cipher.open=async record=>{entered();await new Promise(resolve=>{release=resolve;});return open(record);};
  const guard=()=>{if(!allowed)throw Error('SYNC_CANCELLED');};
  const reading=h.vault.readForSync(info().id,'password',guard);await waiting;
  if(interruption==='revoke')allowed=false;else {h.vault.foreground(false);h.vault.foreground(true);}
  release();await assert.rejects(reading,/SYNC_CANCELLED/);assert.equal(h.vault.isUnlocked(),false);
 }
});

test('sensitive imports recheck authorization after encryption before replacing local data',async()=>{
 const h=harness();let allowed=true;const seal=h.cipher.seal;
 h.cipher.seal=async(...args)=>{const encrypted=await seal(...args);allowed=false;return encrypted;};
 await assert.rejects(h.vault.applySynced(info().id,info(),value,'',()=>{if(!allowed)throw Error('SYNC_CANCELLED');}),/SYNC_CANCELLED/);
 assert.equal(h.records().length,0);assert.equal(h.vault.isUnlocked(),false);assert.equal(h.authCalls(),0);
 h.vault.foreground(false);h.vault.setBackgroundExecution(true);
 await assert.rejects(h.vault.readForSync(info().id,'password',()=>{}),/SYNC_CANCELLED/);
 await assert.rejects(h.vault.authorizeSync(),/SYNC_CANCELLED/);
 assert.equal(h.authCalls(),0);
});
