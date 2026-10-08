import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { loadEts } from '../helpers/ets-loader.mjs';
const models = loadEts('entry/src/main/ets/core/linux/LinuxSandboxModels.ets');
const { LinuxSandboxService } = loadEts('entry/src/main/ets/core/linux/LinuxSandboxService.ets', { './LinuxSandboxModels': models });
const commands = loadEts('entry/src/main/ets/core/linux/LinuxGuestCommands.ets', { './LinuxSandboxModels': models });
const { linuxOutputPage } = loadEts('entry/src/main/ets/core/linux/LinuxOutput.ets');
const copy = value => JSON.parse(JSON.stringify(value));
const tick = () => new Promise(resolve => setImmediate(resolve));
function fixture(saved) {
  let disk = saved && copy(saved), failed = false, count = 0, release;
  const starts = [], pauses = [], cancelled = [];
  const backend = { installed: () => true, running: () => true, prepare: async () => {}, start: async job => { starts.push(copy(job)); },
    read: async (_job, offset) => ({status:'running', output:'x', nextOffset:offset+1, size:10}),
    cancel: async job => { cancelled.push(job.id); }, pause: async value => { pauses.push(value); } };
  const persistence = { load: () => disk && copy(disk), save(value) { if (failed) throw Error('disk full'); disk = copy(value); } };
  const service = new LinuxSandboxService(backend, persistence, () => `00000000-0000-0000-0000-${String(++count).padStart(12,'0')}`, () => {});
  return { service, backend, persistence, starts, pauses, cancelled, disk: () => copy(disk), failSave: () => { failed = true; },
    holdBoot() { backend.prepare = () => new Promise(resolve => { release = resolve; }); }, release: () => release() };
}
test('default enabled, lazy boot, stable receipt prevents duplicate side effects', async () => {
  const h = fixture(); assert.equal(h.service.snapshot().enabled, true); assert.equal(h.starts.length, 0);
  const a = h.service.submit('session-a','operation-1','printf hi');
  const b = h.service.submit('session-a','operation-1','printf hi'); assert.equal(a.id, b.id);
  assert.throws(() => h.service.submit('session-a','operation-1','touch another'), /不一致/);
  await tick(); assert.equal(h.starts.length, 1);
  h.backend.read = async () => ({status:'completed', output:'hi', nextOffset:2, size:2, exitCode:0});
  assert.equal((await h.service.read('session-a',a.id)).status, 'completed');
  assert.equal(h.disk().jobs[0].status, 'completed');
});
test('lost guest launch response becomes interrupted and never resubmits', async () => {
  const h=fixture();h.backend.start=async job=>{h.starts.push(job);throw Error('connection lost');};
  const job=h.service.submit('a','op','touch /workspace/result');await tick();
  assert.equal(h.disk().jobs[0].status,'interrupted');
  h.service.submit('a','op','touch /workspace/result');await tick();assert.equal(h.starts.length,1);
});
test('app restart preserves files and receipts while interrupting old processes', async () => {
  const h=fixture();const job=h.service.submit('a','op','sleep 300');await tick();
  const restored=fixture(h.disk());assert.equal(restored.service.list('a')[0].status,'interrupted');
  assert.equal(restored.service.submit('a','op','sleep 300').id,job.id);await tick();assert.equal(restored.starts.length,0);
});
test('persistence failure cannot accept or launch a command', async () => {
  const h=fixture();h.failSave();assert.throws(()=>h.service.submit('a','op','touch important'),/disk full/);
  await tick();assert.equal(h.starts.length,0);assert.equal(h.service.list('a').length,0);
});
test('cancelling during preparation prevents launch, and sessions cannot read each other jobs', async () => {
  const h=fixture();h.holdBoot();const job=h.service.submit('a','op','sleep 300');
  await assert.rejects(h.service.read('b',job.id),/当前会话/);
  await h.service.cancel('a',job.id);h.release();await tick();assert.equal(h.starts.length,0);
  assert.equal(h.service.list('a')[0].status,'cancelled');
});
test('disable and background pause retain state, stale revisions cannot overwrite the switch', async () => {
  const h=fixture();await h.service.setEnabled(false,0);assert.throws(()=>h.service.submit('a','o','true'),/关闭/);
  await assert.rejects(h.service.setEnabled(true,0),/已更新/);assert.equal(h.service.snapshot().enabled,false);
  await h.service.setEnabled(true,1);h.service.setAllowed(false);assert.throws(()=>h.service.submit('a','o','true'),/暂停/);
  h.service.setAllowed(true);assert.equal(h.service.snapshot().enabled,true);assert.equal(h.service.snapshot().revision,2);
});
test('bounded concurrency, output and directories reject invalid input before side effects', async () => {
  const h=fixture();h.holdBoot();
  assert.throws(()=>h.service.submit('a','x','true','relative'),/绝对/);
  assert.throws(()=>h.service.submit('a','x','true','/workspace',3601),/限时/);
  for(let i=0;i<4;i++)h.service.submit('a','op'+i,'sleep 1');
  assert.throws(()=>h.service.submit('a','extra','sleep 1'),/最多/);
  await assert.rejects(h.service.read('a',h.service.list('a')[0].id,-1),/分页/);
  for(const job of h.service.list('a'))await h.service.cancel('a',job.id);h.release();await tick();
});
test('guest command quoting cannot turn cwd or command text into launcher instructions', () => {
  assert.equal(models.linuxQuote("x'; touch /outside; '"), "'x'\"'\"'; touch /outside; '\"'\"''");
  assert.throws(()=>commands.linuxJobDirectory('../../anything'),/ID/);
  const script=commands.linuxStartCommand({id:'00000000-0000-0000-0000-000000000001',cwd:"/workspace/a'b",command:"printf '%s' '$HOME `whoami`'",timeoutSeconds:30});
  assert.ok(script.includes('setsid /bin/sh -c'));assert.ok(script.includes('head -c 1048576'));
  assert.ok(script.includes('mkdir /var/lib/agentgo/jobs/00000000-0000-0000-0000-000000000001'));
});
test('failed switch persistence rolls back guest pause and retains the enabled setting', async () => {
  const h=fixture();h.failSave();await assert.rejects(h.service.setEnabled(false,0),/disk full/);
  assert.equal(h.service.snapshot().enabled,true);assert.deepEqual(h.pauses,[true,false]);
});
test('foreground changes during disable cannot resume a disabled virtual machine', async () => {
  const h=fixture();let release;
  h.backend.pause=async paused=>{h.pauses.push(paused);if(h.pauses.length===1)await new Promise(resolve=>{release=resolve;});};
  const disabling=h.service.setEnabled(false);await tick();h.service.setAllowed(false);h.service.setAllowed(true);
  release();await disabling;await tick();assert.equal(h.service.snapshot().enabled,false);assert.equal(h.pauses.at(-1),true);
});
test('a lost guest process settles interrupted and a cancelled receipt stays cancelled', async () => {
  const h=fixture();const a=h.service.submit('a','a','sleep 2');await tick();
  h.backend.read=async()=>({status:'interrupted',output:'partial',nextOffset:7,size:7});
  await h.service.refresh();assert.equal(h.service.list('a')[0].status,'interrupted');
  assert.equal(h.service.snapshot().activeJobs,0);
  const b=h.service.submit('a','b','sleep 2');await tick();await h.service.cancel('a',b.id);
  h.backend.read=async()=>({status:'completed',output:'done',nextOffset:4,size:4,exitCode:0});
  assert.equal((await h.service.read('a',b.id)).status,'cancelled');
});
test('forget refuses active commands and only removes receipts from the selected conversation', async () => {
  const h=fixture();const a=h.service.submit('a','a','sleep 2'),b=h.service.submit('b','b','sleep 2');await tick();
  assert.throws(()=>h.service.forget('a'),/先停止/);await h.service.cancel('a',a.id);h.service.forget('a');
  assert.equal(h.service.list('a').length,0);assert.equal(h.service.list('b')[0].id,b.id);
});
test('cancel waits for in-flight launch, including an uncertain launch result', async () => {
  const h=fixture();let release;h.backend.start=()=>new Promise((_,reject)=>{release=()=>reject(Error('lost reply'));});
  const job=h.service.submit('a','start','sleep 10');await tick();
  const cancelling=h.service.cancel('a',job.id);await tick();assert.equal(h.cancelled.length,0);
  release();assert.equal((await cancelling).status,'cancelled');assert.deepEqual(h.cancelled,[job.id]);
});
test('commands accepted during a pending launch are started without another submission', async () => {
  const h=fixture();let release;
  h.backend.start=job=>{h.starts.push(job);return h.starts.length===1?new Promise(resolve=>{release=resolve;}):Promise.resolve();};
  const first=h.service.submit('a','first','sleep 1');await tick();
  const second=h.service.submit('a','second','printf second');await tick();assert.equal(h.starts.length,1);
  release();await tick();assert.deepEqual(h.starts.map(job=>job.id),[first.id,second.id]);
});
test('reading waits for launch acknowledgement before checking guest receipts', async () => {
  const h=fixture();let release,reads=0;h.backend.start=()=>new Promise(resolve=>{release=resolve;});
  h.backend.read=async()=>{reads++;return {status:'completed',output:'done',nextOffset:4,size:4,exitCode:0};};
  const job=h.service.submit('a','start','printf done');await tick();const reading=h.service.read('a',job.id);
  await tick();assert.equal(reads,0);release();assert.equal((await reading).status,'completed');assert.equal(reads,1);
});
test('an immediate read or cancel does not race with a scheduled launch in a warm guest', async () => {
  const h=fixture();h.service.install();await tick();let reads=0;h.backend.read=async()=>{reads++;return {status:'running',output:'',nextOffset:0,size:0};};
  const first=h.service.submit('a','read','printf a');const reading=h.service.read('a',first.id);
  assert.equal((await reading).status,'preparing');assert.equal(reads,0);await tick();
  const second=h.service.submit('a','cancel','printf b');await h.service.cancel('a',second.id);await tick();
  assert.equal(h.starts.length,1);assert.equal(h.starts[0].id,first.id);
});
test('completion between receipt and process checks remains completed', () => {
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-linux-race-'));
  try {
    fs.writeFileSync(path.join(dir,'runner'),'123');fs.writeFileSync(path.join(dir,'output'),'done');
    const job={id:'00000000-0000-0000-0000-000000000001'};
    const script=commands.linuxReadCommand(job,0,100).replaceAll(commands.linuxJobDirectory(job.id),dir);
    const result=execFileSync('/bin/sh',['-c',`kill() { printf '0\\n' > '${dir}/exit'; return 1; }\n${script}`],{encoding:'utf8'});
    assert.match(result,/^0\n\s*4\ndone$/);
  } finally { fs.rmSync(dir,{recursive:true,force:true}); }
});
test('storage failure after acceptance prevents launch and surfaces a recoverable error', async () => {
  const h=fixture();h.holdBoot();h.service.submit('a','accepted','touch important');h.failSave();
  h.release();await tick();assert.equal(h.starts.length,0);assert.equal(h.service.snapshot().state,'error');
  assert.match(h.service.snapshot().message,/disk full/);assert.equal(h.disk().jobs[0].status,'preparing');
});
test('an interrupted receipt can reconcile with guest evidence without submitting again', async () => {
  const h=fixture();h.backend.start=async()=>{throw Error('lost reply');};
  const job=h.service.submit('a','start','sleep 10');await tick();assert.equal(h.service.list('a')[0].status,'interrupted');
  h.backend.read=async()=>({status:'running',output:'partial',nextOffset:7,size:7});
  assert.equal((await h.service.read('a',job.id)).status,'running');assert.equal(h.service.snapshot().activeJobs,1);
});
test('repeated lost control replies stop polling without claiming command completion', async () => {
  const h=fixture();h.service.submit('a','op','sleep 10');await tick();
  h.backend.read=async()=>{throw Error('guest disconnected');};
  await h.service.refresh();await h.service.refresh();assert.equal(h.service.list('a')[0].status,'running');
  await h.service.refresh();assert.equal(h.service.list('a')[0].status,'interrupted');assert.equal(h.service.snapshot().activeJobs,0);
});
test('a stopped worker is not reported as ready', async () => {
  const h=fixture();h.service.install();await tick();assert.equal(h.service.snapshot().state,'ready');
  h.backend.running=()=>false;assert.equal(h.service.snapshot().state,'error');
});
test('output pagination preserves Chinese and emoji across byte boundaries', () => {
  const source='a中文🙂尾';const bytes=Buffer.from(source);let offset=0,result='';
  while(offset<bytes.length){const page=linuxOutputPage(bytes.subarray(offset,offset+5),2,false);assert.ok(page.length);result+=Buffer.from(page).toString('utf8');offset+=page.length;}
  assert.equal(result,source);assert.equal(offset,bytes.length);
});
test('an incomplete live character is deferred until its remaining bytes arrive', () => {
  const bytes=Buffer.from('a中');assert.equal(linuxOutputPage(bytes.subarray(0,3),3,true).length,1);
  assert.equal(Buffer.from(linuxOutputPage(bytes.subarray(1),1,true)).toString('utf8'),'中');
  assert.equal(linuxOutputPage(bytes.subarray(0,3),3,false).length,3);
});

function guestProcess(command, timeoutSeconds=5) {
  const root=fs.mkdtempSync('/tmp/agentgo-linux-process-');fs.mkdirSync(path.join(root,'bin'));
  fs.writeFileSync(path.join(root,'bin/setsid'),'#!/usr/bin/env python3\nimport os,sys\nos.setsid()\nos.execvp(sys.argv[1],sys.argv[1:])\n',{mode:0o700});
  fs.writeFileSync(path.join(root,'boot'),'test-boot\n');
  const job={id:'00000000-0000-0000-0000-000000000001',cwd:root,command,timeoutSeconds};
  const directory=path.join(root,'jobs',job.id),env={...process.env,PATH:path.join(root,'bin')+':'+process.env.PATH};
  const run=script=>execFileSync('/bin/sh',['-c',script.replaceAll('/var/lib/agentgo/jobs',path.join(root,'jobs')).replaceAll('/proc/sys/kernel/random/boot_id',path.join(root,'boot'))],{env,encoding:'utf8',timeout:10000});
  const start=()=>run(commands.linuxStartCommand(job));
  return {root,directory,start,async finish(){const deadline=Date.now()+10000;while(!fs.existsSync(path.join(directory,'exit'))){if(Date.now()>deadline)throw Error('Guest process did not finish');await new Promise(resolve=>setTimeout(resolve,50));}return Number(fs.readFileSync(path.join(directory,'exit'),'utf8'));},
    cleanup(){for(const name of ['pid','watchdog','runner']){try{const pid=Number(fs.readFileSync(path.join(directory,name),'utf8'));if(pid>1)process.kill(-pid,'SIGKILL');}catch{}}fs.rmSync(root,{recursive:true,force:true});}};
}
test('guest supervisor preserves output and exit codes without replaying an existing receipt', async () => {
  const h=guestProcess('printf x >> count; printf done; exit 7');
  try{h.start();assert.equal(await h.finish(),7);h.start();assert.equal(fs.readFileSync(path.join(h.root,'count'),'utf8'),'x');assert.equal(fs.readFileSync(path.join(h.directory,'output'),'utf8'),'done');}finally{h.cleanup();}
});
test('guest deadline kills a pipeline including a child that ignores TERM', async () => {
  const h=guestProcess('(trap "" TERM; sleep 4; printf leaked > leaked) & wait',1);
  try{h.start();assert.equal(await h.finish(),124);await new Promise(resolve=>setTimeout(resolve,2500));assert.equal(fs.existsSync(path.join(h.root,'leaked')),false);}finally{h.cleanup();}
});
test('completed jobs stop background children that closed their output', async () => {
  const h=guestProcess('(sleep 4; printf leaked > leaked) >/dev/null 2>&1 & printf done');
  try{h.start();assert.equal(await h.finish(),0);await new Promise(resolve=>setTimeout(resolve,3500));assert.equal(fs.existsSync(path.join(h.root,'leaked')),false);}finally{h.cleanup();}
});
