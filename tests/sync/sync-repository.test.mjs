import assert from 'node:assert/strict';
import {test} from 'node:test';
import {loadEts} from '../helpers/ets-loader.mjs';
const models=loadEts('entry/src/main/ets/core/sync/SyncModels.ets');
function harness(){
 const h={tables:new Map(),calls:[],includeSecrets:false,fail:false};
 class Predicates{constructor(table){this.table=table;}equalTo(key,value){this.filter=[key,value];return this;}}
 const native={
  executeSql:async()=>{},setDistributedTables:async(tables,_type,config)=>{h.distribution={tables,config};},on(){},close(){},
  beginTransaction(){this.backup=structuredClone(h.tables);},commit(){this.backup=null;},rollBack(){h.tables=this.backup;},
  insert:async(table,row,mode)=>{if(h.fail)throw Error('disk full');if(!h.tables.has(table))h.tables.set(table,new Map());
   const rows=h.tables.get(table);if(mode===1&&rows.has(row.id))return 0;rows.set(row.id,{...row});return 1;},
  query:async(predicates,columns)=>{const rows=[...(h.tables.get(predicates.table)?.values()??[])].filter(r=>!predicates.filter||r[predicates.filter[0]]===predicates.filter[1]);let index=-1;
   return{rowCount:rows.length,goToNextRow:()=>++index<rows.length,goToFirstRow:()=>{index=0;return !!rows.length;},getString:i=>rows[index][columns[i]],close(){}};},
  cloudSync(_mode,tables,progress,callback){h.calls.push(tables);callback();queueMicrotask(()=>progress({schedule:2,code:h.cloudCode??0}));}
 };
 const relationalStore={getRdbStore:async(_context,config)=>{h.config=config;return native;},SecurityLevel:{S3:3},RdbPredicates:Predicates,
  ConflictResolution:{ON_CONFLICT_IGNORE:1,ON_CONFLICT_REPLACE:2},DistributedType:{DISTRIBUTED_CLOUD:1},SubscribeType:{SUBSCRIBE_TYPE_CLOUD:1},
  SyncMode:{SYNC_MODE_TIME_FIRST:4},Progress:{SYNC_FINISH:2}};
 const {DeviceSyncRepository}=loadEts('entry/src/main/ets/core/sync/DeviceSyncRepository.ets',{'@kit.BasicServicesKit':{deviceInfo:{sdkApiVersion:26}},'@kit.ArkData':{relationalStore,cloudData:{onAutoSyncTrigger:fn=>{h.trigger=fn;},offAutoSyncTrigger:()=>{h.trigger=null;}}},'./SyncModels':models},
  {setTimeout:(fn,ms)=>{const t=setTimeout(fn,ms);t.unref();return t;},clearTimeout});
 h.repo=new DeviceSyncRepository({},()=>h.includeSecrets);return h;
}
const revision=(kind,id)=>({format:1,id,key:kind+'/item',kind,label:'fixture',payload:'encrypted-by-native-store',deleted:false,parents:[],device:'phone:uuid',modifiedAt:1});

test('native repository encrypts its database and never syncs the secret table while sensitive sync is disabled',async()=>{
 const h=harness();await h.repo.verifyOwner('account-hash');await h.repo.commit([revision('host','host-revision'),revision('credential','secret-revision')],[]);
 assert.equal(h.config.encrypt,true);assert.equal(h.distribution.config.autoSync,false);
 assert.equal(h.tables.get('SyncRevision').size,1);assert.equal(h.tables.get('SyncSecretRevision').size,1);
 await h.repo.synchronize();assert.deepEqual(Array.from(h.calls[0]),['SyncRevision']);
 h.includeSecrets=true;await h.repo.synchronize();assert.deepEqual(Array.from(h.calls[1]),['SyncRevision','SyncSecretRevision']);
 h.includeSecrets=false;await h.repo.synchronize();assert.deepEqual(Array.from(h.calls[2]),['SyncRevision']);assert.equal((await h.repo.revisions()).length,2);
});

test('failed writes roll back revisions and checkpoints together; an existing owner cannot be rebound',async()=>{
 const h=harness();await h.repo.verifyOwner('account-A');await assert.rejects(h.repo.verifyOwner('account-B'),/SYNC_ACCOUNT/);
 h.fail=true;await assert.rejects(h.repo.commit([revision('host','one')],[{key:'host/item'}]),/disk full/);
 h.fail=false;assert.equal((await h.repo.revisions()).length,0);assert.equal((await h.repo.receipts()).length,0);
});

test('cloud completion errors propagate instead of treating accepted scheduling as a successful upload',async()=>{
 const h=harness();h.cloudCode=6;await assert.rejects(h.repo.synchronize(),/SYNC_CLOUD_6/);
 h.cloudCode=0;await h.repo.synchronize();
});

test('system cloud and connectivity triggers are forwarded and unsubscribed on close',async()=>{
 const h=harness();let notifications=0;h.repo.onChange(()=>notifications++);await h.repo.verifyOwner('account');
 h.trigger({mode:3});assert.equal(notifications,1);await h.repo.close();assert.equal(h.trigger,null);
});
