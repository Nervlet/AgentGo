import { loadEts } from '../helpers/ets-loader.mjs';
import { execFileSync } from 'node:child_process';
import { randomUUID, generateKeyPairSync, createPrivateKey, privateDecrypt, publicEncrypt } from 'node:crypto';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import test from 'node:test';

function fixture(mode, size = 0, uri = '') {
  const result = { name:'', body:'' };
  const context = { filesDir:'/app', resourceManager: { getRawFileContentSync(name) {
    assert.equal(name, 'agentgo-hishell.mjs');
    return readFileSync(new URL('../../entry/src/main/resources/rawfile/'+name, import.meta.url));
  } } };
  const files = new Map(), secrets = [], calls = [];
  const fileIo = {
    OpenMode: { WRITE_ONLY: 1 }, async open() { return { fd:1 }; },
    statSync: () => ({ size }), async fsync() {}, async close() {},
    accessSync:path => files.has(path), unlinkSync:path => files.delete(path),
    async write(_, bytes) { result.body = Buffer.from(bytes).toString(); return bytes.byteLength; }
  };
  const picker = { DocumentViewPicker: class {
    async save({newFileNames}) { result.name = newFileNames[0]; return [uri || 'file://docs/storage/Users/currentUser/Download/'+result.name]; }
  } };
  const util = {
    generateRandomUUID: () => randomUUID(), TextDecoder: { create: () => ({ decodeToString: b => Buffer.from(b).toString() }) },
    Base64Helper:class {
      encodeToStringSync(bytes) {return Buffer.from(bytes).toString('base64');}
      decodeSync(str) {return Buffer.from(str, 'base64');}
    },
    TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } }
  };
  const cryptoFramework = {
    CryptoMode:{DECRYPT_MODE:1},
    createAsyKeyGenerator() {return {
      async generateKeyPair() {
        const {publicKey, privateKey} = generateKeyPairSync('rsa',{modulusLength:2048});
        return {pubKey:{getEncoded:()=>({data:publicKey.export({format:'der',type:'spki'})})},
          priKey:{getEncoded:()=>({data:privateKey.export({format:'der',type:'pkcs8'})})}};
      },
      async convertKey(_, {data}) {return {priKey:createPrivateKey({key:data,format:'der',type:'pkcs8'})};}
    };},
    createCipher() {let key; return {async init(_, k){key=k;},
      async doFinal({data}){return {data:privateDecrypt({key,oaepHash:'sha256'},data)};}};}
  };
  const native = {
    createHiShell(...args){calls.push(args);return 1;},
    pollData(){ return {phase:'error',message:'[AGENTGO_NATIVE:workspace_native_hishell_offline]'}; }, close(){}
  };
  const { HiShellLink } = loadEts('entry/src/main/ets/core/ssh/HiShellLink.ets', {
    'libssh_core.so': {default:native}, '@kit.CryptoArchitectureKit': {cryptoFramework},
    '../storage/SettingsFile': {readSettingsFile:path=>files.get(path),writeSettingsFile:(path,v)=>files.set(path,v)},
    '../credentials/HuksCredentialCipher': {HuksCredentialCipher:class {
      async seal(id,v) {secrets.push({id,v});return {nonce:'sealed',ciphertext:String(secrets.length-1)};}
      async open(record) {const val=secrets[record.ciphertext]; assert.equal(record.info.id,val.id);return val.v;}
    }},
    '@kit.BasicServicesKit': { deviceInfo: { deviceType: '2in1' } },
    '@kit.CoreFileKit': { picker, fileIo }, '@kit.ArkTS': { util }, '../../shared/model/RuntimeEnvironment': { REMOTE_ENVIRONMENT: mode }
  });
  HiShellLink.configure(context);
  return { result, save: (reuse = false) => HiShellLink.exportScript(context, reuse), link:HiShellLink, files, calls, native };
}

test('Dev and stable export separate, executable scripts with public identifiers only', () => Promise.all(
  ['dev','stable'].map(async mode => {
    const { result, save } = fixture(mode);
    assert.ok(await save());
    assert.equal(result.name, mode === 'dev' ? 'AgentGo-Dev-HiShell.sh' : 'AgentGo-HiShell.sh');
    assert.ok(result.body.includes(mode === 'dev' ? 'port:49187' : 'port:49188'));
    const state = script => script.match(/state:"([^"]+)"/)[1];
    const prefix = mode === 'dev' ? '.agentgo-dev-hishell.' : '.agentgo-hishell.';
    assert.ok(state(result.body).startsWith('/data/storage/el2/base/files/' + prefix));
    assert.match(state(result.body), /[0-9a-f-]{36}\.json$/);
    assert.doesNotMatch(result.body, /[a-f0-9]{32}|authorized_keys|sshd/);
    execFileSync('/bin/sh', ['-n'], { input: result.body });
    if (process.platform === 'darwin') execFileSync('/bin/zsh', ['-fn'], { input: result.body });
    const inner = result.body.split("<<'AGENTGO_HISHELL'\n")[1].split('\nAGENTGO_HISHELL\n')[0];
    execFileSync(process.execPath, ['--check','--input-type=module'], { input: inner });
    const prior = result.body;
    await save();
    assert.notEqual(result.body, prior);
    assert.notEqual(state(result.body), state(prior));
  })
));

test('export does not overwrite an existing script', async () => {
  const { result, save } = fixture('dev', 100);
  await assert.rejects(save());
  assert.equal(result.body, '');
});

test('only an authenticated service promotes a pending export, then restart uses the saved link', async () => {
  const { save, result, link, calls, native, files } = fixture('dev');
  await save();
  assert.equal(await link.check(),'waiting');
  assert.equal(link.paired(),false);
  const key='a'.repeat(64);
  const pub=Buffer.from(result.body.match(/publicKey:"([^"]+)"/)[1],'base64');
  const envelope=publicEncrypt({key:pub,format:'der',type:'spki',oaepHash:'sha256'},Buffer.from(key)).toString('base64');
  const closed = {phase:'closed',exitCode:0};
  native.pollData=()=>calls.at(-1)[2]==='pair' ? {...closed, stdoutBase64:Buffer.from(envelope).toString('base64')} : closed;
  assert.deepEqual(await Promise.all([link.check(),link.check()]),['running','running']);
  assert.deepEqual(calls.map(c=>c[2]),['pair','pair','control']);
  assert.equal(link.paired(),true);assert.equal(link.pending(),false);
  assert.equal(Array.from(files.values()).join('').includes(key),false);
  await link.open('terminal','~',0);
  assert.deepEqual(calls.at(-1),[49187,key,'terminal','~',0]);
  const originalState = result.body.match(/state:"([^"]+)"/)[1];
  await save(true);
  assert.ok(result.body.includes(originalState));
  await save();
  assert.ok(result.body.includes(originalState));
  native.pollData=()=>({...closed,stdoutBase64:'YQ=='});
  await assert.rejects(link.check());
  await link.cancelExport();
  await link.open('terminal','~',0);
  assert.equal(calls.at(-1)[1],key);
});

test('start command quotes the actual picker path and rejects unsupported locations', async () => {
  const picked=fixture('dev',0,'file://docs/storage/Users/currentUser/Download/A%20%27%24x%3B.sh');
  await picked.save();
  assert.equal(execFileSync('/bin/sh',['-c',picked.link.command().replace('sh ','printf %s ')]).toString(),process.env.HOME+"/Download/A '$x;.sh");
  const other=fixture('dev',0,'file://docs/storage/Users/currentUser/../x.sh');
  await other.save();
  assert.equal(other.link.command(),'');
});

test('a lost confirmation reply can be retried without re-pairing or losing the old link', async () => {
  const { save, result, link, calls, native } = fixture('dev');
  await save();
  const key = 'f'.repeat(64);
  const pub = Buffer.from(result.body.match(/publicKey:"([^"]+)"/)[1], 'base64');
  const encrypted = publicEncrypt({ key: pub, type: 'spki', format: 'der', oaepHash: 'sha256' }, Buffer.from(key));
  const closed = { phase: 'closed', exitCode: 0 };
  native.pollData = () => calls.at(-1)[2] === 'pair'
    ? { ...closed, stdoutBase64: Buffer.from(encrypted.toString('base64')).toString('base64') }
    : { phase: 'error', message: 'lost' };
  await assert.rejects(link.check());
  assert.equal(link.pending(), true);
  assert.equal(link.paired(), false);
  native.pollData = () => closed;
  assert.equal(await link.check(), 'running');
  assert.deepEqual(calls.map(c => c[2]), ['pair', 'control', 'control']);
  assert.equal(calls.at(-1)[1], key);
  assert.equal(link.pending(), false);
  assert.equal(link.paired(), true);
  assert.match(link.command(), /AgentGo-Dev-HiShell.sh/);
});

test('cancelling a pending export never initiates pairing', async () => {
  const { save, link, calls } = fixture('dev');
  await save();
  await link.cancelExport();
  assert.equal(link.pending(), false);
  assert.equal(calls.length, 0);
});

test('replacement launcher needs an existing pairing and exports no credentials or new invitation', async () => {
  const { save, result, link, files } = fixture('dev');
  assert.equal(await save(true), false);
  const path = '/app/hishell-link.json';
  const active = { info: { id: 'agentgo.hishell.v1' }, nonce: 'saved-nonce', ciphertext: 'saved-ciphertext' };
  files.set(path, JSON.stringify(active));
  assert.equal(link.command(), '');
  assert.equal(await save(true), true);
  assert.equal(link.pending(), false);
  assert.match(result.body, /id:"",publicKey:""/);
  assert.ok(result.body.includes('.agentgo-dev-hishell.json'));
  assert.doesNotMatch(result.body, /saved-nonce|saved-ciphertext/);
  assert.deepEqual(JSON.parse(files.get(path)), { ...active, uri: link.scriptUri() });
  assert.match(link.command(), /AgentGo-Dev-HiShell.sh/);
});
