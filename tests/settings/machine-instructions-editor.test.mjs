import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
import { loadEts, settingsBackgroundResults } from '../helpers/ets-loader.mjs';
const source=readFileSync(new URL('../../entry/src/main/ets/features/settings/components/AgentsInstructionsPage.ets',import.meta.url),'utf8');
const compiled = compileArkUIController(source, 'AgentsInstructionsPage');
const model=loadEts('entry/src/main/ets/core/instructions/MachineInstructionsModels.ets');
const tick=()=>new Promise(setImmediate);
function harness(options = {}){
 const host={id:'host-a',name:'Server',hostname:'example.test',username:'me',port:22,credentialId:'saved'};
 const drafts=memorySettingsDrafts();
 const docs=new Map(),listeners=new Set(),calls=[];let revision=0;
 const key=t=>model.instructionsTargetKey(t);const plain=v=>JSON.parse(JSON.stringify(v));
 const initial=t=>({path:t.host?'/home/me/.pi/agent/AGENTS.md':'/app/AGENTS.md',content:'',revision:'missing',exists:false});
 function publish(target,doc){docs.set(key(target),plain(doc));for(const cb of listeners)cb(target,plain(doc));}
 const runtime={configure(){},subscribe(cb){listeners.add(cb);return()=>listeners.delete(cb);},async read(t,cancellation){calls.push(['read',t.targetId]);if(options.read) return options.read(t,cancellation,()=>plain(docs.get(key(t))??initial(t)));return plain(docs.get(key(t))??initial(t));},async write(t,content,expected){calls.push(['write',t.targetId]);if(options.beforeWrite) await options.beforeWrite();const current=docs.get(key(t))??initial(t);assert.equal(expected,current.revision);const doc={...current,content,revision:'sha256:'+(++revision).toString(16).padStart(64,'0'),exists:true};publish(t,doc);return doc;}};
 const result={exports:{}};
 const imports={'../../../core/storage/SettingsDrafts':{SettingsDrafts:drafts},'../../../shared/model/RuntimeEnvironment':{MACHINE_INSTRUCTIONS_PATH:'~/.pi/agent/AGENTS.md'},'../../../shared/model/ComponentMetrics':loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets'),'../../../core/instructions/MachineInstructionsModels':model,'../../../core/instructions/MachineInstructionsRuntime':{MachineInstructionsRuntime:runtime},'../../../shared/model/EditorStatus':loadEts('entry/src/main/ets/shared/model/EditorStatus.ets'),'@kit.IMEKit':{inputMethod:{getController:()=>({stopInputSession:async()=>{}})}}};
 runEts(compiled,{exports:result.exports,Scroller:class{},require(name){if(!imports[name])throw Error('unexpected dependency '+name);return imports[name];}});
 const page=new result.exports.AgentsInstructionsPage();page.hosts=[host];page.getUIContext=()=>({getHostContext:()=>({}),getFocusController:()=>({clearFocus(){}})});
 return{page,host,docs,calls,publish,drafts};
}
test('settings offer local and saved machines with no project and retain per-machine drafts during resize',async()=>{
 const h=harness();h.page.aboutToAppear();await tick();assert.deepEqual(Array.from(h.page.targets(),t=>t.targetId),['local','host-a']);
 h.page.content='local draft';h.page.selectMachine(1);await tick();assert.equal(h.page.targetId,'host-a');h.page.content='SSH draft';
 h.page.viewportWidth=420;h.page.contextChanged();assert.equal(h.page.content,'SSH draft');h.page.viewportWidth=1080;h.page.contextChanged();assert.equal(h.page.content,'SSH draft');
 h.page.selectMachine(0);assert.equal(h.page.content,'local draft');h.page.selectMachine(1);assert.equal(h.page.content,'SSH draft');
 assert.equal(h.page.editorStatus().dirty,true);assert.equal(h.page.otherDraftCount,1);h.page.aboutToDisappear();
});
test('Agent writes synchronize clean editors and preserve dirty drafts until conflict merge',async()=>{
 const h=harness();h.page.aboutToAppear();await tick();h.page.selectMachine(1);await tick();const target=h.page.target();
 const doc={path:'/home/me/.pi/agent/AGENTS.md',content:'Agent rule',exists:true,revision:'sha256:'+'a'.repeat(64)};h.publish(target,doc);assert.equal(h.page.content,'Agent rule');
 h.page.content='my draft';h.publish(target,{...doc,content:'new Agent rule',revision:'sha256:'+'b'.repeat(64)});
 assert.equal(h.page.content,'my draft');assert.equal(h.page.changedOutside,true);assert.equal(h.page.canSave(),false);
 await h.page.read();assert.equal(h.page.comparison.content,'new Agent rule');assert.equal(h.page.content,'my draft');
 h.page.content='merged rules';h.page.mergeCompleted();await h.page.save();assert.equal(h.page.content,'merged rules');assert.equal(h.page.dirty(),false);h.page.aboutToDisappear();
});
test('duplicate SSH entries share machine drafts and notifications; different users remain separate',async()=>{
 const h=harness();h.page.hosts=[h.host,{...h.host,id:'alias',name:'Alias'},{...h.host,id:'other-user',username:'other'}];
 h.page.aboutToAppear();await tick();h.page.selectMachine(1);await tick();h.page.content='same user draft';h.page.selectMachine(2);assert.equal(h.page.content,'same user draft');
 h.page.selectMachine(3);await tick();assert.equal(h.page.content,'');h.page.selectMachine(1);assert.equal(h.page.content,'same user draft');h.page.aboutToDisappear();
});

function deferred() { let resolve, reject; const promise=new Promise((yes,no)=>{resolve=yes;reject=no;}); return {promise,resolve,reject}; }
test('a slow initial read is not a save and permits returning without a modal or stale result',async()=>{
 const gate=deferred();let cancellation;const h=harness({read:(_target,token,next)=>{cancellation=token;return gate.promise.then(next);}});
 const states=[];let allowed=0;h.page.onEditorState=status=>states.push({...status});h.page.onLeaveAllowed=id=>{allowed=id;};
 h.page.aboutToAppear();assert.equal(h.page.busy,true);assert.equal(h.page.action,'read');assert.equal(h.page.editorStatus().busy,false);
 h.page.tryLeave(7);assert.equal(allowed,7);assert.equal(h.page.busy,false);
 assert.throws(()=>cancellation.check(),e=>e.code==='CANCELLED');assert.ok(states.every(s=>!s.busy));
 gate.resolve();await tick();assert.equal(h.page.loaded,false,'a departed read must not populate the editor');h.page.aboutToDisappear();
});
test('switching machines cancels only the old read and ignores its late response or error',async()=>{
 for(const fails of [false,true]){
  const gate=deferred();let token;const h=harness({read:(target,cancellation,next)=>{if(target.targetId==='local'){token=cancellation;return gate.promise.then(next);}return next();}});
  h.page.aboutToAppear();h.page.selectMachine(1);await tick();assert.equal(h.page.targetId,'host-a');assert.equal(h.page.loaded,true);
  h.page.content='remote draft';assert.throws(()=>token.check(),e=>e.code==='CANCELLED');
  if(fails)gate.reject(Error('old SSH failure'));else gate.resolve();await tick();
  assert.equal(h.page.content,'remote draft');assert.equal(h.page.targetId,'host-a');assert.equal(h.page.error,'');assert.equal(h.page.busy,false);h.page.aboutToDisappear();
 }
});
test('cancelled refresh retains editable drafts and permits leaving immediately',async()=>{
 const gate=deferred();let reads=0,token;
 const h=harness({read:(_target,cancellation,next)=>{if(++reads===1)return next();token=cancellation;return gate.promise.then(next);}});
 h.page.aboutToAppear();await tick();const refresh=h.page.read();h.page.content='edited during refresh';
 let allowed=0;h.page.onLeaveAllowed=id=>allowed=id;h.page.tryLeave(4);assert.equal(allowed,4);assert.equal(h.page.content,'edited during refresh');assert.equal(h.page.busy,false);
 assert.throws(()=>token.check(),e=>e.code==='CANCELLED');gate.resolve();await refresh;
 assert.equal(h.page.content,'edited during refresh');assert.equal(h.page.canSave(),true);h.page.aboutToDisappear();
});
test('a real save keeps the machine fixed but allows leaving, and reports a later failure after the page closes',async()=>{
 const gate=deferred();const h=harness({beforeWrite:()=>gate.promise});const states=[];let denied=0;
 h.page.onEditorState=state=>states.push({...state});h.page.onLeaveCancelled=id=>{denied=id;};h.page.aboutToAppear();await tick();
 h.page.content='keep draft';const saving=h.page.save();assert.equal(h.page.saving(),true);assert.equal(states.at(-1).busy,false);
 h.page.selectMachine(1);assert.equal(h.page.targetId,'local');
 gate.reject(Error('disk full'));await saving;assert.equal(h.page.busy,false);
 assert.equal(h.page.notice,'');assert.equal(h.page.content,'keep draft');assert.match(h.page.error,/disk full/);
 let allowed=0;h.page.onLeaveAllowed=id=>allowed=id;h.page.tryLeave(10);assert.equal(allowed,10);assert.equal(denied,0);h.page.aboutToDisappear();
});
test('leaving during a save keeps it running and reports its result',async()=>{
 const gate=deferred();const h=harness({beforeWrite:()=>gate.promise});settingsBackgroundResults.values.length=0;
 h.page.aboutToAppear();await tick();h.page.content='saved later';const saving=h.page.save();
 let allowed=0;h.page.onLeaveAllowed=id=>allowed=id;h.page.tryLeave(11);assert.equal(allowed,11);h.page.aboutToDisappear();
 gate.resolve();await saving;assert.deepEqual(settingsBackgroundResults.values,['AGENTS.md 已保存']);
});
test('cancel read stops the spinner and exposes retry; remount cannot keep a stale busy flag',async()=>{
 const gates=[deferred(),deferred()];let reads=0;const h=harness({read:(_target,_token,next)=>gates[reads++].promise.then(next)});
 h.page.aboutToAppear();h.page.stopReading();assert.equal(h.page.busy,false);assert.match(h.page.notice,/已取消/);
 h.page.aboutToDisappear();h.page.aboutToAppear();assert.equal(reads,2);assert.equal(h.page.busy,true);
 gates[0].resolve();await tick();assert.equal(h.page.busy,true,'old completion must not reset the new read');
 gates[1].resolve();await tick();assert.equal(h.page.busy,false);assert.equal(h.page.loaded,true);h.page.aboutToDisappear();
});

test('AGENTS.md drafts reopen after disposal with the saved base revision and remain unapplied', async () => {
 const h=harness();h.page.aboutToAppear();await tick();h.page.content='unsaved instructions';h.page.reportEditorState();h.page.tryLeave(5);h.page.aboutToDisappear();
 const resumed=new h.page.constructor();resumed.hosts=[h.host];resumed.getUIContext=h.page.getUIContext;resumed.aboutToAppear();await tick();
 assert.equal(resumed.content,'unsaved instructions');assert.equal(resumed.original.revision,'missing');assert.equal(h.calls.some(([kind])=>kind==='write'),false);
 await resumed.save();assert.equal(h.drafts.keys('instructions/draft/').length,0);resumed.aboutToDisappear();
});
