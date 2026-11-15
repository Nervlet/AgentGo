import assert from 'node:assert/strict';
import {test} from 'node:test';
import {loadEts} from '../helpers/ets-loader.mjs';
const models=loadEts('entry/src/main/ets/core/sync/SyncModels.ets');
const {SyncEngine}=loadEts('entry/src/main/ets/core/sync/SyncEngine.ets',{'./SyncModels':models});
const clone=value=>JSON.parse(JSON.stringify(value));
const item=(key,payload)=>({key,kind:key.split('/')[0],label:key,payload,deleted:false});
function device(cloud,name){
 let receipts=[],serial=0;const rows=new Map(),values=new Map();
 const h={rows,values,complete:['host','credential'],failure:null,afterDownload:null};
 const repository={
  revisions:async()=>clone([...rows.values()]),receipts:async()=>clone(receipts),
  commit:async(additions,next)=>{for(const r of additions)rows.set(r.id,clone(r));receipts=clone(next);},
  synchronize:async()=>{if(h.failure)throw Error(h.failure);for(const [id,row] of rows)cloud.set(id,clone(row));for(const [id,row] of cloud)rows.set(id,clone(row));await h.afterDownload?.();}
 };
 const data={capture:async()=>({items:clone([...values.values()]),complete:h.complete}),apply:async(next,expected)=>{
  const actual=values.get(next.key);if((actual?.payload??'')!==(expected&&!expected.deleted?expected.payload:''))return false;
  if(next.deleted)values.delete(next.key);else values.set(next.key,clone(next));return true;
 }};
 h.engine=new SyncEngine(repository,data,name,()=>name+'-'+(++serial),()=>name==='A'?100:1);return h;
}

test('independent additions converge on both devices; repeated sync does not create revisions',async()=>{
 const cloud=new Map(),a=device(cloud,'A'),b=device(cloud,'B');
 a.values.set('host/a',item('host/a','one'));b.values.set('host/b',item('host/b','two'));
 await a.engine.synchronize();await b.engine.synchronize();await a.engine.synchronize();
 assert.equal(a.values.size,2);assert.equal(b.values.size,2);assert.equal(cloud.size,2);
 await b.engine.synchronize();assert.equal(cloud.size,2);
});

test('concurrent offline edits survive time-first transport and clock skew until explicitly resolved',async()=>{
 const cloud=new Map(),a=device(cloud,'A'),b=device(cloud,'B');a.values.set('host/a',item('host/a','base'));
 await a.engine.synchronize();await b.engine.synchronize();
 a.values.set('host/a',item('host/a','phone'));b.values.set('host/a',item('host/a','computer'));
 await a.engine.stage();await b.engine.stage();await a.engine.synchronize();
 const conflicts=await b.engine.synchronize();assert.equal(conflicts.length,1);assert.equal(conflicts[0].versions.length,2);
 assert.equal(b.values.get('host/a').payload,'computer');
 const ids=conflicts[0].versions.map(v=>v.id),selected=conflicts[0].versions.find(v=>v.payload==='phone');
 await b.engine.resolve('host/a',selected.id,ids);await b.engine.synchronize();await a.engine.synchronize();
 assert.equal(a.values.get('host/a').payload,'phone');assert.equal(b.values.get('host/a').payload,'phone');
 assert.equal((await a.engine.synchronize()).length,0);
});

test('concurrent deletion and modification produce a conflict; a stale device cannot silently resurrect a record',async()=>{
 const cloud=new Map(),a=device(cloud,'A'),b=device(cloud,'B');a.values.set('host/a',item('host/a','base'));
 await a.engine.synchronize();await b.engine.synchronize();
 a.values.delete('host/a');b.values.set('host/a',item('host/a','changed'));await a.engine.stage();await b.engine.stage();
 await a.engine.synchronize();const [conflict]=await b.engine.synchronize();assert.equal(conflict.versions.some(v=>v.deleted),true);
 const deletion=conflict.versions.find(v=>v.deleted);await b.engine.resolve(conflict.key,deletion.id,conflict.versions.map(v=>v.id));
 await b.engine.synchronize();await a.engine.synchronize();assert.equal(a.values.has('host/a'),false);assert.equal(b.values.has('host/a'),false);
});

test('full cloud storage retains local edits and outbox; retry uploads the same revision',async()=>{
 const cloud=new Map(),a=device(cloud,'A');a.values.set('host/a',item('host/a','saved'));a.failure='SYNC_CLOUD_6';
 await assert.rejects(a.engine.synchronize(),/SYNC_CLOUD_6/);assert.equal(a.values.get('host/a').payload,'saved');assert.equal(a.rows.size,1);
 a.failure=null;await a.engine.synchronize();assert.equal(cloud.size,1);assert.equal(a.rows.size,1);
});

test('a locked credential snapshot neither deletes credentials nor imports them',async()=>{
 const cloud=new Map(),a=device(cloud,'A'),b=device(cloud,'B');a.values.set('credential/key',item('credential/key','sensitive'));
 await a.engine.synchronize();await b.engine.synchronize();b.complete=['host'];b.values.delete('credential/key');
 await b.engine.synchronize();assert.equal([...cloud.values()].some(v=>v.deleted),false);
 const rows=clone([...cloud.values()]);assert.equal(rows.length,1);assert.equal(rows[0].payload,'sensitive');
});

test('saving during download cannot be overwritten by an arriving change',async()=>{
 const cloud=new Map(),a=device(cloud,'A'),b=device(cloud,'B');a.values.set('host/a',item('host/a','base'));
 await a.engine.synchronize();await b.engine.synchronize();a.values.set('host/a',item('host/a','remote'));await a.engine.synchronize();
 b.afterDownload=()=>{b.values.set('host/a',item('host/a','local-during-download'));b.afterDownload=null;};
 await b.engine.synchronize();assert.equal(b.values.get('host/a').payload,'local-during-download');assert.equal(b.engine.pending,1);
 const conflicts=await b.engine.synchronize();assert.equal(conflicts.length,1);
});

test('an old conflict choice is rejected if new local edits have changed its heads',async()=>{
 const cloud=new Map(),a=device(cloud,'A'),b=device(cloud,'B');a.values.set('host/a',item('host/a','a'));b.values.set('host/a',item('host/a','b'));
 await a.engine.synchronize();const [conflict]=await b.engine.synchronize();b.values.set('host/a',item('host/a','newer'));
 await assert.rejects(b.engine.resolve(conflict.key,conflict.versions[0].id,conflict.versions.map(v=>v.id)),/SYNC_CONFLICT_CHANGED/);
 assert.equal(b.values.get('host/a').payload,'newer');
});
