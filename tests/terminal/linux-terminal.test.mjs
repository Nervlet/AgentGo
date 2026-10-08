import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {execFileSync, spawnSync} from 'node:child_process';
import {loadEts} from '../helpers/ets-loader.mjs';
const base = 'entry/src/main/ets/';
const models = loadEts(base + 'core/linux/LinuxSandboxModels.ets');
const commands = loadEts(base + 'core/linux/LinuxTerminalCommands.ets', {'./LinuxSandboxModels':models});
const util = {
  generateRandomUUID: (() => { let n = 0; return () => 'terminal-' + ++n; })(),
  Base64Helper: class { encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); } decodeSync(text) { return new Uint8Array(Buffer.from(text,'base64')); } },
  TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text); } },
  TextDecoder: class { static create(...args) { return new this(...args); } constructor() { this.decoder = new TextDecoder(); } decodeToString(bytes) { return this.decoder.decode(bytes); } }
};
const tick = () => new Promise(resolve => setImmediate(resolve));
function fixture() {
  let available = true, prepare = async()=>{}, launch = async()=>({exitCode:0}), stopCode = 0, sequence = 0;
  const sockets = new Map(), leases = new Set(), pendingTimers = new Map(), intervals = new Map(), calls = [], writes = [];
  const vm = {terminalPath:slot=>'/socket/' + slot, shell:async command=>{
    calls.push(command); if (!available) throw Error('paused');
    if(command.startsWith('start ')) return launch();
    return {exitCode:command.startsWith('stop ')?stopCode:0,bytes:new Uint8Array()};
  }};
  const runtime = {service:()=>({prepare:()=>prepare(),available:()=>available}),vm:()=>vm,
    retain:(id,active)=>active?leases.add(id):leases.delete(id)};
  const native = {
    terminalOpen:socket=>{const handle=++sequence;sockets.set(handle,{socket,frames:[]});return handle;},
    terminalPoll:handle=>({output:sockets.get(handle).frames.shift()??new ArrayBuffer(0),closed:false}),
    terminalWrite:(handle,bytes)=>{writes.push(Buffer.from(bytes).toString());return sockets.has(handle);},
    terminalClose:handle=>sockets.delete(handle)
  };
  const api = loadEts(base+'core/linux/LinuxTerminalManager.ets', {
    '@kit.ArkTS':{util},'libagentgo_linux.so':{default:native},'./LinuxSandboxRuntime':{LinuxSandboxRuntime:runtime},
    './LinuxTerminalCommands':{terminalRecord:token=>'/record/'+token,terminalStartCommand:(token,slot)=>`start ${token} ${slot}`,
      terminalStopCommand:token=>'stop '+token,terminalResizeCommand:(slot,cols,rows)=>`resize ${slot} ${cols} ${rows}`,terminalStatusCommand:()=> 'status'}
  },{Date:class extends Date{static now(){return 0;}},setTimeout:fn=>{const id=++sequence;pendingTimers.set(id,fn);return id;},clearTimeout:id=>pendingTimers.delete(id),
    setInterval:fn=>{const id=++sequence;intervals.set(id,fn);return id;},clearInterval:id=>intervals.delete(id)});
  return {manager:new api.LinuxTerminalManager(),sockets,leases,calls,writes,
    available:value=>{available=value;},stopCode:value=>{stopCode=value;},prepare:fn=>{prepare=fn;},launch:fn=>{launch=fn;},
    poll:()=>intervals.forEach(fn=>fn()),timers:()=>{const timers=[...pendingTimers.values()];pendingTimers.clear();timers.forEach(fn=>fn());},
    output:bytes=>{sockets.values().next().value.frames.push(Uint8Array.from(bytes).buffer);}};
}
test('interactive output survives view detach, input is blocked while paused, and pending geometry resumes', async()=>{
  const h=fixture(),m=h.manager;await m.connect('a','/workspace');h.timers();await tick();
  const chunks=[];const listener=(_state,output)=>{if(output)chunks.push(output);};m.subscribe('a',listener);
  h.output(Buffer.from('hello 中文\r\n'));h.poll();assert.equal(Buffer.from(chunks.join(''),'base64').toString(),'hello 中文\r\n');
  m.unsubscribe('a',listener);m.setViewVisible('a',false);h.output(Buffer.from('hidden output'));h.poll();assert.equal(m.history('a').length,2);
  h.available(false);h.poll();assert.equal(m.state('a').phase,'paused');assert.equal(m.write('a','blocked'),false);
  m.resize('a',120,35);h.timers();const before=h.calls.length;
  h.available(true);h.poll();h.timers();await tick();assert.equal(m.state('a').phase,'ready');
  assert.ok(h.calls.slice(before).includes('resize 0 120 35'));assert.equal(m.write('a','\x03'),true);assert.deepEqual(h.writes,['\x03']);
  await m.close('a');assert.equal(h.sockets.size,0);assert.equal(h.leases.size,0);
});
test('closing during Linux preparation never creates a shell', async()=>{
  const h=fixture();let release;h.prepare(()=>new Promise(resolve=>{release=resolve;}));
  const opening=h.manager.connect('a','/workspace');const closing=h.manager.close('a');await closing;assert.equal(h.manager.hasSession('a'),false);release();await opening;
  assert.equal(h.sockets.size,0);assert.equal(h.leases.size,0);assert.equal(h.calls.length,0);assert.equal(h.manager.hasSession('a'),false);
});
test('closing during launch waits for acknowledgement and failed stop keeps the console reserved', async()=>{
  const h=fixture();let release;h.launch(()=>new Promise(resolve=>{release=resolve;}));
  const opening=h.manager.connect('a','/workspace');await tick();const closing=h.manager.close('a');await tick();
  assert.equal(h.calls.some(command=>command.startsWith('stop ')),false);
  h.stopCode(1);release({exitCode:0});await opening;await assert.rejects(closing,/仍未关闭/);
  assert.equal(h.sockets.size,1);assert.equal(h.manager.hasSession('a'),true);
  h.stopCode(0);await h.manager.close('a');assert.equal(h.sockets.size,0);assert.equal(h.leases.size,0);
});
test('eight independent consoles are bounded and closing one permits reuse without discarding other histories', async()=>{
  const h=fixture();for(let i=0;i<8;i++)await h.manager.connect('t'+i,'/workspace');
  await h.manager.connect('extra','/workspace');assert.equal(h.manager.state('extra').phase,'error');assert.equal(h.sockets.size,8);assert.equal(h.leases.size,8);
  await h.manager.close('t3');await h.manager.connect('extra','/workspace');assert.equal(h.manager.state('extra').phase,'ready');assert.equal(h.sockets.size,8);
  for(const id of ['t0','t1','t2','t4','t5','t6','t7','extra'])await h.manager.close(id);assert.equal(h.leases.size,0);
});
test('bounded terminal history retains newest complete chunks',async()=>{
  const h=fixture();await h.manager.connect('a','/workspace');
  for(let i=0;i<30;i++){h.output(Buffer.alloc(65536,i));h.poll();}
  const history=h.manager.history('a');assert.ok(history.reduce((n,text)=>n+text.length,0)<=1400000);
  assert.equal(Buffer.from(history.at(-1),'base64')[0],29);await h.manager.close('a');
});
test('terminal reads decode streaming UTF-8 across base64 chunks for both backends',()=>{
  const bytes=Buffer.from('中🙂\r\n'),history=[bytes.subarray(0,2),bytes.subarray(2,5),bytes.subarray(5)].map(part=>part.toString('base64'));
  const manager={history:()=>history},api=loadEts(base+'core/workspace/TerminalRuntime.ets',{'@kit.ArkTS':{util},
    '../ssh/SshRuntime':{SshRuntime:{manager:()=>manager}},'../linux/LinuxTerminalManager':{LinuxTerminalManager:class{history(){return history;}}}});
  assert.equal(api.TerminalRuntime.read('a'),'中🙂\r\n');assert.equal(api.TerminalRuntime.read('b',{id:'ssh'}),'中🙂\r\n');
});
test('terminal command inputs cannot escape shell quoting or select invalid consoles',()=>{
  for(const value of ['../x','x;reboot',''])assert.throws(()=>commands.terminalRecord(value));
  for(const value of [-1,8,1.5])assert.throws(()=>commands.terminalStartCommand('a',value,'/workspace',80,24));
  assert.throws(()=>commands.terminalStartCommand('a',0,'/workspace',0,24));
  const start=commands.terminalStartCommand('a',0,"/workspace/a'; touch /unexpected; '",80,24);
  assert.doesNotThrow(()=>execFileSync('/bin/sh',['-n'],{input:start}));
  const config=execFileSync('/bin/sh',['-c',models.LINUX_WORKSPACE_ENV+'git config --get-all safe.directory'],{encoding:'utf8',env:{...process.env,GIT_CONFIG_GLOBAL:'/dev/null',GIT_CONFIG_SYSTEM:'/dev/null'}});
  assert.equal(config,'/workspace\n/workspace/*\n');
});
function stopFixture(t){
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-tty-stop-'));t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
  const record=path.join(dir,'records','token'),proc=path.join(dir,'proc');fs.mkdirSync(record,{recursive:true});fs.mkdirSync(proc);
  const stat=(pid,sid,birth)=>{const fields=Array(20).fill('0');fields[0]='S';fields[1]='1';fields[2]=String(pid);fields[3]=String(sid);fields[19]=String(birth);return `${pid} (sh) ${fields.join(' ')}\n`;};
  const add=(pid,sid,birth)=>{fs.mkdirSync(path.join(proc,String(pid)),{recursive:true});fs.writeFileSync(path.join(proc,String(pid),'stat'),stat(pid,sid,birth));};
  const run=()=>spawnSync('/bin/sh',['-c',`kill() { printf '%s\\n' "$2" >> '${dir}/killed'; rm -f '${proc}/'"$2"/stat; }\nsleep() { :; }\n`+
    commands.terminalStopCommand('token').replaceAll('/run/agentgo-terminals',path.join(dir,'records')).replaceAll('/proc',proc)],{encoding:'utf8'});
  return {dir,record,stat,add,run};
}
test('terminal close kills all job groups in its session while preserving unrelated processes',t=>{
  const h=stopFixture(t);h.add(400001,400001,123);h.add(400002,400001,124);h.add(400003,400003,125);
  fs.writeFileSync(path.join(h.record,'pid'),'400001');fs.writeFileSync(path.join(h.record,'birth'),h.stat(400001,400001,123));
  const result=h.run();assert.equal(result.status,0,result.stderr);assert.deepEqual(fs.readFileSync(path.join(h.dir,'killed'),'utf8').trim().split('\n').sort(),['400001','400002']);
  assert.equal(fs.existsSync(h.record),false);assert.ok(fs.existsSync(path.join(h.dir,'proc','400003','stat')));
});
test('an unacknowledged launch or reused leader PID cannot be treated as a stopped console',t=>{
  const h=stopFixture(t);assert.equal(h.run().status,1);assert.ok(fs.existsSync(h.record));
  h.add(400001,400001,456);fs.writeFileSync(path.join(h.record,'pid'),'400001');fs.writeFileSync(path.join(h.record,'birth'),h.stat(400001,400001,123));
  assert.equal(h.run().status,1);assert.equal(fs.existsSync(path.join(h.dir,'killed')),false);assert.ok(fs.existsSync(h.record));
});

test('retry after a failed stop first closes the retained console before opening another shell',async()=>{
  const h=fixture();await h.manager.connect('a','/workspace');h.stopCode(1);await assert.rejects(h.manager.close('a'));
  h.stopCode(0);const before=h.calls.length;await h.manager.connect('a','/workspace');
  assert.equal(h.manager.state('a').phase,'ready');assert.equal(h.sockets.size,1);
  assert.match(h.calls[before],/^stop /);assert.match(h.calls[before+1],/^start /);await h.manager.close('a');
});

test('local Git preserves NUL-delimited fields through the supported native decoder',async()=>{
  const value='/workspace/repo\0main\0 M 中文.txt\0',leases=new Set();
  const {LinuxWorkspaceConnection}=loadEts(base+'features/workspace/service/LinuxWorkspaceConnection.ets',{
    '@kit.ArkTS':{util},'../../../core/linux/LinuxSandboxModels':models,
    '../../../core/linux/LinuxSandboxRuntime':{LinuxSandboxRuntime:{retain:(key,active)=>active?leases.add(key):leases.delete(key),
      service:()=>({prepare:async()=>{}}),vm:()=>({shell:async()=>({exitCode:0,bytes:new TextEncoder().encode(value)})})}}
  });
  const result=await new LinuxWorkspaceConnection().run('git status');assert.equal(result.stdout,value);assert.equal(leases.size,0);
});
