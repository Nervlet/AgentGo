import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import { constants } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { loadEts } from '../helpers/ets-loader.mjs';
async function setup(t,options={}){
 const cache=await fsp.mkdtemp(path.join(tmpdir(),'agentgo-download-storage-')),destination=path.join(cache,'chosen.bin'),opened=new Map(),requests=[];
 t.after(async()=>{for(const value of opened.values())await value.close().catch(()=>{});await fsp.rm(cache,{recursive:true,force:true});});
 const io={OpenMode:{READ_ONLY:constants.O_RDONLY,READ_WRITE:constants.O_RDWR,WRITE_ONLY:constants.O_WRONLY,CREATE:constants.O_CREAT,TRUNC:constants.O_TRUNC},
  listFileSync:fs.readdirSync,lstatSync:fs.lstatSync,unlinkSync:fs.unlinkSync,rmdirSync:fs.rmdirSync,
  mkdtemp:prefix=>fsp.mkdtemp(prefix.slice(0,-6)),rmdir:fsp.rmdir,unlink:fsp.unlink,
  async open(p,flags){const file=await fsp.open(p,flags);opened.set(file.fd,file);return{fd:file.fd};},
  async close(file){const fd=typeof file==='number'?file:file.fd,handle=opened.get(fd);opened.delete(fd);await handle.close();},
  stat:fd=>opened.get(fd).stat(),fsync:fd=>opened.get(fd).sync(),
  async read(fd,buffer){return(await opened.get(fd).read(Buffer.from(buffer),0,buffer.byteLength,null)).bytesRead;},
  async write(fd,buffer){if(options.failWrite)throw Error('disk full');return(await opened.get(fd).write(Buffer.from(buffer),0,Math.min(buffer.byteLength,4093),null)).bytesWritten;}};
 const {DeviceDownloadFiles}=loadEts('entry/src/main/ets/features/workspace/service/DeviceDownloadFiles.ets',{
  '@kit.CoreFileKit':{fileIo:io,picker:{DocumentViewPicker:class{async save(value){requests.push(value);if(options.pick)await options.pick();return options.cancel?[]:[destination];}}}}
 },{Uint8Array,ArrayBuffer});
 await fsp.writeFile(destination,Buffer.alloc(512*1024,99));
 return{cache,destination,opened,requests,store:new DeviceDownloadFiles({cacheDir:cache}),DeviceDownloadFiles,options};
}
test('private staging handles short writes, and exports every binary byte with no old destination tail',async t=>{
 const h=await setup(t),file=await h.store.create(),bytes=Buffer.alloc(300001);for(let i=0;i<bytes.length;i++)bytes[i]=i%256;
 for(let i=0;i<bytes.length;i+=65536)await file.write(new Uint8Array(bytes.subarray(i,i+65536)));
 assert.equal(await file.finish(),bytes.length);let copying=0;assert.equal(await file.save('binary.bin',()=>false,()=>copying++),true);
 assert.equal(copying,1);assert.deepEqual(await fsp.readFile(h.destination),bytes);assert.equal(h.requests[0].newFileNames[0],'binary.bin');
 await file.dispose();assert.equal(h.opened.size,0);assert.deepEqual(await fsp.readdir(h.cache),['chosen.bin']);
});
test('empty file export truncates an explicitly selected existing destination to zero',async t=>{
 const h=await setup(t),file=await h.store.create();assert.equal(await file.finish(),0);assert.equal(await file.save('empty',()=>false,()=>{}),true);
 assert.equal((await fsp.stat(h.destination)).size,0);await file.dispose();assert.equal(h.opened.size,0);
});
test('picker cancellation and disposal during selection never open or truncate the destination',async t=>{
 const h=await setup(t,{cancel:true}),file=await h.store.create();await file.write(new Uint8Array([0,255]));await file.finish();
 assert.equal(await file.save('x',()=>false,()=>assert.fail('must not copy')),false);assert.equal((await fsp.stat(h.destination)).size,512*1024);
 h.options.cancel=false;let cancelled=false;h.options.pick=async()=>{cancelled=true;};assert.equal(await file.save('x',()=>cancelled,()=>assert.fail('late copy')),false);
 await file.dispose();assert.equal((await fsp.stat(h.destination)).size,512*1024);assert.equal(h.opened.size,0);
});
test('failed writes and exports release handles and remove only their own staging file',async t=>{
 const h=await setup(t),file=await h.store.create();await file.write(new Uint8Array([0,255]));await file.finish();h.options.failWrite=true;
 await assert.rejects(file.save('x',()=>false,()=>{}),/可能保留不完整文件/);await file.dispose();assert.equal(h.opened.size,0);
 const second=await h.store.create();await assert.rejects(second.write(new Uint8Array([1])));await second.dispose();assert.equal(h.opened.size,0);
 assert.deepEqual(await fsp.readdir(h.cache),['chosen.bin']);
});
