import assert from 'node:assert/strict';
import {test} from 'node:test';
import {loadEts} from '../helpers/ets-loader.mjs';
import {agentAccountModel} from '../helpers/agent-account-model.mjs';
const choices=loadEts('entry/src/main/ets/core/agent/AgentModelChoice.ets',{}, {
 __nativeDependencies:{'@kit.CryptoArchitectureKit':{cryptoFramework:{createMd(){throw Error('unused');}}},'./AgentAccount':agentAccountModel}
});
const account={id:'local-key-id',provider:'deepseek',baseUrl:'https://api.deepseek.com'};
function preferences(initial=''){
 let disk=initial,fail=false;const publications=[];
 const {AgentModelPreferences:p}=loadEts('entry/src/main/ets/core/agent/AgentModelPreferences.ets',{
  './AgentAccount':agentAccountModel,'../storage/SettingsFile':{readSettingsFile:()=>disk,
   writeSettingsFile:(_path,value)=>{if(fail)throw Error('disk full');disk=value;}}
 },{AppStorage:{setOrCreate:(...args)=>publications.push(args)}});
 p.configure({filesDir:'/private'});
 return {p,publications,get disk(){return disk;},set fail(value){fail=value;}};
}
test('new chats resolve an explicit default by service identity, never by local account order',()=>{
 const {p}=preferences(),other={id:'another',provider:'ant-ling',baseUrl:'https://api-inference.modelscope.cn/v1'};
 assert.equal(p.resolve([account,other]),undefined);
 p.fromAccount(account,'deepseek-flash','high');
 const saved=p.get();assert.equal(saved.thinkingLevel,'high');assert.ok(!JSON.stringify(saved).includes(account.id));
 assert.equal(choices.accountForModel([other,{...account,id:'other-device-id'}],p.resolve([other,account])).id,'other-device-id');
 assert.equal(p.resolve([other]).provider,'deepseek','an unavailable default must not silently switch providers');
 assert.equal(choices.accountForModel([other],p.get()),undefined);
 assert.equal(p.resolve([]).provider,'deepseek');
});
test('one valid configured service has a deterministic initial model; persistence commits before publication',()=>{
 const h=preferences();assert.equal(h.p.resolve([account]).modelId,agentAccountModel.defaultAgentModel('deepseek'));
 assert.equal(h.p.resolve([{provider:'retired'},account]).provider,'deepseek');
 h.p.fromAccount(account,'deepseek-flash','low');const before=h.disk,events=h.publications.length;
 h.fail=true;assert.throws(()=>h.p.fromAccount(account,'deepseek-v4-pro'),/disk full/);
 assert.equal(h.disk,before);assert.equal(h.p.get().modelId,'deepseek-flash');assert.equal(h.publications.length,events);
});
test('default preference accepts public model metadata only and clear uses the current format',()=>{
 const {p}=preferences();const model=choices.modelForAccount(account,'deepseek-flash');
 for(const bad of [{...model,apiKey:'secret'},{...model,credential:{apiKey:'secret'}},{...model,baseUrl:'https://user:secret@example.com'},
  {...model,config:{secret:'key'}},{...model,thinkingLevel:'invented'},{...model,accountSubject:'raw-account'}])
  assert.throws(()=>p.save(bad));
 p.save(model);const persisted=preferences(JSON.stringify({model}));assert.equal(persisted.p.get().modelId,model.modelId);
 const copy=p.get();copy.modelId='mutated';assert.equal(p.get().modelId,'deepseek-flash');
 p.save(undefined);assert.equal(p.get(),undefined);
});
