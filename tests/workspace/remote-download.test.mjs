import { zh } from '../helpers/localization.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const {RemoteFileDownload,downloadPath,downloadName}=loadEts('entry/src/main/ets/features/workspace/service/RemoteFileDownload.ets');
const host={id:'host-a',hostname:'private-host',port:22,username:'me',authentication:'password'};
const defer=()=>{let resolve,reject;const promise=new Promise((a,b)=>{resolve=a;reject=b;});promise.catch(()=>{});return{promise,resolve,reject};};
const settle=()=>new Promise(setImmediate);
function setup(options={}){
 const events=[],calls=[],chunks=[],done=defer();let state,receive,writing=Promise.resolve();
 const file={async write(bytes){calls.push('write');if(options.write)await options.write(bytes);chunks.push(Buffer.from(bytes));},
  async finish(){calls.push('finish');return options.localSize??Buffer.concat(chunks).length;},
  async save(name,cancelled,copying){calls.push(['save',name]);if(options.pick)await options.pick();if(cancelled()||options.pickerCancel)return false;copying();if(options.saveError)throw Error('保存失败');return true;},
  async dispose(){calls.push('dispose');}};
 const channel={totalBytes:options.total??0,done:done.promise,async openDownload(...args){calls.push(['open',...args]);},
  drainOutput(){return writing.catch(()=>{});},close(){calls.push('close');done.reject(Error('channel closed'));},
  async trust(){calls.push('trust');},authenticate(...args){calls.push(['authenticate',...args]);},selectCredential(...args){calls.push(['select',...args]);},async useSaved(){calls.push('saved');}};
 const controller=new RemoteFileDownload(host,{async create(){calls.push('create');if(options.prepare)await options.prepare();return file;}},(onState,onBytes)=>{state=onState;receive=onBytes;return channel;});
 controller.subscribe(view=>events.push(view));
 return{controller,events,calls,channel,chunks,emit(value){state({phase:'ready',message:'ready',fingerprint:'f',keyType:'Ed25519',generation:1,...value});},
  send(bytes){writing=receive(new Uint8Array(bytes));return writing;},finish(code=0){done.resolve({exitCode:code,stdout:'',stderr:''});},fail(){done.reject(Error('network down'));}};
}
test('download paths are literal, reject traversal/NUL, and picker names are bounded',()=>{
 assert.equal(downloadPath('/work',"sub/空 格\n'$(touch nope).bin"),"/work/sub/空 格\n'$(touch nope).bin");
 assert.equal(downloadPath('/','a'),'/a');for(const [root,file] of [['','a'],['/work','../a'],['/work','/a'],['/work','a\0'],['/work','']])assert.throws(()=>downloadPath(root,file));
 assert.ok(!downloadName('folder/a\n?\\x.bin').match(/[\n?\\/]/));assert.ok(downloadName('中'.repeat(200)).length<=80);
});
for(const size of [0,3,256*1024+13])test(`complete original ${size}-byte file is staged, verified and saved, never preview text`,async()=>{
 const h=setup({total:size});const running=h.controller.start('/work','原始\n文件.bin');await settle();
 const bytes=Buffer.alloc(size);for(let i=0;i<size;i++)bytes[i]=i%256;
 for(let offset=0;offset<size;offset+=32768)await h.send(bytes.subarray(offset,offset+32768));h.finish();await running;
 assert.equal(h.controller.snapshot().phase,'complete');assert.equal(h.controller.snapshot().transferred,size);assert.deepEqual(Buffer.concat(h.chunks),bytes);
 assert.equal(h.calls.filter(c=>Array.isArray(c)&&c[0]==='open').length,1);assert.ok(h.calls.indexOf('finish')<h.calls.findIndex(c=>Array.isArray(c)&&c[0]==='save'));
 assert.equal(h.calls.at(-1),'dispose');assert.equal(h.controller.snapshot().busy,false);
});
test('duplicate starts are ignored; a cancelled trust/prepare cannot create a late SSH channel',async()=>{
 const wait=defer(),h=setup({prepare:()=>wait.promise});const one=h.controller.start('/work','a');await h.controller.start('/work','b');
 h.controller.cancel();wait.resolve();await one;assert.equal(h.calls.filter(c=>c==='create').length,1);assert.ok(!h.calls.some(c=>Array.isArray(c)&&c[0]==='open'));
 assert.equal(h.controller.snapshot().phase,'cancelled');assert.equal(h.calls.at(-1),'dispose');
});
test('cancel waits for an in-flight write before deleting temporary files and never opens the picker',async()=>{
 const wait=defer(),h=setup({total:3,write:()=>wait.promise});const running=h.controller.start('/work','a');await settle();
 const writing=h.send([0,255,1]);writing.catch(()=>{});h.controller.cancel();await settle();assert.ok(!h.calls.includes('dispose'));
 wait.resolve();await running;assert.equal(h.calls.at(-1),'dispose');assert.equal(h.controller.snapshot().phase,'cancelled');assert.ok(!h.calls.some(c=>Array.isArray(c)&&c[0]==='save'));
});
test('truncated, failed, and changed-size downloads never export a partial file',async()=>{
 for(const options of [{total:4},{total:3,localSize:2},{total:-1},{total:3,exit:1},{total:3,network:true}]){
  const h=setup(options),running=h.controller.start('/work','file');await settle();await h.send([0,255,1]);options.network?h.fail():h.finish(options.exit??0);await running;
  assert.equal(h.controller.snapshot().phase,'error');assert.ok(!h.calls.some(c=>Array.isArray(c)&&c[0]==='save'));assert.equal(h.calls.at(-1),'dispose');
 }
});
test('picker cancellation cleans staged data; background pause does not cancel the system save dialog',async()=>{
 const wait=defer(),h=setup({total:0,pick:()=>wait.promise,pickerCancel:true});const running=h.controller.start('/work','empty');await settle();h.finish();await settle();
 assert.equal(h.controller.snapshot().phase,'choosing');h.controller.cancel();wait.resolve();await running;
 assert.equal(h.controller.snapshot().phase,'cancelled');assert.equal(h.controller.snapshot().message,zh('workspace_save_cancelled_2'));assert.equal(h.calls.at(-1),'dispose');
});
test('dispose while the picker is open prevents a late copy, and external snapshots cannot mutate state',async()=>{
 const wait=defer(),h=setup({total:0,pick:()=>wait.promise});const running=h.controller.start('/work','empty');await settle();
 h.emit({phase:'verify',requiresInteraction:true});const view=h.controller.snapshot();view.connection.fingerprint='tampered';assert.equal(h.controller.snapshot().connection.fingerprint,'f');
 await h.controller.trust();h.controller.selectCredential('credential','password');h.controller.authenticate('password','not-persisted','');await h.controller.useSaved();
 h.finish();await settle();const count=h.events.length;h.controller.dispose();wait.resolve();await running;
 assert.equal(h.events.length,count);assert.equal(h.calls.at(-1),'dispose');assert.ok(!h.events.some(v=>v.phase==='saving'));assert.ok(!JSON.stringify(h.events).includes('not-persisted'));
});
