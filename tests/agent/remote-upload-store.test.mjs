import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
class Encoder { encodeInto(text){return new TextEncoder().encode(text);} }
function fixture(fn){
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-upload-cache-'));let failRename=false;
  const fileIo={OpenMode:{CREATE:1,READ_WRITE:2,TRUNC:4},accessSync:fs.existsSync,statSync:fs.statSync,readTextSync:p=>fs.readFileSync(p,'utf8'),
    openSync:p=>({fd:fs.openSync(p,'w',0o600)}),writeSync:(fd,b)=>fs.writeSync(fd,Buffer.from(b)),fsyncSync:fs.fsyncSync,closeSync:fs.closeSync,
    renameSync:(a,b)=>{if(failRename)throw Error('disk failure');fs.renameSync(a,b);},unlinkSync:fs.unlinkSync};
  const {RemoteUploadStore}=loadEts('entry/src/main/ets/core/agent/RemoteUploadStore.ets',{
    '@kit.CoreFileKit':{fileIo},'@kit.ArkTS':{util:{TextEncoder:Encoder,generateRandomUUID:()=>randomUUID()}}});
  const create=()=>new RemoteUploadStore({filesDir:dir});
  try {return fn({create,file:path.join(dir,'agent-uploads-v1.json'),failRename:()=>{failRename=true;}});}
  finally{fs.rmSync(dir,{recursive:true,force:true});}
}
test('a resumed app retrieves the same random token and isolates other tasks, targets and content',()=>fixture(h=>{
  const keys=['host-a:hash-a:task-a','host-a:hash-a:task-b','host-b:hash-a:task-a','host-a:hash-b:task-a'];
  const tokens=keys.map(key=>h.create().token(key));assert.equal(new Set(tokens).size,4);
  keys.forEach((key,index)=>assert.equal(h.create().token(key),tokens[index]));
  h.create().forget(keys[1]);assert.notEqual(h.create().token(keys[1]),tokens[1]);assert.equal(h.create().token(keys[0]),tokens[0]);
}));
test('an interrupted atomic write preserves every previous transfer record',()=>fixture(h=>{
  const first=h.create().token('first');const before=fs.readFileSync(h.file,'utf8');h.failRename();
  assert.throws(()=>h.create().token('second'),/disk failure/);assert.equal(fs.readFileSync(h.file,'utf8'),before);
  assert.equal(h.create().token('first'),first);assert.equal(fs.existsSync(h.file+'.tmp'),false);
}));
test('untrusted cache paths cannot become remote filenames',()=>fixture(h=>{
  fs.writeFileSync(h.file,JSON.stringify([{key:'first',token:'../../other-file',updatedAt:1}]));
  const token=h.create().token('first');assert.match(token,/^[a-f0-9-]{36}$/);assert.ok(!token.includes('/'));
}));
