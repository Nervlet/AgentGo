import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
class Decoder { constructor(label='utf-8',options) {this.inner=new TextDecoder(label,options);} static create(...args){return new Decoder(...args);} decodeToString(bytes=new Uint8Array(0),options){return this.inner.decode(bytes,options);} }
class Encoder {encodeInto(text){return text.length ? new TextEncoder().encode(text) : undefined;}}
const util={TextDecoder:Decoder,TextEncoder:Encoder,Base64Helper:class {decodeSync(text){return new Uint8Array(Buffer.from(text,'base64'));}}};
const credentialApi=loadEts('entry/src/main/ets/core/credentials/Credential.ets');
const host={id:'h',hostname:' example.test ',port:22,username:'user',authentication:'password',credentialId:''};
const flush=async()=>{for(let i=0;i<12;i++)await Promise.resolve();};
function harness(options={}) {
  let interval,id=1,time=1000,snapshot={phase:'connecting',message:'',fingerprint:'SHA256:test',keyType:'Ed25519',stdoutBase64:'',stderrBase64:'',exitCode:-1,bytesTransferred:0};
  const timers=new Map(), calls={created:[],trusted:[],auth:[],writes:[],eof:0,closed:0,reads:0,polls:0};
  const states=[],output=[];
  const transport={
    createHiShell: options.direct,
    createExec(...args){calls.created.push(['exec',...args]);return 1;},createUpload(...args){calls.created.push(['upload',...args]);return 1;},
    createDownload(...args){calls.created.push(['download',...args]);return 1;},
    createTextFile(...args){calls.created.push(['edit',...args]);return 1;},
    pollData(){calls.polls++;return snapshot;},trust(...args){calls.trusted.push(args);return options.trust ? options.trust(...args) : true;},
    authenticate(...args){calls.auth.push(args);return options.authenticate ? options.authenticate(...args) : true;},
    writeBytes(_id,buffer){if(options.write)return options.write(buffer,calls);calls.writes.push(Buffer.from(buffer));return true;},
    finishInput(){calls.eof++;return true;},close(){calls.closed++;return true;}
  };
  const store={get:options.get || (async()=> 'SHA256:test'),put:options.put || (async()=>{})};
  const credentials={async read(...args){calls.reads++;return options.read?await options.read(...args):{kind:'password',secret:'saved',passphrase:''};}};
  const {SshExecChannel}=loadEts('entry/src/main/ets/core/ssh/SshExecChannel.ets',{'@kit.ArkTS':{util},'../credentials/Credential':credentialApi},
    {Uint8Array,ArrayBuffer,Date:class extends Date{static now(){return time;}},setInterval(fn){interval=fn;return 1;},clearInterval(){interval=undefined;},setTimeout(fn,ms){const key=id++;timers.set(key,{fn,ms});return key;},clearTimeout(key){timers.delete(key);}});
  const channel=new SshExecChannel(transport,store,credentials,state=>states.push(state),text=>output.push(text),options.binary);
  return {channel,calls,states,output,async tick(value){snapshot={...snapshot,stdoutBase64:'',stderrBase64:'',...value};interval?.();await flush();},async advance(ms){time+=ms;const pending=[...timers.values()];timers.clear();pending.forEach(t=>t.fn());await flush();}};
}
const b64=text=>Buffer.from(text).toString('base64');
test('HiShell uses only direct channels for exec and file operations, including existing profiles with SSH keys', async () => {
  const profile = { ...host, hostname: '127.0.0.1', localEnvironment: 'hishell', authentication:'privateKey', credentialId:'old-key' };
  for (const mode of ['exec', 'upload', 'download', 'edit']) {
    const opened = [];
    const h = harness({direct:async (...args) => { opened.push(args); return 5; }, binary: mode==='download' ? async()=>{} : undefined,
      get:async()=>assert.fail('no SSH fingerprint lookup')});
    if (mode === 'edit') await h.channel.openTextFile(profile, '/repo');
    else if (mode === 'download') await h.channel.openDownload(profile, '/repo');
    else if (mode === 'upload') await h.channel.open(profile, '', '/repo', 7);
    else await h.channel.open(profile, '/repo');
    assert.deepEqual(opened, [[mode, '/repo', mode === 'upload' ? 7 : 0]]);
    assert.deepEqual(h.calls.created, []); assert.equal(h.calls.reads, 0);
    await h.tick({phase:'closed', exitCode:0});
    assert.equal((await h.channel.done).exitCode, 0);
  }
  const h = harness();
  await h.channel.open(profile, 'echo hello');
  await assert.rejects(h.channel.ready);
  assert.deepEqual(h.calls.created, []);
  const loopback = harness({direct:async()=>assert.fail('ordinary loopback is SSH')});
  await loopback.channel.open({...profile,localEnvironment:undefined}, 'pwd');
  assert.deepEqual(loopback.calls.created, [['exec','127.0.0.1',22,'pwd']]);
  loopback.channel.close();
});

test('text editing selects the SFTP mode and retains normal trust, input framing and completion checks',async()=>{
 const h=harness();await h.channel.openTextFile(host,'~/repo');assert.deepEqual(h.calls.created,[['edit','example.test',22,'~/repo']]);
 await h.tick({phase:'verify'});assert.equal(h.calls.trusted.length,1);await h.tick({phase:'ready'});
 await h.channel.send('\n4\nfile');await h.channel.finishInput();assert.equal(h.calls.eof,1);
 const response='a'.repeat(64)+'\nb2xk';await h.tick({phase:'closed',exitCode:0,stdoutBase64:b64(response)});
 assert.equal((await h.channel.done).stdout,response);assert.equal(h.calls.closed,1);
});
test('empty writes stay no-ops instead of depending on an empty encodeInto result',async()=>{
 const h=harness();await h.channel.openTextFile(host,'~/repo');await h.tick({phase:'ready'});
 await h.channel.send('');assert.deepEqual(h.calls.writes,[]);await h.channel.send('data');assert.equal(h.calls.writes.length,1);
});
test('download streams raw bytes without text capture, and waits for the sink before completing',async()=>{
 let release;const blocks=[],h=harness({binary:async bytes=>{blocks.push(Buffer.from(bytes));await new Promise(r=>release=r);}});
 await h.channel.openDownload(host,'/空 格\n$(literal).bin');assert.equal(h.calls.created[0][0],'download');assert.deepEqual(h.calls.created[0],['download','example.test',22,'/空 格\n$(literal).bin']);
 const bytes=Buffer.from([0,255,128,240,159,10]);await h.tick({phase:'closed',exitCode:0,totalBytes:bytes.length,stdoutBase64:b64(bytes)});
 let completed=false;h.channel.done.then(()=>completed=true);await flush();assert.equal(completed,false);assert.equal(h.calls.closed,0);
 const polls=h.calls.polls;await h.tick({phase:'closed',exitCode:0});assert.equal(h.calls.polls,polls);
 release();await h.channel.drainOutput();const result=await h.channel.done;
 assert.deepEqual(Buffer.concat(blocks),bytes);assert.equal(result.stdout,'');assert.deepEqual(h.output,[]);assert.equal(h.channel.totalBytes,bytes.length);assert.equal(h.calls.closed,1);
});
test('download sink failures close only their own channel and cannot report success',async()=>{
 const h=harness({binary:async()=>{throw Error('ENOSPC');}});await h.channel.openDownload(host,'/full.bin');
 await h.tick({phase:'closed',exitCode:0,totalBytes:1,stdoutBase64:b64([255])});await assert.rejects(h.channel.done,/本地文件写入失败/);await h.channel.drainOutput();assert.equal(h.calls.closed,1);
});
test('cancelled binary channels drain an outstanding write without publishing a late completion',async()=>{
 let release;const h=harness({binary:()=>new Promise(r=>release=r)});await h.channel.openDownload(host,'/file');
 await h.tick({phase:'ready',totalBytes:10,stdoutBase64:b64('pending')});h.channel.close();await assert.rejects(h.channel.done,/断开/);
 const phases=h.states.length;release();await h.channel.drainOutput();assert.equal(h.states.length,phases);assert.equal(h.calls.closed,1);
});
test('short exec can close before a ready poll; EOF becomes a no-op and nonzero status survives',async()=>{
  const h=harness();await h.channel.open(host,'printf hello');await h.tick({phase:'closed',stdoutBase64:b64('tail'),stderrBase64:b64('failure'),exitCode:7});
  await h.channel.ready;await h.channel.finishInput();const result=await h.channel.done;
  assert.equal(result.stdout,'tail');assert.equal(result.stderr,'failure');assert.equal(result.exitCode,7);assert.equal(h.calls.eof,0);assert.equal(h.calls.closed,1);
});
test('UTF-8 split across final snapshots is decoded without losing output or merging stderr',async()=>{
  const h=harness();await h.channel.open(host,'bridge');const bytes=Buffer.from('你好');
  await h.tick({phase:'ready',stdoutBase64:bytes.subarray(0,2).toString('base64'),stderrBase64:b64('diagnostic')});
  await h.tick({phase:'closed',stdoutBase64:bytes.subarray(2).toString('base64'),exitCode:0});
  const result=await h.channel.done;assert.equal(result.stdout,'你好');assert.equal(h.output.join(''),'你好');assert.equal(result.stderr,'diagnostic');
});
test('concurrent open and cancellation during host-trust lookup cannot create leaked sessions',async()=>{
  let resolve;const h=harness({get:()=>new Promise(r=>{resolve=r;})});const opening=h.channel.open(host,'first');
  await assert.rejects(h.channel.open(host,'second'),/重复/);h.channel.close();resolve('SHA256:test');await opening;
  await assert.rejects(h.channel.ready,/断开/);assert.equal(h.calls.created.length,0);
});
test('changed fingerprint is never silently trusted or used to fetch credentials',async()=>{
  const h=harness();await h.channel.open({...host,credentialId:'key'},'bridge');
  await h.tick({phase:'verify',fingerprint:'SHA256:changed'});assert.equal(h.calls.trusted.length,0);assert.equal(h.calls.reads,0);
  await h.channel.trust();assert.deepEqual(h.calls.trusted,[[1,'SHA256:changed']]);
  await h.tick({phase:'auth'});assert.equal(h.calls.reads,1);assert.equal(h.calls.auth.length,1);h.channel.close();
});
test('late saved credential cannot override a manual auth attempt and is cleared',async()=>{
  let resolve;const secret={kind:'password',secret:'late-secret',passphrase:'phrase'};
  const h=harness({read:()=>new Promise(r=>{resolve=r;})});await h.channel.open({...host,credentialId:'key'},'bridge');
  await h.tick({phase:'verify'});await h.tick({phase:'auth'});h.channel.authenticate('password','manual','');
  resolve(secret);await flush();assert.equal(h.calls.auth.length,1);assert.equal(h.calls.auth[0][3],'manual');assert.equal(secret.secret,'');assert.equal(secret.passphrase,'');h.channel.close();
});
test('closed channels ignore late credential reads',async()=>{
  let resolve;const secret={kind:'password',secret:'late',passphrase:''};const h=harness({read:()=>new Promise(r=>{resolve=r;})});
  await h.channel.open({...host,credentialId:'key'},'bridge');await h.tick({phase:'verify'});await h.tick({phase:'auth'});h.channel.close();resolve(secret);await flush();
  assert.equal(h.calls.auth.length,0);assert.equal(secret.secret,'');assert.equal(h.calls.closed,1);
});
test('backpressure retries copied bytes exactly once and EOF excludes later writes',async()=>{
  let attempts=0;const h=harness({write:(buffer,calls)=>{if(++attempts===1)return false;calls.writes.push(Buffer.from(buffer));return true;}});
  await h.channel.open(host,'bridge');await h.tick({phase:'ready'});const original=new Uint8Array(32770).map((_v,i)=>i%256),expected=Buffer.from(original);
  const sent=h.channel.sendBytes(original);original.fill(0);const finished=h.channel.finishInput();await assert.rejects(h.channel.send('late'),/输入已结束/);
  await flush();assert.equal(h.calls.eof,0);await h.advance(20);await sent;await finished;
  assert.deepEqual(Buffer.concat(h.calls.writes),expected);assert.equal(h.calls.eof,1);await h.channel.finishInput();assert.equal(h.calls.eof,1);h.channel.close();
});
test('a failed write poisons EOF, closes the channel, and cannot complete a truncated upload',async()=>{
  const h=harness({write:()=>{throw Error('upload failed');}});await h.channel.open(host,'','/tmp/exclusive');await h.tick({phase:'ready'});
  const sent=h.channel.sendBytes(new Uint8Array([0,255]));const finished=h.channel.finishInput();await assert.rejects(sent,/upload failed/);await assert.rejects(finished,/upload failed/);await assert.rejects(h.channel.done,/upload failed/);
  assert.equal(h.calls.eof,0);assert.equal(h.calls.closed,1);assert.equal(h.calls.created[0][0],'upload');assert.equal(h.calls.created[0][4],384);
});
test('persistent write backpressure times out and cancels its own channel',async()=>{
  const h=harness({write:()=>false});await h.channel.open(host,'bridge');await h.tick({phase:'ready'});const sent=h.channel.send('data');await flush();await h.advance(31001);
  await assert.rejects(sent,/写入超时/);await assert.rejects(h.channel.done,/写入超时/);assert.equal(h.calls.closed,1);
});


test('configured data channels unlock and authenticate automatically once after verified trust', async () => {
  const requests=[]; const h=harness({read:async(id,kind,unlock)=>{requests.push([id,kind,unlock]);return {kind,secret:'saved',passphrase:''};}});
  await h.channel.open({...host,credentialId:'saved-key'},'bridge');
  await h.tick({phase:'verify'}); assert.equal(requests.length,0);
  await h.tick({phase:'auth'}); assert.deepEqual(requests,[['saved-key','password',true]]);
  assert.equal(h.calls.auth.length,1); assert.equal(h.channel.state.phase,'authenticating');
  await h.tick({phase:'auth',message:'authentication rejected'}); await h.tick({phase:'auth'});
  assert.equal(requests.length,1); h.channel.close();
});
test('cancelled data-channel unlock does not retry until explicitly requested', async () => {
  let cancelled=true; const requests=[];
  const h=harness({read:async(_id,kind,unlock)=>{requests.push(unlock);if(cancelled)throw Error('取消解锁');return {kind,secret:'saved',passphrase:''};}});
  await h.channel.open({...host,credentialId:'saved-key'},'bridge'); await h.tick({phase:'verify'}); await h.tick({phase:'auth'});
  await h.tick({phase:'auth'}); assert.deepEqual(requests,[true]); assert.match(h.channel.state.message,/取消解锁/);
  assert.equal(h.calls.auth.length,0); cancelled=false; await h.channel.useSaved(true);
  assert.deepEqual(requests,[true,true]); assert.equal(h.calls.auth.length,1); h.channel.close();
});
test('selecting a data-channel credential immediately uses it and fences late results after close', async () => {
  let resolve; const requests=[];
  const h=harness({read:(id,kind,unlock)=>{requests.push([id,kind,unlock]);return new Promise(done=>{resolve=done;});}});
  await h.channel.open(host,'bridge'); await h.tick({phase:'verify'}); await h.tick({phase:'auth'});
  h.channel.selectCredential('selected','privateKey'); assert.deepEqual(requests,[['selected','privateKey',true]]);
  assert.equal(h.channel.state.credentialBusy,true); h.channel.close();
  const value={kind:'privateKey',secret:'private-key',passphrase:'phrase'}; resolve(value); await flush();
  assert.equal(h.calls.auth.length,0); assert.equal(value.secret,''); assert.equal(value.passphrase,'');
});


test('known trust and saved credentials never request interaction, including the first auth frame', async () => {
  let resolve;
  const h = harness({ read: () => new Promise(done => { resolve = done; }) });
  await h.channel.open({ ...host, credentialId: 'saved-key' }, 'bridge');
  await h.tick({ phase: 'verify' });
  assert.equal(h.channel.state.requiresInteraction, false);
  assert.equal(h.calls.trusted.length, 1);
  await h.tick({ phase: 'auth' });
  const firstAuth = h.states.find(state => state.phase === 'auth');
  assert.equal(firstAuth.credentialBusy, false, 'auth arrives before credential reading begins');
  assert.equal(firstAuth.requiresInteraction, false, 'that initial auth frame is already automatic');
  assert.equal(h.channel.state.credentialBusy, true);
  assert.equal(h.channel.state.requiresInteraction, false);
  resolve({ kind: 'password', secret: 'saved', passphrase: '' });
  await flush();
  await h.tick({ phase: 'authenticating' });
  await h.tick({ phase: 'ready' });
  assert.ok(h.states.every(state => state.requiresInteraction === false));
  h.channel.close();
});

test('new or changed host trust requires explicit confirmation before automatic authentication', async () => {
  for (const known of ['', 'SHA256:old']) {
    const saved = [];
    const h = harness({ get: async () => known, put: async (...args) => { saved.push(args); } });
    await h.channel.open({ ...host, credentialId: 'saved-key' }, 'bridge');
    await h.tick({ phase: 'verify', fingerprint: 'SHA256:new' });
    assert.equal(h.channel.state.requiresInteraction, true);
    assert.equal(h.calls.trusted.length, 0);
    assert.equal(h.calls.reads, 0);
    await h.channel.trust();
    assert.deepEqual(saved, [['[example.test]:22', 'SHA256:new']]);
    assert.equal(h.channel.state.requiresInteraction, false);
    await h.tick({ phase: 'auth' });
    assert.equal(h.calls.reads, 1);
    assert.equal(h.channel.state.requiresInteraction, false);
    h.channel.close();
  }
});

test('missing credentials request input, then selecting a credential suppresses interaction during reading', async () => {
  let resolve;
  const h = harness({ read: () => new Promise(done => { resolve = done; }) });
  await h.channel.open(host, 'bridge');
  await h.tick({ phase: 'verify' });
  await h.tick({ phase: 'auth' });
  assert.equal(h.channel.state.requiresInteraction, true);
  assert.equal(h.calls.reads, 0);
  const before = h.states.length;
  h.channel.selectCredential('selected-key', 'privateKey');
  assert.equal(h.channel.state.requiresInteraction, false);
  assert.equal(h.channel.state.credentialBusy, true);
  assert.ok(h.states.slice(before).every(state => state.requiresInteraction === false));
  resolve({ kind: 'privateKey', secret: 'saved', passphrase: '' });
  await flush();
  assert.equal(h.channel.state.phase, 'authenticating');
  assert.equal(h.channel.state.requiresInteraction, false);
  h.channel.close();
});

test('credential read failures request intervention without automatic retry', async () => {
  const h = harness({ read: async () => { throw Error('凭据读取失败'); } });
  await h.channel.open({ ...host, credentialId: 'saved-key' }, 'bridge');
  await h.tick({ phase: 'verify' });
  await h.tick({ phase: 'auth' });
  assert.equal(h.channel.state.requiresInteraction, true);
  assert.equal(h.channel.state.credentialBusy, false);
  assert.match(h.channel.state.message, /凭据读取失败/);
  await h.tick({ phase: 'auth' });
  assert.equal(h.calls.reads, 1);
  assert.equal(h.calls.auth.length, 0);
  assert.equal(h.channel.state.requiresInteraction, true);
  h.channel.close();
});

test('authentication rejection and a refused submission both restore user interaction', async () => {
  for (const submitted of [true, false]) {
    const h = harness({ authenticate: () => submitted });
    await h.channel.open({ ...host, credentialId: 'saved-key' }, 'bridge');
    await h.tick({ phase: 'verify' });
    await h.tick({ phase: 'auth' });
    if (submitted) {
      assert.equal(h.channel.state.requiresInteraction, false);
      await h.tick({ phase: 'auth', message: '认证失败，请检查凭据' });
    }
    assert.equal(h.channel.state.phase, 'auth');
    assert.equal(h.channel.state.requiresInteraction, true);
    assert.equal(h.channel.state.credentialBusy, false);
    await h.tick({ phase: 'auth' });
    assert.equal(h.calls.reads, 1);
    assert.equal(h.calls.auth.length, 1);
    h.channel.close();
  }
});

test('manual authentication stays cancellable until the server responds', async () => {
  const h = harness();
  await h.channel.open(host, 'bridge');
  await h.tick({ phase: 'verify' });
  await h.tick({ phase: 'auth' });
  assert.equal(h.channel.state.requiresInteraction, true);
  assert.equal(h.channel.authenticate('password', 'manual', ''), true);
  assert.equal(h.channel.state.phase, 'authenticating');
  assert.equal(h.channel.state.requiresInteraction, true);
  await h.tick({ phase: 'ready' });
  assert.equal(h.channel.state.requiresInteraction, false);
  assert.equal(h.calls.reads, 0);
  h.channel.close();
});

test('two fast password rejections with the same native message each reopen the prompt', async () => {
  const h = harness();
  await h.channel.open(host, 'bridge');
  await h.tick({ phase: 'verify' });
  await h.tick({ phase: 'auth', message: 'waiting' });
  for (const password of ['wrong-one', 'wrong-two']) {
    assert.equal(h.channel.authenticate('password', password, ''), true);
    assert.equal(h.channel.state.phase, 'authenticating');
    await h.tick({ phase: 'auth', message: 'rejected' });
    assert.equal(h.channel.state.phase, 'auth');
    assert.equal(h.channel.state.message, 'rejected');
  }
  assert.deepEqual(h.calls.auth.map(args => args[3]), ['wrong-one', 'wrong-two']);
  h.channel.close();
});

test('the current attempt password replaces a saved lookup on another channel only after trust', async () => {
  const h = harness();
  h.channel.setInitialPassword('in-memory');
  await h.channel.open({ ...host, credentialId: 'old' }, 'bridge');
  await h.tick({ phase: 'verify', fingerprint: 'SHA256:changed' });
  assert.equal(h.calls.auth.length, 0);
  await h.channel.trust(); await h.tick({ phase: 'auth' });
  assert.equal(h.calls.reads, 0);
  assert.deepEqual(h.calls.auth, [[1, 'user', 'password', 'in-memory', '']]);
  await h.tick({ phase: 'auth', message: 'rejected' });
  assert.equal(h.channel.state.requiresInteraction, true);
  assert.equal(h.calls.auth.length, 1);
  h.channel.close();
});

test('failed trust submission or persistence remains actionable and cannot read saved credentials', async () => {
  for (const options of [
    { trust: () => false },
    { get: async () => '', put: async () => { throw Error('storage failed'); } }
  ]) {
    const h = harness(options);
    await h.channel.open({ ...host, credentialId: 'saved-key' }, 'bridge');
    await h.tick({ phase: 'verify' });
    assert.equal(h.channel.state.requiresInteraction, true);
    await h.channel.trust();
    assert.equal(h.channel.state.requiresInteraction, true);
    assert.match(h.channel.state.message, /重试/);
    assert.equal(h.calls.reads, 0);
    h.channel.close();
  }
});


test('background credential interruption rejects both promises without asking for credentials',async()=>{
  const h=harness({read:async()=>{throw new credentialApi.CredentialReadInterruptedError('BACKGROUND');}});
  await h.channel.open({...host,credentialId:'key'},'bridge');await h.tick({phase:'verify'});await h.tick({phase:'auth'});
  await assert.rejects(h.channel.ready);await assert.rejects(h.channel.done);assert.equal(h.channel.state.phase,'error');
  assert.equal(h.channel.state.requiresInteraction,false);assert.equal(h.calls.auth.length,0);assert.equal(h.calls.closed,1);
});
test('transport error during authentication ends ready and done instead of reusing the dead channel',async()=>{
  const h=harness();await h.channel.open({...host,credentialId:'key'},'bridge');await h.tick({phase:'verify'});await h.tick({phase:'auth'});
  await h.tick({phase:'error',message:'认证时连接中断，请重新连接'});await assert.rejects(h.channel.ready,/连接中断/);await assert.rejects(h.channel.done,/连接中断/);
  await h.tick({phase:'auth'});assert.equal(h.calls.reads,1);assert.equal(h.calls.closed,1);
});
test('upload offset reaches native transport and confirmed progress is monotonic',async()=>{
  const h=harness();await h.channel.open(host,'','/tmp/owned-part',32768);
  assert.equal(h.calls.created[0][5],32768);await h.tick({phase:'ready',bytesTransferred:32768});
  assert.equal(h.channel.bytesTransferred,32768);await h.tick({phase:'ready',bytesTransferred:32770});
  await h.tick({phase:'ready',bytesTransferred:0});assert.equal(h.channel.bytesTransferred,32770);
  const bytes=new Uint8Array([1,2,3,4]);await h.channel.sendBytes(bytes,2);assert.deepEqual([...Buffer.concat(h.calls.writes)],[3,4]);h.channel.close();
});
