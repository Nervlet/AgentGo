import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { loadEts } from '../helpers/ets-loader.mjs';
import { zh } from '../helpers/localization.mjs';
import { VERSION as REMOTE_VERSION } from '../../scripts/prepare-agent-runtime.mjs';
class Decoder {decodeToString(bytes){return new TextDecoder().decode(bytes);}}
const util={TextDecoder:Decoder,generateRandomUUID:()=> '12345678-1234-1234-1234-123456789abc'};
class UploadStore { token(){return '12345678-1234-1234-1234-123456789abc';} forget(){} }
const cacheApi=loadEts('entry/src/main/ets/core/agent/RemoteInstallationCache.ets',{'@kit.ArkTS':{util},'@kit.CoreFileKit':{fileIo:{}}});
const environment=loadEts('entry/src/main/ets/shared/model/RuntimeEnvironment.ets',{'BuildProfile':{BUNDLE_NAME:'com.nervlet.agentgo'}});
const fixtureFs={OpenMode:{READ_ONLY:0},openSync(){return {fd:1};},readSync(_fd,buffer,{offset,length}){const bytes=new Uint8Array([1,2,3]).slice(offset,offset+length);new Uint8Array(buffer).set(bytes);return bytes.length;},closeSync(){}};
const dependencies={'../../shared/model/RuntimeEnvironment':environment,'@kit.ArkTS':{util},'@kit.CoreFileKit':{fileIo:fixtureFs},'./RemoteInstallationCache':cacheApi,'./RemoteUploadStore':{RemoteUploadStore:UploadStore}};
const api=loadEts('entry/src/main/ets/core/agent/RemoteBootstrap.ets',dependencies,{setTimeout,clearTimeout,setInterval,clearInterval});
const {remoteShellQuote,remoteExecCommand,parseRemoteProbe,remoteVersionDirectory,remoteInstallScript,selectRemoteTarget,remoteBridgeCommand,REMOTE_INSTALLATION_MISSING_SENTINEL,REMOTE_INSTALLATION_MISSING_EXIT_CODE}=api;
const target={platform:'darwin-arm64',asset:'remote/nervlet-remote-0.1.0-darwin-arm64-aaaaaaaaaaaa.tar.xz',sha256:'a'.repeat(64),size:3};
const manifest={format:3,version:'0.1.0',targets:[target]};
const host={id:'host',hostname:'test',port:22,username:'user',authentication:'privateKey',credentialId:'credential-1'};
function harness(results=[],options={}) {
  const calls=[],channels=[],rawOpens=[],rawCloses=[],resourceReads=[],timings=[],progress=[];let index=0;const timers=[];
  const {RemoteBootstrap}=loadEts('entry/src/main/ets/core/agent/RemoteBootstrap.ets',{...dependencies,...(options.environment?{'../../shared/model/RuntimeEnvironment':options.environment}:{})},options.timers?{setTimeout(fn){timers.push(fn);return timers.length;},clearTimeout(){},setInterval,clearInterval}:{setTimeout,clearTimeout,setInterval,clearInterval});
  const factory=()=>{
    let config={};const entry={closed:0,eof:0,writes:0,opened:false};
    const channel={
      ready:Promise.resolve(),done:Promise.resolve({stdout:'',stderr:'',exitCode:0}),
      async open(_host,command,upload='',resumeOffset=0){
        entry.opened=true;
        config=results[index++]||{};
        calls.push({command,upload,resumeOffset});channels.push(entry);
        this.ready=config.ready||Promise.resolve();this.done=config.done||Promise.resolve({stdout:config.stdout||'',stderr:config.stderr||'',exitCode:config.exitCode??0});
        if(config.openError)throw Error(config.openError);if(config.stdout===undefined&&command.includes('NERVLET_UPLOAD_V1'))this.done=Promise.resolve({stdout:'NERVLET_UPLOAD_V1\n0\n',stderr:'',exitCode:0});
      },
      bytesTransferred:0,async sendBytes(bytes,offset=0){entry.writes++;entry.sent=Array.from(bytes.slice(offset));if(config.writeError)throw Error(config.writeError);},
      async finishInput(){entry.eof++;if(config.eofError)throw Error(config.eofError);},close(){entry.closed++;}
    };return channel;
  };
  const context={resourceManager:{async getRawFileContent(asset){resourceReads.push(asset);if(options.missing)throw Error('missing');return new TextEncoder().encode(JSON.stringify(options.manifest||manifest));},
    getRawFdSync(asset){rawOpens.push(asset);if(options.rawMissing)throw Error('missing');return {fd:1,offset:0,length:options.rawLength??3};},
    closeRawFdSync(asset){rawCloses.push(asset);}}};
  return {bootstrap:new RemoteBootstrap(context,factory,text=>progress.push(text),options.cache,(stage,elapsedMs)=>{timings.push({stage,elapsedMs});options.timing?.(stage,elapsedMs);},options.cancelled,options.scope??'task'),calls,channels,rawOpens,rawCloses,timers,resourceReads,timings,progress};
}
const probe='banner\nNERVLET_PROBE_V3\n/Users/test\nDarwin\narm64\n14.5\n-\n-\n';
for (const architecture of ['aarch64', 'arm64']) test('Linux ' + architecture + ' selects and caches the ARM64 runtime', async () => {
  const armTarget = {...target, platform:'linux-arm64'};
  const armProbe = 'banner\nNERVLET_PROBE_V3\n/home/test\nLinux\n' + architecture + '\n6.1.0-18-arm64\nglibc 2.36\n-\n';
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
  assert.throws(()=>parseRemoteProbe(probe.replace('arm64','x86_64')),{message:zh('agent_unsupported_platform','Darwin','x86_64')});
  assert.throws(()=>parseRemoteProbe('NERVLET_PROBE_V3\nrelative\nLinux\nx86_64\n5.15.0\nglibc 2.36\n-'),/目录无效/);
  assert.throws(()=>parseRemoteProbe('NERVLET_PROBE_V3\n/home/a\nextra\nLinux\nx86_64\n5.15.0\nglibc 2.36\n-'),/目录无效/);
});
test('native HarmonyOS is probed over SSH but never falls back to the glibc ARM64 runtime', async () => {
  const h = harness([{stdout:'NERVLET_PROBE_V3\n/home/fixture\nHarmonyOS\naarch64\n6.6.0\n-\n-\n'}],
    {manifest:{...manifest, targets:[{...target, platform:'linux-arm64'}]}});
  const hishell = {...host, hostname:'127.0.0.1', port:8022, username:'ohos', localEnvironment:'hishell'};
  await assert.rejects(h.bootstrap.prepare(hishell), {message:zh('agent_missing_platform_runtime','openharmony-arm64')});
  assert.equal(h.calls.length, 1);
  assert.equal(h.calls[0].command.includes('NERVLET_PROBE_V3'), true);
  assert.equal(h.rawOpens.length, 0);
});
test('HiShell uses its own archive, private paths and the verified system Node', async () => {
  const platform = 'openharmony-arm64';
  const targetNative = {...target, platform, asset:'remote/nervlet-remote-0.1.0-openharmony-arm64-aaaaaaaaaaaa.tar.xz'};
  const nativeProbe = 'NERVLET_PROBE_V3\n/storage/Users/currentUser\nHarmonyOS\naarch64\nHongMeng Kernel 1.13.0\n-\n-\n';
  assert.equal(parseRemoteProbe(nativeProbe).platform, platform);
  for (const [missing, error] of [['hishell-node','agent_hishell_native_node_required'],['hishell-storage','agent_hishell_private_storage_required']]) {
    assert.throws(() => parseRemoteProbe(nativeProbe.replace(/-\n$/,missing+'\n'), false), {message:zh(error)});
  }
  const h = harness([{stdout:nativeProbe},{},{},{},{}], {manifest:{...manifest, targets:[targetNative]}});
  const installation = await h.bootstrap.prepare({...host, localEnvironment:'hishell'});
  assert.match(h.calls.find(c=>c.upload).upload, /^\/data\/storage\/el2\/base\/files\/\.agentgo\/remote\/incoming\//);
  assert.match(installation.command, /TMPDIR=.*\/data\/storage\/el2\/base\/cache/);
  assert.match(installation.command, /\.harmonybrew\/bin\/node/);
  assert.doesNotMatch(installation.command, /versions\/[^ ]+\/bin\/node/);
  assert.equal(installation.cacheRecord, undefined);
  const install = h.calls.at(-1).command;
  assert.match(install,/\.harmonybrew\/bin\/node/); assert.match(install,/\.ready/);
  assert.equal(spawnSync('/bin/sh',['-n'],{input:install}).status,0);
  assert.equal(spawnSync('/bin/sh',['-n'],{input:api.REMOTE_PROBE_SCRIPT}).status,0);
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
  assert.ok(script.indexOf('actualVersion=')<script.indexOf(' > '+remoteShellQuote(stage+'/.ready')));assert.ok(script.indexOf('actualVersion=')<script.indexOf('if ! mv '));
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
    const archive=path.join(base,"incoming's file.tar.xz");const made=spawnSync('/usr/bin/tar',['-cJf',archive,'-C',payload,'bin','packages'],{encoding:'utf8'});assert.equal(made.status,0,made.stderr);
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
 for (const legacyVersion of ['0.1.5','0.1.6','0.1.8','0.1.24','0.1.25','0.1.32','0.1.34','0.1.48','0.1.50']) {
  const cache=cacheHarness(cachedRecord({version:legacyVersion}));
  const h=harness([{stdout:probe},{stdout:target.sha256}],{cache,manifest:{...manifest,version:REMOTE_VERSION}});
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
  assert.deepEqual(h.timings.map(item=>item.stage),['manifest','probe','marker','directories','upload']);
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
    const copied=spawnSync('/usr/bin/tar',['-xJf',f.archive,'-C',f.destination],{encoding:'utf8'});assert.equal(copied.status,0,copied.stderr);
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
    const archive=path.join(base,'incoming',"owned'partial.tar.xz");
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
  const h=harness([{stdout:probe},{stdout:target.sha256}],{environment:scope,cache:{get(){return record;}}});
  const prepared=await h.bootstrap.prepare(host),cached=await h.bootstrap.cached(host);
  assert.equal(cached.command,prepared.command);
  assert.ok(cached.command.includes(scope.remoteAppDirectory('/Users/test')+'/remote/data'));
  assert.ok(cached.command.includes('--environment '+scope.REMOTE_ENVIRONMENT));
  if(scope===dev)assert.ok(!cached.command.includes('/.agentgo/'));
 }
});

test('uploads stream the bundled archive and release its descriptor once',async()=>{
 const h=harness([{stdout:probe},{},{},{},{}]);await h.bootstrap.prepare(host);
 assert.deepEqual(h.rawOpens,[target.asset]);assert.deepEqual(h.rawCloses,[target.asset]);
 assert.deepEqual(h.channels[3].sent,[1,2,3]);assert.ok(h.calls[2].command.includes('.tar.xz'));
 assert.ok(h.calls[4].command.includes('tar -xJf'));assert.deepEqual(h.resourceReads,['remote/manifest.json']);
});
test('a missing or truncated bundled archive never opens an upload or runs extraction',async()=>{
 for(const options of [{rawMissing:true},{rawLength:2}]) {
  const h=harness([{stdout:probe},{},{}],options);
  await assert.rejects(h.bootstrap.prepare(host),{message:zh('agent_missing_platform_runtime','darwin-arm64')});
  assert.equal(h.calls.filter(call=>call.upload).length,0);assert.ok(!h.calls.some(call=>call.command.includes('actualVersion=')));
  assert.equal(h.rawCloses.length,options.rawLength?1:0);
 }
});
test('manifests accept only bundled xz archives',()=>{
 for(const asset of ['remote/nervlet-remote-0.1.0-darwin-arm64-aaaaaaaaaaaa.tar.gz','remote/../escape.tar.xz','remote/other.tar.xz'])
  assert.throws(()=>selectRemoteTarget({...manifest,targets:[{...target,asset}]},target.platform),/校验信息无效/);
 assert.throws(()=>selectRemoteTarget({...manifest,format:2},target.platform),/清单无效/);
 assert.throws(()=>selectRemoteTarget(manifest,'linux-x64'),{message:zh('agent_missing_platform_runtime','linux-x64')});
});
test('probe rejects old macOS, old kernels, musl, old glibc and missing archive tools with actionable messages',()=>{
 const linux=(libc,missing='-',kernel='5.15.0-91-generic')=>'NERVLET_PROBE_V3\n/home/a\nLinux\nx86_64\n'+kernel+'\n'+libc+'\n'+missing+'\n';
 const mac=version=>'NERVLET_PROBE_V3\n/Users/a\nDarwin\narm64\n'+version+'\n-\n-\n';
 for(const version of ['12','12.7.4','15.1'])assert.equal(parseRemoteProbe(mac(version)).platform,'darwin-arm64');
 for(const version of ['11.7.10','unknown'])assert.throws(()=>parseRemoteProbe(mac(version)),{message:zh('agent_unsupported_macos_version',version)});
 for(const kernel of ['4.18.0-553.el8_10.x86_64','5.15.153.1-microsoft-standard-WSL2','10.0'])assert.equal(parseRemoteProbe(linux('glibc 2.28','-',kernel)).platform,'linux-x64');
 for(const kernel of ['4.15.0-213-generic','3.10.0'])assert.throws(()=>parseRemoteProbe(linux('glibc 2.36','-',kernel)),{message:zh('agent_unsupported_linux_kernel',kernel)});
 assert.equal(parseRemoteProbe(linux('glibc 2.28')).platform,'linux-x64');assert.equal(parseRemoteProbe(linux('glibc 3.0')).platform,'linux-x64');
 for(const libc of ['musl','unknown','glibc 2.17'])
  assert.throws(()=>parseRemoteProbe(linux(libc)),{message:zh('agent_unsupported_linux_libc',libc)});
 assert.throws(()=>parseRemoteProbe(linux('glibc 2.36','xz sha256sum')),{message:zh('agent_remote_missing_tools','xz, sha256sum')});
});
test('discovery selects a verified installed bridge without opening or transferring any bundled archive', async () => {
 const listing='AGENTGO_DISCOVERY_V1\n0.0.9-darwin-arm64-'+ 'b'.repeat(12)+'\n'+'b'.repeat(64)+'\n';
 const h=harness([{stdout:probe},{stdout:listing}]);const result=await h.bootstrap.discover(host);
 assert.equal(result.probeOnly,true);assert.equal(result.version,manifest.version);assert.equal(result.startCommand,undefined);
 assert.match(result.command,/ -e /);assert.match(result.command,/0\.0\.9-darwin-arm64/);
 assert.equal(result.cacheRecord,undefined);assert.equal(h.rawOpens.length,0);assert.equal(h.calls.length,2);
});
test('discovery orders releases numerically and can start an installed newer release without staging the older App payload', async () => {
 const listing='AGENTGO_DISCOVERY_V1\n0.1.9-darwin-arm64-'+ 'b'.repeat(12)+'\n'+'b'.repeat(64)+
  '\n0.1.10-darwin-arm64-'+ 'c'.repeat(12)+'\n'+'c'.repeat(64)+'\n';
 const h=harness([{stdout:probe},{stdout:listing}]);const result=await h.bootstrap.discover(host);
 assert.match(result.command,/0\.1\.10-darwin-arm64/);assert.match(result.startCommand,/cli\.mjs/);
 assert.equal(h.rawOpens.length,0);assert.equal(h.calls.length,2);
});
test('missing installer tools do not block reuse, but preparation still validates them using the same probe', async () => {
 const missing=probe.replace('\n-\n-\n','\n-\nxz shasum\n');
 const h=harness([{stdout:missing},{stdout:'AGENTGO_DISCOVERY_V1'}]);
 assert.equal(await h.bootstrap.discover(host),undefined);
 await assert.rejects(h.bootstrap.prepare(host),{message:zh('agent_remote_missing_tools','xz, shasum')});
 assert.equal(h.calls.length,2);assert.equal(h.rawOpens.length,0);
});
test('discovery shell treats paths as data, ignores symlinked directories and never runs installed CLI code', async () => {
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'agentgo-discovery-'));
 try {
  const base=path.join(root,"cache' $(printf wrong)"),directory=remoteVersionDirectory(base,manifest.version,target);
  await fs.mkdir(path.join(directory,'bin'),{recursive:true});await fs.mkdir(path.join(directory,'packages/remote/src'),{recursive:true});
  await fs.writeFile(path.join(directory,'bin/node'),'#!/bin/sh\nexit 66\n',{mode:0o700});
  await fs.writeFile(path.join(directory,'packages/remote/src/cli.mjs'),'throw new Error("Legacy SDK must not be loaded")');
  await fs.writeFile(path.join(directory,'.ready'),target.sha256);
  await fs.symlink(directory,path.join(base,'versions','9.0.0-darwin-arm64-'+ 'b'.repeat(12)),'dir');
  const result=spawnSync('/bin/sh',['-c',api.remoteDiscoveryScript(base,target.platform)],{encoding:'utf8'});
  assert.equal(result.status,0,result.stderr);assert.equal(api.parseRemoteDiscovery(result.stdout,target.platform).version,manifest.version);
  assert.equal(spawnSync('/bin/sh',['-n'],{input:api.remoteExistingBridgeCommand(directory,base,target.sha256),encoding:'utf8'}).status,0);
 } finally {await fs.rm(root,{recursive:true,force:true});}
});
test('read-only Node transport against a missing service never creates daemon data or starts a runtime', async () => {
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'agentgo-probe-only-'));
 try {
  const result=spawnSync(process.execPath,['-e',api.EXISTING_REMOTE_BRIDGE,path.join(root,'absent-data')],{encoding:'utf8'});
  assert.equal(result.status,api.REMOTE_SERVICE_MISSING_EXIT_CODE,result.stderr);
  assert.equal(result.stderr.trim(),api.REMOTE_SERVICE_MISSING_SENTINEL);assert.deepEqual(await fs.readdir(root),[]);
 } finally {await fs.rm(root,{recursive:true,force:true});}
});
test('concurrent publication waits for the other install lock instead of failing or uploading a second time', async () => {
 const h=harness([{stdout:probe},{},{},{},{exitCode:75,stderr:'other installer'},{}],{timers:true});
 const pending=h.bootstrap.prepare(host);for(let i=0;i<150;i++)await Promise.resolve();
 assert.equal(h.calls.length,5);h.timers.at(-1)();const result=await pending;
 assert.equal(result.version,manifest.version);assert.equal(h.calls.length,6);assert.equal(h.rawOpens.length,1);
 assert.equal(h.calls.filter(call=>call.upload).length,1);
});
test('cancellation while waiting for another installer cannot publish or remove its lock', async () => {
 let cancelled=false;const h=harness([{stdout:probe},{},{},{},{exitCode:75}],{timers:true,cancelled:()=>cancelled});
 const pending=h.bootstrap.prepare(host);for(let i=0;i<150;i++)await Promise.resolve();
 cancelled=true;h.timers.at(-1)();await assert.rejects(pending,/暂停/);assert.equal(h.calls.length,5);
});
test('probe script reports Rosetta shells as Apple silicon and lists missing Linux tools',async()=>{
 const base=await fs.mkdtemp(path.join(os.tmpdir(),'agentgo-probe-'));
 try{
  const bin=path.join(base,'bin');await fs.mkdir(bin);
  const tool=(name,body)=>fs.writeFile(path.join(bin,name),'#!/bin/sh\n'+body+'\n',{mode:0o700});
  const run=async(system,machine,extra)=>{
   await fs.rm(bin,{recursive:true,force:true});await fs.mkdir(bin);
   await tool('uname','case "$1" in -s) echo '+system+';; -r) echo 5.15.0;; *) echo '+machine+';; esac');
   for(const name of ['printf','test','echo','grep'])await fs.symlink(spawnSync('/bin/sh',['-c','command -v '+name],{encoding:'utf8'}).stdout.trim()||'/bin/'+name,path.join(bin,name)).catch(()=>{});
   await extra();
   const result=spawnSync('/bin/sh',['-c',api.REMOTE_PROBE_SCRIPT],{encoding:'utf8',env:{HOME:'/home/probe',PATH:bin}});
   assert.equal(result.status,0,result.stderr);return result.stdout;
  };
  const rosetta=await run('Darwin','x86_64',async()=>{await tool('sysctl','echo 1');await tool('sw_vers','echo 13.6');await tool('tar','');await tool('shasum','');});
  assert.equal(parseRemoteProbe(rosetta).platform,'darwin-arm64');
  const linux=await run('Linux','x86_64',async()=>{await tool('getconf','echo glibc 2.31');await tool('tar','');});
  assert.match(linux,/\n5\.15\.0\nglibc 2\.31\nxz sha256sum\n$/);
  assert.throws(()=>parseRemoteProbe(linux),{message:zh('agent_remote_missing_tools','xz, sha256sum')});
  const alpine=await run('Linux','aarch64',async()=>{await tool('getconf','exit 1');await tool('ldd','echo "musl libc (aarch64)"');await tool('tar','');await tool('xz','');await tool('sha256sum','');});
  assert.throws(()=>parseRemoteProbe(alpine),{message:zh('agent_unsupported_linux_libc','musl')});
 }finally{await fs.rm(base,{recursive:true,force:true});}
});
