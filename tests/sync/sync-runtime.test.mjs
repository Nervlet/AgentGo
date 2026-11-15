import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createHash,randomUUID} from 'node:crypto';
import {loadEts} from '../helpers/ets-loader.mjs';
const models=loadEts('entry/src/main/ets/core/sync/SyncModels.ets');
const {SyncEngine}=loadEts('entry/src/main/ets/core/sync/SyncEngine.ets',{'./SyncModels':models});
const owner=id=>createHash('sha256').update(id).digest('base64');
function harness({enabled=true,secrets=false,damaged=false}={}){
 const h={account:'A',syncs:0,stages:0,imports:0,permission:0,unlocked:false,fail:null,afterSync:null};
 const timers=new Map();let timerId=0;
 let saved=damaged?'broken-json':JSON.stringify({enabled,secrets,owner:owner('A'),device:'device-A',lastSyncedAt:0});
 class Repository{
  constructor(_context,includeSecrets){h.repo=this;this.includeSecrets=includeSecrets;this.rows=[];this.checkpoints=[];}
  onChange(){} async verifyOwner(id){assert.equal(id,owner('A'));}
  async revisions(){return this.rows;}async receipts(){return this.checkpoints;}
  async commit(rows,receipts){this.rows.push(...rows);this.checkpoints=receipts;}
  async synchronize(){h.syncs++;h.syncedSecrets=this.includeSecrets();await h.afterSync?.();if(h.fail)throw Error(h.fail);}
  close(){}
 }
 class Data{
  constructor(_state,includeSecrets){this.includeSecrets=includeSecrets;}
  async capture(){h.stages++;return{items:[],complete:['host']};}
  async apply(){h.imports++;return true;}
 }
 const {CloudSyncRuntime}=loadEts('entry/src/main/ets/core/sync/CloudSyncRuntime.ets',{
  '@kit.PerformanceAnalysisKit':{hilog:{warn(){}}},
  '@kit.AbilityKit':{abilityAccessCtrl:{createAtManager:()=>({requestPermissionsFromUser:async()=>({authResults:[h.permission]})})}},
  '@kit.BasicServicesKit':{deviceInfo:{deviceType:'phone',sdkApiVersion:26},distributedAccount:{getDistributedAccountAbility:()=>({getOsAccountDistributedInfo:async()=>({id:h.account,event:'Ohos.account.event.LOGIN'})})}},
  '@kit.ArkTS':{util:{generateRandomUUID:()=>randomUUID(),TextEncoder:class{encodeInto(s){return new TextEncoder().encode(s);}},Base64Helper:class{encodeToStringSync(b){return Buffer.from(b).toString('base64');}}}},
  '@kit.CryptoArchitectureKit':{cryptoFramework:{createMd:()=>{const digest=createHash('sha256');return{update:async b=>{digest.update(b.data);},digest:async()=>({data:new Uint8Array(digest.digest())})};}}},
  '../storage/SettingsFile':{readSettingsFile:()=>saved,writeSettingsFile:(_path,value)=>{saved=value;}},
  '../credentials/CredentialRuntime':{CredentialRuntime:{vault:()=>({isUnlocked:()=>h.unlocked,unlock:async()=>{h.unlocked=true;}})}},
  './DeviceSyncRepository':{DeviceSyncRepository:Repository},'./DeviceSyncData':{DeviceSyncData:Data},'./SyncEngine':{SyncEngine}
 },{canIUse:()=>true,setTimeout:fn=>{timers.set(++timerId,fn);return timerId;},clearTimeout:id=>timers.delete(id)});
 h.runtime=new CloudSyncRuntime({filesDir:'/fake'}, {isReady:()=>true,subscribePersistence:()=>()=>{}});
 const report=h.runtime.report.bind(h.runtime);h.runtime.report=e=>{h.lastError=e.message;report(e);};
 h.saved=()=>JSON.parse(saved);h.flush=async()=>{const callbacks=[...timers.values()];timers.clear();callbacks.forEach(fn=>fn());await h.runtime.running;};return h;
}

test('disabled sync does not open transport or read configuration and credentials',async()=>{
 const h=harness({enabled:false});await h.runtime.synchronize();assert.equal(h.syncs,0);assert.equal(h.stages,0);assert.equal(h.runtime.snapshot().phase,'off');
});

test('changing the system account stops uploads before any configuration is captured',async()=>{
 const h=harness();h.account='B';await h.runtime.synchronize();assert.equal(h.syncs,0);assert.equal(h.stages,0);assert.equal(h.runtime.snapshot().phase,'account');
 await h.runtime.enable(true);assert.equal(h.syncs,0);assert.equal(h.saved().owner,owner('A'));
});

test('cloud space errors remain visible without claiming sync success; retry can recover',async()=>{
 const h=harness();h.fail='SYNC_CLOUD_6';await h.runtime.synchronize();assert.equal(h.runtime.snapshot().phase,'space');assert.equal(h.saved().lastSyncedAt,0);
 h.fail=null;await h.runtime.synchronize();assert.equal(h.runtime.snapshot().phase,'synced');assert.ok(h.saved().lastSyncedAt>0);
});

test('backgrounding during transport prevents importing data and updating the last-success time',async()=>{
 const h=harness();h.afterSync=()=>h.runtime.setForeground(false);await h.runtime.synchronize();assert.equal(h.imports,0);
 assert.equal(h.saved().lastSyncedAt,0);assert.equal(h.runtime.snapshot().phase,'idle');
});

test('sensitive sync requires explicit unlock and is passed separately to cloud transport',async()=>{
 const h=harness();await h.runtime.synchronize();assert.equal(h.syncedSecrets,false,h.lastError);assert.equal(h.unlocked,false);
 await h.runtime.includeSecrets(true);assert.equal(h.unlocked,true);assert.equal(h.saved().secrets,true);assert.equal(h.syncedSecrets,true);
 await h.runtime.includeSecrets(false);assert.equal(h.syncedSecrets,false);assert.equal(h.saved().secrets,false);
});

test('a damaged sync preference file does not prevent the local app from initializing',()=>{
 const h=harness({damaged:true});assert.equal(h.runtime.snapshot().settings.enabled,false);assert.equal(h.runtime.snapshot().phase,'error');assert.equal(h.syncs,0);
});

test('local saves cannot cancel a queued cloud change notification during debounce',async()=>{
 const h=harness();h.runtime.schedule(true);h.runtime.schedule(false);await h.flush();assert.equal(h.syncs,1);
});

test('cloud notifications arriving during a sync are pulled afterward even without a new local edit',async()=>{
 const h=harness();h.afterSync=()=>{h.afterSync=null;h.runtime.schedule(true);};
 await h.runtime.synchronize();assert.equal(h.syncs,1);await h.flush();assert.equal(h.syncs,2);
});

test('startup pulls cloud configuration even when no local configuration has changed',async()=>{
 const h=harness();await h.flush();assert.equal(h.syncs,1);
});
