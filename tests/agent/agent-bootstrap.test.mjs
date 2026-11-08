import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { loadEts } from '../helpers/ets-loader.mjs';
import { VERSION as REMOTE_VERSION } from '../../scripts/prepare-agent-runtime.mjs';
class Decoder {decodeToString(bytes){return new TextDecoder().decode(bytes);}}
const util={TextDecoder:Decoder,generateRandomUUID:()=> '12345678-1234-1234-1234-123456789abc'};
class UploadStore { token(){return '12345678-1234-1234-1234-123456789abc';} forget(){} }
const cacheApi=loadEts('entry/src/main/ets/core/agent/RemoteInstallationCache.ets',{'@kit.ArkTS':{util},'@kit.CoreFileKit':{fileIo:{}}});
const environment=loadEts('entry/src/main/ets/shared/model/RuntimeEnvironment.ets',{'BuildProfile':{BUNDLE_NAME:'com.nervlet.agentgo'}});
class RuntimeCache { async acquire(){ return {path:'runtime-fixture',release(){}}; } }
const fixtureFs={OpenMode:{READ_ONLY:0},openSync(){return {fd:1};},readSync(_fd,buffer,{offset,length}){const bytes=new Uint8Array([1,2,3]).slice(offset,offset+length);new Uint8Array(buffer).set(bytes);return bytes.length;},closeSync(){}};
const dependencies={'../../shared/model/RuntimeEnvironment':environment,'@kit.ArkTS':{util},'@kit.CoreFileKit':{fileIo:fixtureFs},'./RemoteRuntimeCache':{RemoteRuntimeCache:RuntimeCache},'./RemoteInstallationCache':cacheApi,'./RemoteUploadStore':{RemoteUploadStore:UploadStore}};
const api=loadEts('entry/src/main/ets/core/agent/RemoteBootstrap.ets',dependencies,{setTimeout,clearTimeout,setInterval,clearInterval});
const {remoteShellQuote,remoteExecCommand,parseRemoteProbe,remoteVersionDirectory,remoteInstallScript,selectRemoteTarget,remoteBridgeCommand,REMOTE_INSTALLATION_MISSING_SENTINEL,REMOTE_INSTALLATION_MISSING_EXIT_CODE}=api;
const releaseTag='runtime-'+'c'.repeat(64);
const target={platform:'darwin-arm64',asset:'remote/test.tar.gz',sha256:'a'.repeat(64),size:3,urls:['https://github.com/Nervlet/AgentGo-runtime/releases/download/v1.0.0/test.tar.gz']};
const manifest={format:2,version:'0.1.0',releaseTag,targets:[target]};
const host={id:'host',hostname:'test',port:22,username:'user',authentication:'privateKey',credentialId:'credential-1'};
function harness(results=[],options={}) {
  const calls=[],channels=[],downloadCalls=[],downloadChannels=[],assetReads=[],resourceReads=[],timings=[],progress=[];let index=0;const timers=[];
  class Cache { async acquire(target){assetReads.push(target);if(options.assetError)throw Error(options.assetError);return {path:'runtime-fixture',release(){}};} }
  const {RemoteBootstrap}=loadEts('entry/src/main/ets/core/agent/RemoteBootstrap.ets',{...dependencies,'./RemoteRuntimeCache':{RemoteRuntimeCache:Cache},...(options.environment?{'../../shared/model/RuntimeEnvironment':options.environment}:{})},options.timers?{setTimeout(fn){timers.push(fn);return timers.length;},clearTimeout(){},setInterval,clearInterval}:{setTimeout,clearTimeout,setInterval,clearInterval});
  const factory=()=>{
    let config={};const entry={closed:0,eof:0,writes:0,opened:false};
    const channel={
      ready:Promise.resolve(),done:Promise.resolve({stdout:'',stderr:'',exitCode:0}),
      async open(_host,command,upload='',resumeOffset=0){
        entry.opened=true;
        const direct=command.includes('NERVLET_DOWNLOAD_V2');
        config=direct?(options.download??{stdout:'NERVLET_DOWNLOAD_V2\nunavailable'}):(results[index++]||{});
        (direct?downloadCalls:calls).push({command,upload,resumeOffset});(direct?downloadChannels:channels).push(entry);
        this.ready=config.ready||Promise.resolve();this.done=config.done||Promise.resolve({stdout:config.stdout||'',stderr:config.stderr||'',exitCode:config.exitCode??0});
        if(config.openError)throw Error(config.openError);if(config.stdout===undefined&&command.includes('NERVLET_UPLOAD_V1'))this.done=Promise.resolve({stdout:'NERVLET_UPLOAD_V1\n0\n',stderr:'',exitCode:0});
      },
      bytesTransferred:0,async sendBytes(bytes,offset=0){entry.writes++;entry.sent=Array.from(bytes.slice(offset));if(config.writeError)throw Error(config.writeError);},
      async finishInput(){entry.eof++;if(config.eofError)throw Error(config.eofError);},close(){entry.closed++;}
    };return channel;
  };
  const context={resourceManager:{async getRawFileContent(asset){resourceReads.push(asset);if(options.missing)throw Error('missing');return asset==='remote/manifest.json'?new TextEncoder().encode(JSON.stringify(options.manifest||manifest)):new Uint8Array([1,2,3]);}}};
  return {bootstrap:new RemoteBootstrap(context,factory,text=>progress.push(text),options.cache,(stage,elapsedMs)=>{timings.push({stage,elapsedMs});options.timing?.(stage,elapsedMs);},options.cancelled,options.scope??'task'),calls,channels,downloadCalls,downloadChannels,assetReads,timers,resourceReads,timings,progress};
}
const probe='banner\nNERVLET_PROBE_V1\n/Users/test\nDarwin\narm64\n';
for (const architecture of ['aarch64', 'arm64']) test('Linux ' + architecture + ' selects and caches the ARM64 runtime', async () => {
  const armTarget = {...target, platform:'linux-arm64'};
  const armProbe = 'banner\nNERVLET_PROBE_V1\n/home/test\nLinux\n' + architecture + '\n';
  assert.equal(parseRemoteProbe(armProbe).platform, 'linux-arm64');
  const h = harness([{stdout:armProbe}, {stdout:armTarget.sha256}], {manifest:{...manifest, targets:[target, armTarget]}});
  const installation = await h.bootstrap.prepare(host);
  assert.equal(installation.cacheRecord.platform, 'linux-arm64');
  assert.match(installation.command, /linux-arm64-aaaaaaaaaaaa\/bin\/node/);
  const cached = harness([], {manifest:{...manifest, targets:[target, armTarget]}, cache:{get:()=>installation.cacheRecord}});
  assert.equal((await cached.bootstrap.cached(host)).command, installation.command);
  assert.equal(cached.calls.length, 0);
});
test('POSIX wrapper safely preserves quotes and shell metacharacters through the login shell',()=>{
  const value="a'b ; $(printf unexpected) \"quoted\"";
  const result=spawnSync('/bin/sh',['-c',remoteExecCommand('printf %s '+remoteShellQuote(value))],{encoding:'utf8'});
  assert.equal(result.status,0);assert.equal(result.stdout,value);assert.throws(()=>remoteShellQuote('bad\0path'),/无效/);
});
test('probe validates home and platform while tolerating earlier login banners',()=>{
  const parsed=parseRemoteProbe(probe);assert.equal(parsed.home,'/Users/test');assert.equal(parsed.platform,'darwin-arm64');
  assert.throws(()=>parseRemoteProbe(probe.replace('arm64','x86_64')),/第一版/);
  assert.throws(()=>parseRemoteProbe('NERVLET_PROBE_V1\nrelative\nLinux\nx86_64'),/目录无效/);
  assert.throws(()=>parseRemoteProbe('NERVLET_PROBE_V1\n/home/a\nextra\nLinux\nx86_64'),/目录无效/);
});
test('manifest rejects ambiguous duplicate targets, traversal and unknown sizes',()=>{
  assert.equal(selectRemoteTarget(manifest,'darwin-arm64'),target);
  assert.throws(()=>selectRemoteTarget({...manifest,targets:[target,target]},'darwin-arm64'),/校验信息无效/);
  assert.throws(()=>selectRemoteTarget({...manifest,targets:[{...target,asset:'../code.tar.gz'}]},'darwin-arm64'),/校验信息无效/);
  assert.throws(()=>selectRemoteTarget({...manifest,targets:[{...target,size:NaN}]},'darwin-arm64'),/校验信息无效/);
});
test('same-version rebuilds have different immutable install destinations',()=>{
  const first=remoteVersionDirectory('/home/u/.agentgo/remote','0.1.0',target);
  const second=remoteVersionDirectory('/home/u/.agentgo/remote','0.1.0',{...target,sha256:'b'.repeat(64)});
  assert.notEqual(first,second);assert.match(first,/aaaaaaaaaaaa$/);
});
test('installation script locks publication and cleans only attempt-owned temporary paths',()=>{
  const dest="/tmp/user's space/version",archive="/tmp/user's space/incoming.tar.gz",stage=dest+'.staging-token';
  const script=remoteInstallScript(dest,archive,stage,target.sha256,'0.1.0');
  const parsed=spawnSync('/bin/sh',['-n'],{input:script,encoding:'utf8'});assert.equal(parsed.status,0,parsed.stderr);
  assert.match(script,/install-lock/);assert.match(script,/trap .* EXIT/);assert.match(script,/exit 75/);
  assert.ok(script.indexOf('actualVersion=')<script.indexOf("/.ready"));assert.ok(script.indexOf('actualVersion=')<script.indexOf('if ! mv '));
  assert.ok(!script.includes('rm -rf '+remoteShellQuote(dest)+';'));assert.ok(script.includes('if ! mv '+remoteShellQuote(stage)+' '+remoteShellQuote(dest)));
});
test('missing runtime or invalid manifest fails before opening an SSH channel',async()=>{
  const h=harness([],{missing:true});await assert.rejects(h.bootstrap.prepare(host),/缺少远端运行组件/);assert.equal(h.calls.length,0);
  const invalid=harness([],{manifest:{...manifest,targets:[{...target,sha256:'bad'}]}});await assert.rejects(invalid.bootstrap.prepare(host),/校验信息无效/);assert.equal(invalid.calls.length,0);
});
test('unknown command exit code is not accepted as successful setup',async()=>{
  const h=harness([{stdout:probe,exitCode:-1}]);await assert.rejects(h.bootstrap.prepare(host),/退出码 -1/);assert.equal(h.channels[0].closed,1);
});
test('already installed exact content skips upload and returns the hashed runtime path',async()=>{
  const h=harness([{stdout:probe},{stdout:target.sha256}]);const result=await h.bootstrap.prepare(host);
  assert.equal(h.calls.length,2);assert.ok(h.calls.every(c=>c.command.startsWith('/bin/sh -c ')));assert.match(result.command,/aaaaaaaaaaaa\/bin\/node/);assert.match(result.command,/remote\/src\/cli.mjs/);
});
test('failed upload never runs extraction or marks ready and closes all opened channels',async()=>{
  const h=harness([{stdout:probe},{},{},{writeError:'transfer broke'},{}]);await assert.rejects(h.bootstrap.prepare(host),/transfer broke/);
  assert.equal(h.calls.filter(c=>c.upload).length,1);assert.equal(h.channels[3].eof,0);assert.ok(h.channels[3].closed>=1);
  assert.ok(!h.calls.some(c=>c.command.includes('actualVersion=')));assert.ok(!h.calls.some(c=>c.command.startsWith("/bin/sh -c 'rm -f")),'interruption preserves the partial archive');assert.equal(h.calls.length,4);
});
test('successful transfer sends EOF and waits for completion before installation',async()=>{
  const h=harness([{stdout:probe},{},{},{},{}]);const result=await h.bootstrap.prepare(host);
  assert.equal(h.channels[3].eof,1);assert.equal(h.channels[3].writes,1);assert.ok(h.calls[4].command.includes('actualVersion='));assert.equal(result.version,'0.1.0');
});
test('bootstrap command timeout closes the stalled channel and does not install',async()=>{
  const h=harness([{done:new Promise(()=>{})}],{timers:true});const pending=h.bootstrap.prepare(host);
  for(let i=0;i<40;i++)await Promise.resolve();assert.equal(h.timers.length,1);h.timers[0]();
  await assert.rejects(pending,/超时/);assert.ok(h.channels[0].closed>=1);assert.equal(h.calls.length,1);
});

import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
async function installFixture(fn) {
  const base=await fs.mkdtemp(path.join(os.tmpdir(),'nervlet-installer-fixture-'));
  try {
    const payload=path.join(base,'payload');await fs.mkdir(path.join(payload,'bin'),{recursive:true});await fs.mkdir(path.join(payload,'packages/remote/src'),{recursive:true});
    // Deliberately fake health executable for installer state tests; never published as runtime assets.
    await fs.writeFile(path.join(payload,'bin/node'),'#!/bin/sh\nprintf %s 0.1.0\n',{mode:0o700});await fs.writeFile(path.join(payload,'packages/remote/src/cli.mjs'),'// installer fixture only');
    const archive=path.join(base,"incoming's file.tar.gz");const made=spawnSync('/usr/bin/tar',['-czf',archive,'-C',payload,'bin','packages'],{encoding:'utf8'});assert.equal(made.status,0,made.stderr);
    const hash=createHash('sha256').update(await fs.readFile(archive)).digest('hex');const destination=path.join(base,"version's directory"),stage=destination+'.staging-owned';
    await fn({base,archive,hash,destination,stage});
  }finally{await fs.rm(base,{recursive:true,force:true});}
}
test('local installer fixture publishes validated stage and removes its archive and lock',()=>installFixture(async f=>{
  const result=spawnSync('/bin/sh',['-c',remoteInstallScript(f.destination,f.archive,f.stage,f.hash,'0.1.0')],{encoding:'utf8'});assert.equal(result.status,0,result.stderr);
  assert.equal(await fs.readFile(path.join(f.destination,'.ready'),'utf8'),f.hash);
  for(const gone of [f.stage,f.archive,f.destination+'.install-lock']) await assert.rejects(fs.access(gone),{code:'ENOENT'});
}));
test('hash failure cleans temporary inputs while preserving an existing installation',()=>installFixture(async f=>{
  await fs.mkdir(f.destination);await fs.writeFile(path.join(f.destination,'.ready'),'old-working-installation');
  const result=spawnSync('/bin/sh',['-c',remoteInstallScript(f.destination,f.archive,f.stage,'0'.repeat(64),'0.1.0')],{encoding:'utf8'});assert.notEqual(result.status,0);
  assert.equal(await fs.readFile(path.join(f.destination,'.ready'),'utf8'),'old-working-installation');
  for(const gone of [f.stage,f.archive,f.destination+'.install-lock']) await assert.rejects(fs.access(gone),{code:'ENOENT'});
}));
test('an existing install lock refuses publication without deleting another installer lock',()=>installFixture(async f=>{
  await fs.mkdir(f.destination+'.install-lock');await fs.writeFile(path.join(f.destination+'.install-lock','owner'),'other-client');
  const result=spawnSync('/bin/sh',['-c',remoteInstallScript(f.destination,f.archive,f.stage,f.hash,'0.1.0')],{encoding:'utf8'});assert.equal(result.status,75);assert.equal(createHash('sha256').update(await fs.readFile(f.archive)).digest('hex'),f.hash);
  assert.equal(await fs.readFile(path.join(f.destination+'.install-lock','owner'),'utf8'),'other-client');await assert.rejects(fs.access(f.destination),{code:'ENOENT'});await fs.access(f.archive);
}));


function cachedRecord(overrides={}) {
  return {key:cacheApi.remoteInstallationKey(host),home:'/Users/test',platform:target.platform,version:manifest.version,
    sha256:target.sha256,verifiedAt:123,...overrides};
}
function cacheHarness(record) {
  return {record,writes:[],removals:[],get(){return this.record;},put(host,value){this.writes.push({host,value});this.record=value;},remove(host){this.removals.push(host);this.record=undefined;}};
}
test('validated cached installation returns a guarded bridge without opening any SSH channel',async()=>{
  const cache=cacheHarness(cachedRecord()),h=harness([],{cache});
  const result=await h.bootstrap.cached(host);
  assert.equal(result.version,manifest.version);assert.ok(result.command.startsWith('/bin/sh -c '));
  assert.ok(result.command.includes(REMOTE_INSTALLATION_MISSING_SENTINEL));assert.equal(h.calls.length,0);
  assert.equal(cache.writes.length,0,'only an authenticated hello may promote installation metadata');
  await h.bootstrap.cached(host);assert.deepEqual(h.resourceReads,['remote/manifest.json']);
  assert.deepEqual(h.timings.map(item=>item.stage),['manifest']);
});
test('cache misses on different versions, full hashes, platforms or SSH identities',async()=>{
  for(const change of [
    {version:'0.2.0'}, {sha256:'a'.repeat(12)+'b'.repeat(52)}, {platform:'linux-x64'},
    {key:cacheApi.remoteInstallationKey({...host,username:'another-user'})},
    {key:cacheApi.remoteInstallationKey({...host,credentialId:'another-key'})},
    {home:'relative'}, {home:'/home/bad\npath'}
  ]) {
    const h=harness([],{cache:cacheHarness(cachedRecord(change))});
    assert.equal(await h.bootstrap.cached(host),undefined);assert.equal(h.calls.length,0);
  }
  const standalone=harness();assert.equal(await standalone.bootstrap.cached(host),undefined);assert.equal(standalone.calls.length,0);
});
test('current release invalidates older runtime caches and returns the new hello version',async()=>{
 for (const legacyVersion of ['0.1.5','0.1.6','0.1.8','0.1.24','0.1.25','0.1.32','0.1.34']) {
  const cache=cacheHarness(cachedRecord({version:legacyVersion}));
  const h=harness([{stdout:probe},{stdout:target.sha256}],{cache,manifest:{...manifest,version:REMOTE_VERSION}});
  assert.equal(REMOTE_VERSION,'0.1.35');
  assert.equal(await h.bootstrap.cached(host),undefined);
  assert.equal(h.calls.length,0);
  const prepared=await h.bootstrap.prepare(host);
  assert.equal(prepared.version,REMOTE_VERSION);
  assert.equal(prepared.cacheRecord.version,REMOTE_VERSION);
  assert.ok(prepared.command.includes(REMOTE_VERSION+'-'));
  assert.equal(cache.writes.length,0,'the old daemon must complete its idle-only upgrade before the new version is remembered');
 }
});
test('cold prepare returns a candidate and only explicit remember writes it after hello',async()=>{
  const cache=cacheHarness(undefined),h=harness([{stdout:probe},{stdout:target.sha256}],{cache});
  assert.equal(await h.bootstrap.cached(host),undefined);
  const result=await h.bootstrap.prepare(host);
  assert.equal(result.cacheRecord.key,cacheApi.remoteInstallationKey(host));assert.equal(result.cacheRecord.home,'/Users/test');
  assert.equal(result.cacheRecord.sha256,target.sha256);assert.equal(cache.writes.length,0);
  assert.deepEqual(h.resourceReads,['remote/manifest.json'],'full fallback reuses the validated manifest');
  h.bootstrap.remember({...host,username:'other'},result);assert.equal(cache.writes.length,0);
  h.bootstrap.remember(host,result);assert.equal(cache.writes.length,1);
  const fast=await h.bootstrap.cached(host);assert.equal(fast.command,result.command);assert.equal(h.calls.length,2);
  h.bootstrap.invalidate(host);assert.equal(cache.removals.length,1);assert.equal(await h.bootstrap.cached(host),undefined);
});
test('stage timing reports failed work without changing its error or recording private fields',async()=>{
  const h=harness([{stdout:probe},{},{},{writeError:'synthetic upload failure'},{}],{timing(){throw Error('ignored observer');}});
  await assert.rejects(h.bootstrap.prepare(host),/synthetic upload failure/);
  assert.deepEqual(h.timings.map(item=>item.stage),['manifest','probe','marker','download','directories','asset','upload']);
  for(const item of h.timings){assert.deepEqual(Object.keys(item),['stage','elapsedMs']);assert.ok(item.elapsedMs>=0);}
  const missing=harness([],{missing:true});await assert.rejects(missing.bootstrap.cached(host),/缺少远端运行组件/);
  assert.deepEqual(missing.timings.map(item=>item.stage),['manifest']);
});
test('bridge guard uses exact sentinel only for a missing or incomplete installation',()=>installFixture(async f=>{
  const base=path.join(f.base,"data's base");await fs.mkdir(f.destination,{recursive:true});
  const command=remoteBridgeCommand(f.destination,base,f.hash);
  const missing=()=>{
    const result=spawnSync('/bin/sh',['-c',command],{encoding:'utf8'});
    assert.equal(result.status,REMOTE_INSTALLATION_MISSING_EXIT_CODE);assert.equal(result.stdout,'');
    assert.equal(result.stderr,REMOTE_INSTALLATION_MISSING_SENTINEL+'\n');
  };
  missing();await fs.mkdir(path.join(f.destination,'bin'));await fs.mkdir(path.join(f.destination,'packages/remote/src'),{recursive:true});
  await fs.writeFile(path.join(f.destination,'bin/node'),'#!/bin/sh\nprintf "%s\\n" "$@"\n',{mode:0o700});missing();
  await fs.writeFile(path.join(f.destination,'packages/remote/src/cli.mjs'),'// fixture');missing();
  await fs.writeFile(path.join(f.destination,'.ready'),f.hash.slice(0,12)+'f'.repeat(52));missing();
  await fs.writeFile(path.join(f.destination,'.ready'),f.hash);
  const ready=spawnSync('/bin/sh',['-c',command],{encoding:'utf8'});
  assert.equal(ready.status,0,ready.stderr);assert.equal(ready.stderr,'');
  assert.deepEqual(ready.stdout.trimEnd().split('\n'),[path.join(f.destination,'packages/remote/src/cli.mjs'),'bridge','--environment','stable','--data-dir',path.join(base,'data')]);
  await fs.writeFile(path.join(f.destination,'bin/node'),'#!/bin/sh\nprintf %s "bridge failure" >&2\nexit 23\n',{mode:0o700});
  const failed=spawnSync('/bin/sh',['-c',command],{encoding:'utf8'});
  assert.equal(failed.status,23);assert.equal(failed.stderr,'bridge failure');
}));
for(const damage of ['marker','node','cli']) {
  test('repair '+damage+' damage preserves the previous tree and shared session data',()=>installFixture(async f=>{
    await fs.mkdir(f.destination,{recursive:true});
    const copied=spawnSync('/usr/bin/tar',['-xzf',f.archive,'-C',f.destination],{encoding:'utf8'});assert.equal(copied.status,0,copied.stderr);
    await fs.writeFile(path.join(f.destination,'.ready'),damage==='marker'?'wrong-complete-hash':f.hash);
    await fs.writeFile(path.join(f.destination,'keep-old-tree'),'old process resource');
    if(damage==='node')await fs.unlink(path.join(f.destination,'bin/node'));
    if(damage==='cli')await fs.unlink(path.join(f.destination,'packages/remote/src/cli.mjs'));
    const data=path.join(f.base,'data');await fs.mkdir(data);await fs.writeFile(path.join(data,'session.json'),'retained conversation');
    const result=spawnSync('/bin/sh',['-c',remoteInstallScript(f.destination,f.archive,f.stage,f.hash,'0.1.0')],{encoding:'utf8'});
    assert.equal(result.status,0,result.stderr);assert.equal(await fs.readFile(path.join(f.destination,'.ready'),'utf8'),f.hash);
    await fs.access(path.join(f.destination,'bin/node'));await fs.access(path.join(f.destination,'packages/remote/src/cli.mjs'));
    assert.equal(await fs.readFile(path.join(f.stage+'.previous','keep-old-tree'),'utf8'),'old process resource');
    assert.equal(await fs.readFile(path.join(data,'session.json'),'utf8'),'retained conversation');
    await assert.rejects(fs.access(f.stage),{code:'ENOENT'});await assert.rejects(fs.access(f.archive),{code:'ENOENT'});
  }));
}
test('invalid new stage is rejected before moving an incomplete existing installation',()=>installFixture(async f=>{
  await fs.mkdir(f.destination);await fs.writeFile(path.join(f.destination,'retain'),'old incomplete installation');
  const result=spawnSync('/bin/sh',['-c',remoteInstallScript(f.destination,f.archive,f.stage,f.hash,'9.9.9')],{encoding:'utf8'});
  assert.notEqual(result.status,0);assert.equal(await fs.readFile(path.join(f.destination,'retain'),'utf8'),'old incomplete installation');
  assert.equal(createHash('sha256').update(await fs.readFile(f.archive)).digest('hex'),f.hash,'interrupted/failed installation retains the verified upload');
  await assert.rejects(fs.access(f.stage+'.previous'),{code:'ENOENT'});await assert.rejects(fs.access(f.stage),{code:'ENOENT'});
}));


test('resume probes only owned regular files and handles empty partials safely',async()=>{
  const base=await fs.mkdtemp(path.join(os.tmpdir(),'nervlet-resume-probe-'));
  try {
    const archive=path.join(base,'incoming',"owned'partial.tar.gz");
    const probeFile=()=>spawnSync('/bin/sh',['-c',api.remoteUploadProbe(base,archive)],{encoding:'utf8'});
    let r=probeFile();assert.equal(r.status,0,r.stderr);assert.equal(api.parseRemoteUploadOffset(r.stdout,100),0);
    await fs.writeFile(archive,Buffer.from([1,2,3]));r=probeFile();assert.equal(r.status,0,r.stderr);assert.equal(api.parseRemoteUploadOffset(r.stdout,100),3);
    await fs.writeFile(archive,'');r=probeFile();assert.equal(r.status,0);assert.equal(api.parseRemoteUploadOffset(r.stdout,100),0);await assert.rejects(fs.access(archive));
    const protectedFile=path.join(base,'protected');await fs.writeFile(protectedFile,'keep');await fs.symlink(protectedFile,archive);
    r=probeFile();assert.equal(r.status,73);assert.equal(await fs.readFile(protectedFile,'utf8'),'keep');await fs.unlink(archive);
    await fs.mkdir(archive);r=probeFile();assert.equal(r.status,73);assert.equal((await fs.stat(archive)).isDirectory(),true);
  }finally{await fs.rm(base,{recursive:true,force:true});}
});
test('resume offsets reject malformed, oversized and ambiguous output',()=>{
  assert.equal(api.parseRemoteUploadOffset('banner\nNERVLET_UPLOAD_V1\n 12 \n',12),12);
  for(const raw of ['12','NERVLET_UPLOAD_V1\n-1','NERVLET_UPLOAD_V1\n13','NERVLET_UPLOAD_V1\n1\n2','NERVLET_UPLOAD_V1\nNaN'])
    assert.throws(()=>api.parseRemoteUploadOffset(raw,12));
});
test('resumed transfer sends only the suffix with its verified remote offset',async()=>{
  const h=harness([{stdout:probe},{},{stdout:'NERVLET_UPLOAD_V1\n2'},{},{}]);
  await h.bootstrap.prepare(host);
  assert.equal(h.calls[3].resumeOffset,2);assert.deepEqual(h.channels[3].sent,[3]);
  assert.ok(h.progress.some(text=>text.includes('66%')));assert.ok(h.progress.some(text=>text.includes('断点')));
});
test('already uploaded file skips SFTP but still runs complete hash validation and installation',async()=>{
  const h=harness([{stdout:probe},{},{stdout:'NERVLET_UPLOAD_V1\n3'},{}]);
  await h.bootstrap.prepare(host);assert.equal(h.calls.length,4);assert.equal(h.calls.filter(c=>c.upload).length,0);
  assert.ok(h.calls[3].command.includes('sha256'));assert.ok(h.calls[3].command.includes('actualVersion='));
});
test('timeouts cover pending open and pending ready before any command executes',async()=>{
  const h=harness([{ready:new Promise(()=>{})}],{timers:true});const pending=h.bootstrap.prepare(host);
  for(let i=0;i<50;i++)await Promise.resolve();h.timers.at(-1)();
  await assert.rejects(pending,/超时/);assert.equal(h.channels[0].eof,0);assert.ok(h.channels[0].closed>=1);
});
test('upload ready timeout preserves partial ownership and never opens a cleanup SSH connection',async()=>{
  const h=harness([{stdout:probe},{},{},{ready:new Promise(()=>{})}],{timers:true});const pending=h.bootstrap.prepare(host);
  for(let i=0;i<160;i++)await Promise.resolve();assert.equal(h.calls.length,4);h.timers.at(-1)();
  await assert.rejects(pending,/超时/);assert.equal(h.calls.length,4);assert.equal(h.channels[3].writes,0);assert.ok(h.channels[3].closed>=1);
});
test('cancelled old preparation cannot open another channel or install',async()=>{
  let cancelled=false;const h=harness([{stdout:probe}],{cancelled:()=>cancelled,timing(stage){if(stage==='probe')cancelled=true;}});
  await assert.rejects(h.bootstrap.prepare(host),/暂停/);assert.equal(h.calls.length,1);assert.equal(h.resourceReads.length,1);
});
test('progress reports acknowledged bytes and excludes resumed bytes from the measured speed',()=>{
  const text=api.remoteUploadProgress(30*1048576,75*1048576,20*1048576,20000);
  assert.match(text,/40%/);assert.match(text,/30.0 \/ 75.0 MB/);assert.match(text,/512 KB\/s/);assert.match(text,/1分30秒/);
  assert.match(api.remoteUploadProgress(20*1048576,75*1048576,20*1048576,0),/断点/);
});

test('Dev cached and freshly prepared bridges always select the Dev root, even in debug stable builds',async()=>{
 const dev=loadEts('entry/src/main/ets/shared/model/RuntimeEnvironment.ets',{'BuildProfile':{BUNDLE_NAME:'com.nervlet.agentgo.dev',DEBUG:true}});
 assert.equal(environment.REMOTE_ENVIRONMENT,'stable');assert.equal(dev.REMOTE_ENVIRONMENT,'dev');
 const record={key:cacheApi.remoteInstallationKey(host),home:'/Users/test',platform:target.platform,version:manifest.version,sha256:target.sha256,verifiedAt:1};
 for(const scope of [environment,dev]){
  const h=harness([{stdout:probe},{stdout:target.sha256}],{environment:scope,manifest:scope.REMOTE_ENVIRONMENT==='dev'?{...manifest,targets:[{...target,urls:[target.urls[0].replace('/v1.0.0/','/prerelease/')]}]}:manifest,cache:{get(){return record;}}});
  const prepared=await h.bootstrap.prepare(host),cached=await h.bootstrap.cached(host);
  assert.equal(cached.command,prepared.command);
  assert.ok(cached.command.includes(scope.remoteAppDirectory('/Users/test')+'/remote/data'));
  assert.ok(cached.command.includes('--environment '+scope.REMOTE_ENVIRONMENT));
  if(scope===dev)assert.ok(!cached.command.includes('/.agentgo/'));
 }
});

test('verified server download skips phone cache and SFTP, but still validates before extraction',async()=>{
 const h=harness([{stdout:probe},{},{}],{download:{stdout:'NERVLET_DOWNLOAD_V2\nready'}});
 await h.bootstrap.prepare(host);assert.equal(h.downloadCalls.length,1);assert.equal(h.assetReads.length,0);
 assert.equal(h.calls.filter(call=>call.upload).length,0);assert.equal(h.calls.length,3);
 assert.ok(h.calls[2].command.includes('download-'));assert.ok(h.calls[2].command.includes('actualVersion='));
 assert.deepEqual(h.resourceReads,['remote/manifest.json']);
});
test('SSH failure during server download is not silently classified as a network-source failure',async()=>{
 const h=harness([{stdout:probe},{}],{download:{exitCode:23,stderr:'SSH-side setup failed'}});
 await assert.rejects(h.bootstrap.prepare(host),/setup failed/);assert.equal(h.assetReads.length,0);assert.equal(h.calls.length,2);
});
test('phone cache failure never opens an upload or runs extraction',async()=>{
 const h=harness([{stdout:probe},{},{}],{assetError:'no valid cache'});
 await assert.rejects(h.bootstrap.prepare(host),/no valid cache/);assert.equal(h.calls.filter(call=>call.upload).length,0);
 assert.ok(!h.calls.some(call=>call.command.includes('actualVersion=')));
});
test('manifests accept channel-specific releases and reject foreign URLs or mismatched mirrors',()=>{
 for(const urls of [['https://github.com/Nervlet/AgentGo-runtime/releases/latest/test.tar.gz'],['https://evil.example/test.tar.gz'],
  ['https://cnb.cool/Nervlet.AgentGo/remote-runtime/-/releases/download/v1.0.0/other.tar.gz',target.urls[0]]])
  assert.throws(()=>selectRemoteTarget({...manifest,targets:[{...target,urls}]},target.platform),/下载源无效/);
 const stable={...manifest,targets:[{...target,urls:['https://cnb.cool/Nervlet.AgentGo/remote-runtime/-/releases/download/v1.0.0/test.tar.gz',target.urls[0]]}]};
 assert.equal(selectRemoteTarget(stable,target.platform).urls.length,2);
 const dev=loadEts('entry/src/main/ets/shared/model/RuntimeEnvironment.ets',{'BuildProfile':{BUNDLE_NAME:'com.nervlet.agentgo.dev'}});
 const devApi=loadEts('entry/src/main/ets/core/agent/RemoteBootstrap.ets',{...dependencies,'../../shared/model/RuntimeEnvironment':dev},{setTimeout,clearTimeout,setInterval,clearInterval});
 assert.throws(()=>devApi.selectRemoteTarget(stable,target.platform),/下载源无效/);
 const preview={...manifest,targets:[{...target,urls:stable.targets[0].urls.map(url=>url.replace('/v1.0.0/', '/prerelease/'))}]};
 assert.equal(devApi.selectRemoteTarget(preview,target.platform).urls.length,2);
 assert.match(devApi.selectRemoteTarget(preview,target.platform).urls[0],/^https:\/\/cnb\.cool\//);
 const mixedPreview={...preview,targets:[{...preview.targets[0],urls:[stable.targets[0].urls[0],preview.targets[0].urls[1]]}]};
 assert.throws(()=>devApi.selectRemoteTarget(mixedPreview,target.platform),/下载源无效/);
 assert.throws(()=>selectRemoteTarget(preview,target.platform),/下载源无效/);
 const mixed={...stable,targets:[{...stable.targets[0],urls:[stable.targets[0].urls[0].replace('/v1.0.0/','/v1.0.1/'),target.urls[0]]}]};
 assert.throws(()=>selectRemoteTarget(mixed,target.platform),/下载源无效/);
});
test('system downloader shell verifies size/hash and falls back between fixed sources',async()=>{
 const base=await fs.mkdtemp(path.join(os.tmpdir(),'agentgo-direct-download-'));
 try{
  const bin=path.join(base,'tools');await fs.mkdir(bin);const payload=path.join(base,'payload');await fs.writeFile(payload,'verified runtime');
  await fs.writeFile(path.join(bin,'curl'),'#!/bin/sh\nsource=""; output=""\nwhile test "$#" -gt 0; do if test "$1" = --output; then shift; output="$1"; fi; source="$1"; shift; done\nprintf "%s\\n" "$source" >> "$RUNTIME_CALLS"\ncase "$source" in *first*) printf bad > "$output";; *) cp "$RUNTIME_PAYLOAD" "$output";; esac\n',{mode:0o700});
  const archive=path.join(base,'incoming',"download's file.tar.gz"),bytes=await fs.readFile(payload);
  const item={...target,size:bytes.length,sha256:createHash('sha256').update(bytes).digest('hex'),urls:['https://cnb.cool/first','https://github.com/second']};
  const script=api.remoteDownloadScript(base,archive,item);
  assert.equal(spawnSync('/bin/sh',['-n'],{input:script,encoding:'utf8'}).status,0);
  const result=spawnSync('/bin/sh',['-c',script],{encoding:'utf8',env:{...process.env,PATH:bin+':/usr/bin:/bin',RUNTIME_PAYLOAD:payload,RUNTIME_CALLS:path.join(base,'calls')}});
  assert.equal(result.status,0,result.stderr);assert.match(result.stdout,/NERVLET_DOWNLOAD_V2\nready/);
  assert.deepEqual(await fs.readFile(archive),bytes);assert.equal((await fs.readFile(path.join(base,'calls'),'utf8')).trim().split('\n').length,2);
  const bad=spawnSync('/bin/sh',['-c',api.remoteDownloadScript(base,path.join(base,'incoming','bad.tar.gz'),{...item,sha256:'0'.repeat(64)} )],{encoding:'utf8',env:{...process.env,PATH:bin+':/usr/bin:/bin',RUNTIME_PAYLOAD:payload,RUNTIME_CALLS:path.join(base,'calls')}});
  assert.equal(bad.status,0,bad.stderr);assert.match(bad.stdout,/unavailable/);await assert.rejects(fs.access(path.join(base,'incoming','bad.tar.gz')));
 }finally{await fs.rm(base,{recursive:true,force:true});}
});
