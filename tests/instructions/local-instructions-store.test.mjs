import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
const models=loadEts('entry/src/main/ets/core/instructions/MachineInstructionsModels.ets');
function harness(t){
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-local-instructions-'));t.after(()=>fs.rmSync(dir,{recursive:true,force:true}));
 let failRename=false;
 const fileIo={accessSync:fs.existsSync,statSync:v=>typeof v==='number'?fs.fstatSync(v):fs.statSync(v),
  OpenMode:{READ_ONLY:fs.constants.O_RDONLY,CREATE:fs.constants.O_CREAT,READ_WRITE:fs.constants.O_RDWR,TRUNC:fs.constants.O_TRUNC},
  openSync:(file,mode)=>({fd:fs.openSync(file,mode)}),closeSync:file=>fs.closeSync(file.fd),fsyncSync:fs.fsyncSync,
  readSync:(fd,buffer)=>fs.readSync(fd,new Uint8Array(buffer)),writeSync:(fd,buffer)=>fs.writeSync(fd,new Uint8Array(buffer)),
  renameSync:(from,to)=>{if(failRename)throw Error('injected rename failure');fs.renameSync(from,to);}};
 const ark={'@kit.ArkTS':{util:{TextEncoder:class{encodeInto(text){return new TextEncoder().encode(text);}},TextDecoder:class extends TextDecoder{decodeToString(bytes){return this.decode(bytes);}}}},'@kit.CoreFileKit':{fileIo}};
 const settings=loadEts('entry/src/main/ets/features/settings/service/SettingsFile.ets',ark);
 const {LocalInstructionsStore}=loadEts('entry/src/main/ets/core/instructions/LocalInstructionsStore.ets',{
  ...ark,'./MachineInstructionsModels':models,'../../features/settings/service/SettingsFile':settings,
  '@kit.CryptoArchitectureKit':{cryptoFramework:{createMd:()=>{const hash=createHash('sha256');return{update:async({data})=>{hash.update(data);},digest:async()=>({data:hash.digest()})};}}}
 });
 return {store:new LocalInstructionsStore({filesDir:dir}),file:path.join(dir,'AGENTS.md'),fail:()=>{failRename=true;}};
}
test('local instructions preserve exact Unicode, BOM and revision across restart and reject stale writes',async t=>{
 const h=harness(t);const before=await h.store.read();assert.equal(before.revision,'missing');assert.equal(fs.existsSync(h.file),false);
 const content='\uFEFF# 本机\n保持简洁 🌏\n';const saved=await h.store.write(content,'missing');
 assert.equal(saved.revision,'sha256:'+createHash('sha256').update(content).digest('hex'));
 assert.equal((await h.store.read()).content,content);assert.equal(fs.readFileSync(h.file,'utf8'),content);
 await assert.rejects(h.store.write('stale','missing'),e=>e.code==='CONFLICT');
 fs.writeFileSync(h.file,'external');await assert.rejects(h.store.write('draft',saved.revision),e=>e.code==='CONFLICT');assert.equal(fs.readFileSync(h.file,'utf8'),'external');
});
test('invalid local files and atomic save failures cannot turn into an empty or overwritten document',async t=>{
 const h=harness(t);fs.writeFileSync(h.file,Buffer.from([255]));await assert.rejects(h.store.read(),e=>e.code==='INVALID_CONTENT');
 fs.writeFileSync(h.file,'中'.repeat(45000));await assert.rejects(h.store.read(),e=>e.code==='TOO_LARGE');
 fs.writeFileSync(h.file,'original');const before=await h.store.read();h.fail();
 await assert.rejects(h.store.write('draft',before.revision),/rename failure/);assert.equal(fs.readFileSync(h.file,'utf8'),'original');
});
