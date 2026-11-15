import assert from 'node:assert/strict';
import {test} from 'node:test';
import {createHash,randomUUID} from 'node:crypto';
import {loadEts} from '../helpers/ets-loader.mjs';
const models=loadEts('entry/src/main/ets/core/sync/SyncModels.ets');
const {SyncEngine}=loadEts('entry/src/main/ets/core/sync/SyncEngine.ets',{'./SyncModels':models});
const owner=id=>createHash('sha256').update(id).digest('base64');
function harness({enabled=true,secrets=false,damaged=false}={}){
 const h={account:'A',syncs:0,stages:0,imports:0,permission:0,unlocked:false,authorizations:0,authorize:async()=>{},fail:null,afterSync:null};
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
  constructor(_state,access){h.data=this;this.access=access;}
  async capture(){h.stages++;const guard=this.access();guard?.();h.capturedSecrets=!!guard;return{items:[],complete:['host']};}
  async apply(){h.imports++;return true;}
 }
 const {CloudSyncRuntime}=loadEts('entry/src/main/ets/core/sync/CloudSyncRuntime.ets',{
  '@kit.PerformanceAnalysisKit':{hilog:{warn(){}}},
  '@kit.AbilityKit':{abilityAccessCtrl:{createAtManager:()=>({requestPermissionsFromUser:async()=>({authResults:[h.permission]})})}},
  '@kit.BasicServicesKit':{deviceInfo:{deviceType:'phone',sdkApiVersion:26},distributedAccount:{getDistributedAccountAbility:()=>({getOsAccountDistributedInfo:async()=>({id:h.account,event:'Ohos.account.event.LOGIN'})})}},
  '@kit.ArkTS':{util:{generateRandomUUID:()=>randomUUID(),TextEncoder:class{encodeInto(s){return new TextEncoder().encode(s);}},Base64Helper:class{encodeToStringSync(b){return Buffer.from(b).toString('base64');}}}},
  '@kit.CryptoArchitectureKit':{cryptoFramework:{createMd:()=>{const digest=createHash('sha256');return{update:async b=>{digest.update(b.data);},digest:async()=>({data:new Uint8Array(digest.digest())})};}}},
  '../storage/SettingsFile':{readSettingsFile:()=>saved,writeSettingsFile:(_path,value)=>{if(h.writeError)throw Error('disk full');saved=value;}},
  '../credentials/CredentialRuntime':{CredentialRuntime:{vault:()=>({isUnlocked:()=>h.unlocked,unlock:async()=>{throw Error('management must remain locked');},authorizeSync:async()=>{h.authorizations++;await h.authorize();}})}},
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

test('sensitive sync authenticates once, persists authorization and keeps management locked',async()=>{
 const h=harness();await h.runtime.synchronize();assert.equal(h.syncedSecrets,false,h.lastError);assert.equal(h.unlocked,false);
 await h.runtime.includeSecrets(true);assert.equal(h.authorizations,1);assert.equal(h.unlocked,false);assert.equal(h.saved().secrets,true);assert.equal(h.syncedSecrets,true);
 await h.runtime.synchronize();await h.runtime.includeSecrets(true);assert.equal(h.authorizations,1);assert.equal(h.runtime.snapshot().phase,'synced');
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


test('saved sync authorization works after restart and returning from the background without another prompt',async()=>{
 const h=harness({secrets:true});await h.flush();assert.equal(h.authorizations,0);assert.equal(h.capturedSecrets,true);
 let old;h.afterSync=()=>{old=h.data.access();old();h.runtime.setForeground(false);assert.throws(old,/SYNC_CANCELLED/);
  h.runtime.setForeground(true);assert.equal(h.data.access(),undefined);h.afterSync=null;};
 await h.runtime.synchronize();await h.flush();assert.equal(h.authorizations,0);assert.equal(h.syncedSecrets,true);
 assert.equal(h.unlocked,false);assert.equal(h.runtime.snapshot().phase,'synced');assert.throws(old,/SYNC_CANCELLED/);
 h.account='B';const stages=h.stages;await h.runtime.synchronize();assert.equal(h.stages,stages);assert.equal(h.runtime.snapshot().phase,'account');
});

test('cancelling initial authorization or disabling it in flight never persists a grant',async()=>{
 const h=harness();h.authorize=async()=>{throw Error('authentication cancelled');};
 await h.runtime.includeSecrets(true);assert.equal(h.saved().secrets,false);assert.equal(h.runtime.snapshot().settings.secrets,false);
 let release,entered;const waiting=new Promise(resolve=>{entered=resolve;});
 h.authorize=()=>{entered();return new Promise(resolve=>{release=resolve;});};
 const enabling=h.runtime.includeSecrets(true);await waiting;await h.runtime.includeSecrets(false);release();await enabling;
 assert.equal(h.saved().secrets,false);assert.equal(h.syncedSecrets,false);
});

test('turning off sensitive sync revokes old operation guards even when reenabled before the old transport finishes',async()=>{
 const h=harness();await h.runtime.includeSecrets(true);const changes=[];let old;
 h.afterSync=()=>{h.afterSync=null;old=h.data.access();old();
  changes.push(h.runtime.includeSecrets(false));assert.equal(h.data.access(),undefined);assert.throws(old,/SYNC_CANCELLED/);
  changes.push(h.runtime.includeSecrets(true));};
 await h.runtime.synchronize();await Promise.all(changes);await h.flush();
 assert.equal(h.authorizations,2);assert.equal(h.syncedSecrets,true);assert.throws(old,/SYNC_CANCELLED/);
 assert.equal(h.data.access(),undefined,'a completed operation must not retain a sensitive-access guard');
 await h.runtime.enable(false);assert.equal(h.data.access(),undefined);
});


test('a failed authorization save rolls back sensitive access without staging or uploading credentials',async()=>{
 const h=harness();h.writeError=true;await h.runtime.includeSecrets(true);
 assert.equal(h.authorizations,1);assert.equal(h.saved().secrets,false);assert.equal(h.runtime.snapshot().settings.secrets,false);
 assert.equal(h.syncs,0);assert.equal(h.stages,0);assert.equal(h.unlocked,false);
});
