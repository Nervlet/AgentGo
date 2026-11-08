import { test } from 'node:test';
import assert from 'node:assert/strict';
import { Harness, MemoryStorage, createRegistry } from '@earendil-works/pi-durable';
import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { createDurableEvents } from '../src/durable-events.mjs';

const assistant = text => ({role:'assistant', content:[{type:'text',text}], timestamp:0});
const view = (entries = [], live = {}) => ({entries, docs:{'pi.live':live}});

test('view revisions stream one message and publish each completed tool and image once', async () => {
  const events = [];
  const publish = createDurableEvents({}, view(), async event => events.push(event), context);
  const partial = text => view([], {run:{taskId:1}, generation:{attempt:0,message:assistant(text)}});
  await publish(partial('a')); await publish(partial('answer'));
  const answer = {id:2,model:[{...assistant('answer'),content:[{type:'text',text:'answer'}, {type:'toolCall',id:'call',name:'codemode',arguments:{code:'text(1)'}}]}]};
  const live = output => ({tools:[{callId:'call',name:'codemode',status:'running',output}]});
  await publish(view([answer], live('first')));
  await publish(view([answer], live('first')));
  await publish(view([answer], live('more')));
  const result = {id:3,model:[{role:'toolResult',toolCallId:'call',toolName:'codemode',content:[{type:'text',text:'done'},{type:'image',mimeType:'image/png',data:'YQ=='}]}]};
  await publish(view([answer,result], {tools:[{callId:'call',name:'codemode',status:'done',entry:3}]}));
  await publish(view([answer,result]));
  assert.deepEqual(events.map(e => e.type), ['message_start','message_replace','message_end','tool_execution_start','tool_execution_update','tool_execution_update','tool_execution_end']);
  assert.deepEqual(events.find(e => e.type === 'tool_execution_start').args, {code:'text(1)'});
  assert.equal(events.at(-1).content[0].detailRef, 'durable-3-0:1');
});

test('a folded view recovers multiple pages of missed results in order without replaying history', async t => {
  const harness = await Harness.open(new MemoryStorage(), {registry:createRegistry(),models:{getAuth:async () => undefined,getModel:() => undefined,streamSimple:() => {throw Error("No generation expected");}}}, context);
  t.after(() => harness.close(context));
  const root = await harness.root(context);
  const append = (tx, text) => tx.appendEntry(root.id, {kind:'pi.assistant',model:[assistant(text)]});
  await root.commit(tx => append(tx, 'history'), context);
  const watch = await root.watch(context, {min:2,max:3});
  const events = [], publish = createDurableEvents(root, watch.value, async e => events.push(e), context);
  await watch.stop();
  await root.commit(async tx => {for(let i=0;i<205;i++) await append(tx, String(i));}, context);
  const latest = await root.watch(context, {min:2,max:3});
  await publish(latest.value); await publish(latest.value); await latest.stop();
  assert.deepEqual(events.filter(e => e.type === 'message_end').map(e => e.message.content[0].text), Array.from({length:205}, (_,i) => String(i)));
  assert.equal(events.filter(e => e.type === 'message_start').length, 205);
});
