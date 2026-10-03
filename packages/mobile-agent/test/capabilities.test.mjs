import test from 'node:test';
import assert from 'node:assert/strict';
import { createPhoneRuntime } from './phone-harness.mjs';
import { AssistantMessageEventStream } from '@earendil-works/pi-ai';

const model = { id:'fake', name:'Fake', provider:'test', api:'openai-completions', baseUrl:'https://model.invalid/v1', reasoning:false, input:['text'], cost:{input:0,output:0,cacheRead:0,cacheWrite:0}, contextWindow:32000, maxTokens:1000 };
function stream(content, stopReason) {
  const message = {role:'assistant',content,api:model.api,provider:model.provider,model:model.id,stopReason,timestamp:Date.now(),usage:{input:1,output:1,cacheRead:0,cacheWrite:0,totalTokens:2,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}};
  const result = new AssistantMessageEventStream();
  queueMicrotask(() => { result.push({type:'start',partial:message});result.push({type:'done',reason:stopReason,message});result.end(message); }); return result;
}
async function toolLoop(name, args) {
  const packets = []; const scope = {taskId:'capability-test',runId:'capability-run'}; let turns=0, runtime, finish;
  const done = new Promise(resolve => { finish=resolve; });
  runtime = createPhoneRuntime(packet => {
    packets.push(packet);
    if (packet.kind==='checkpoint' || packet.kind==='tool') queueMicrotask(() => runtime.receive({...scope,kind:'reply',id:packet.id,result:packet.name==='discover_tools'?JSON.stringify({toolNames:[name]}):packet.kind==='tool'?'{}':''}));
    if (packet.type?.startsWith('run.')) finish(packet);
  }, {models:{getModel:()=>model,streamSimple:()=>++turns===1?stream([{type:'toolCall',id:'discover',name:'discover_tools',arguments:{group:name.includes('instructions')?'instructions':'plugins'}}],'toolUse'):turns===2?stream([{type:'toolCall',id:'test-call',name,arguments:args}],'toolUse'):stream([{type:'text',text:'完成'}],'stop')}});
  runtime.receive({...scope,kind:'start',prompt:'测试能力契约',context:'[]',selection:{provider:'test',modelId:'fake'}});
  const end = await done; assert.equal(end.type,'run.completed'); return packets;
}

test('real Pi exposes generated plugin and machine-instruction tools with string revisions', async () => {
  for (const [name,args] of [
    ['configure_plugin',{targetId:'local',pluginId:'network-proxy',enabled:true,mode:'rule',expectedRevision:'rev-previous'}],
    ['select_plugin_node',{targetId:'saved-host',pluginId:'network-proxy',node:'Node A',expectedRevision:'opaque:revision'}],
    ['write_machine_instructions',{targetId:'local',content:'# Machine\n',expectedRevision:'missing'}]
  ]) {
    const packets = await toolLoop(name,args);const call=packets.find(packet=>packet.kind==='tool'&&packet.name!=='discover_tools');
    assert.ok(call,name+' did not reach the App bridge');assert.equal(call.name,name);assert.deepEqual(call.args,args);
  }
});

test('real Pi normalizes revision input to the string contract before the service checks its value', async () => {
  const packets = await toolLoop('configure_plugin',{targetId:'local',pluginId:'network-proxy',expectedRevision:7});
  assert.equal(packets.find(packet=>packet.kind==='tool'&&packet.name!=='discover_tools').args.expectedRevision,'7');
});

test('real Pi rejects nested config, unknown plugins and missing write revisions before dispatch', async () => {
  for (const [name,args] of [
    ['configure_plugin',{targetId:'local',pluginId:'network-proxy',config:{enabled:true}}],
    ['configure_plugin',{targetId:'local',pluginId:'unregistered-plugin',enabled:true}],
    ['write_machine_instructions',{targetId:'local',content:'replacement'}]
  ]) {
    const packets = await toolLoop(name,args);assert.equal(packets.filter(packet=>packet.kind==='tool'&&packet.name!=='discover_tools').length,0,name+' dispatched invalid arguments');
    assert.ok(packets.some(packet=>packet.type==='tool.completed'&&packet.data.isError));
  }
});
