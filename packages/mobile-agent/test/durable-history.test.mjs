import { test } from 'node:test';
import assert from 'node:assert/strict';
import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { Harness, MemoryStorage, createRegistry } from '@earendil-works/pi-durable';
import { createDurableHistory } from '../src/durable-history.mjs';

async function fixture(t, count = 120) {
  const storage = new MemoryStorage(); let read = 0;
  const scan = storage.scanEntries.bind(storage);
  storage.scanEntries = async (...args) => { const page = await scan(...args); read += page.items.length; return page; };
  const harness = await Harness.open(storage, { registry: createRegistry(), models: { getAuth: async () => undefined, getModel: () => undefined } }, context);
  t.after(() => harness.close(context));
  const root = await harness.root(context), turns = [];
  const append = (tx, role, content, extra = {}) => tx.appendEntry(root.id, { kind: role === 'toolResult' ? 'pi.tool-result' : 'pi.' + role,
    model: [{ role, content, timestamp: 1790000000000, ...extra }] });
  async function seed(from, to) {
    await root.commit(async tx => {
      for (let i = from; i < to; i++) {
        const user = await append(tx, 'user', 'question-' + i);
        const tool = await append(tx, 'assistant', [{ type: 'toolCall', id: 'call-' + i, name: 'codemode', arguments: { code: 'query' } }]);
        await append(tx, 'toolResult', [{ type: 'text', text: 'result-' + i }], { toolCallId: 'call-' + i, toolName: 'codemode', isError: false });
        const answer = await append(tx, 'assistant', [{ type: 'text', text: 'answer-' + i }]);
        await tx.createSubmission({ conversationId: root.id, requestId: 'request-' + i, type: 'input', status: 'done', entry: user.id, answer: answer.id });
        turns.push({ user, tool, answer });
      }
    }, context);
  }
  await seed(0, count);
  return { history: createDurableHistory(root, storage), turns, root, storage, append, seed,
    resetRead() { read = 0; }, get read() { return read; } };
}

test('global native history restores tool pictures and reads only the requested pixels from the current conversation',async t=>{
  const f=await fixture(t,0),data='ABCD'.repeat(20000);let result;
  await f.root.commit(async tx=>{
    const user=await f.append(tx,'user','capture');
    await f.append(tx,'assistant',[{type:'toolCall',id:'capture',name:'codemode',arguments:{}}]);
    result=await f.append(tx,'toolResult',[{type:'text',text:'ready'},{type:'image',mimeType:'image/png',data}],{toolCallId:'capture'});
    const answer=await f.append(tx,'assistant',[{type:'text',text:'done'}]);
    await tx.createSubmission({conversationId:f.root.id,requestId:'image-run',type:'input',status:'done',entry:user.id,answer:answer.id});
  },context);
  const history=createDurableHistory(f.root,f.storage),page=await history.page(),ref='durable-'+result.id+'-0:1';
  assert.ok(JSON.stringify(page).length<3000);
  assert.deepEqual(page.messages[1].content[1],{type:'image',detailRef:ref,mimeType:'image/png',toolCallId:'capture'});
  let output='',offset=0;
  do {const detail=await history.detail({detailRef:ref,offset,limit:32000});output+=detail.text;offset=detail.nextOffset;if(!detail.hasMore)break;}while(true);
  assert.equal(output,data);
  await assert.rejects(history.detail({detailRef:'durable-999999-0:1'}),/没有这张图片/);
  await assert.rejects(history.detail({detailRef:ref,offset:-1}),/位置无效/);
  await assert.rejects(history.detail({detailRef:ref.replace(':1',':0')}),/没有这张图片/);
});

test('latest, backward, forward and around pages keep every entry and its tool result with stable submission IDs', async t => {
  const f = await fixture(t); f.resetRead();
  const latest = await f.history.page();
  assert.equal(latest.messages.length, 40); assert.equal(latest.history.total, undefined); assert.ok(latest.history.before); assert.equal(latest.history.after, undefined);
  assert.ok(f.read < 70, 'the first frame must not read the complete transcript');
  let page = latest, collected = [...page.messages];
  while (page.history.before) {
    page = await f.history.page({ direction: 'before', cursor: page.history.before });
    assert.ok(page.messages.length <= 40); collected.unshift(...page.messages);
  }
  assert.equal(collected.length, 360); assert.equal(new Set(collected.map(message => message.id)).size, 360);
  for (let i = 0; i < 120; i++) {
    const [user, tool, answer] = collected.slice(i * 3, i * 3 + 3);
    assert.equal(user.text, 'question-' + i); assert.equal(answer.text, 'answer-' + i);
    assert.equal(tool.content[0].status, 'completed'); assert.equal(tool.content[0].output, 'result-' + i);
    assert.deepEqual([user.runId, tool.runId, answer.runId], Array(3).fill('request-' + i));
  }
  const forward = [...page.messages];
  while (page.history.after) { page = await f.history.page({ direction: 'after', cursor: page.history.after }); forward.push(...page.messages); }
  assert.deepEqual(forward, collected);
  const around = await f.history.page({ direction: 'around', entryId: String(f.turns[47].tool.id) });
  assert.equal(around.messages[0].runId, 'request-47'); assert.equal(around.messages[0].content[0].output, 'result-47');
  assert.ok(around.history.before); assert.ok(around.history.after);
});

test('simultaneous initial page and live projection share a complete submission index', async t => {
  const f = await fixture(t, 230);
  const [page, delta] = await Promise.all([f.history.page(), f.history.delta('request-229')]);
  assert.deepEqual(page.messages, delta.messages);
  assert.ok(page.messages.every(message => message.runId.startsWith('request-')));
});

test('live projections send only changed entries, including a later result for an existing tool call', async t => {
  const f = await fixture(t); await f.history.delta('request-119');
  assert.equal((await f.history.delta('request-119')).messages.length, 0);
  await f.seed(120, 121); f.resetRead();
  const added = await f.history.delta('request-120');
  assert.equal(added.messages.length, 3); assert.ok(added.messages.every(message => message.runId === 'request-120'));
  assert.ok(f.read < 10, 'a new turn reads only new entries and cursor probes');
  assert.equal((await f.history.delta('request-120')).messages.length, 0);
  await f.root.commit(tx => f.append(tx, 'assistant', [{ type: 'toolCall', id: 'late', name: 'codemode', arguments: {} }]), context);
  const pending = await f.history.delta('request-120', { tools: [{ callId: 'late', status: 'running', output: 'partial' }] });
  assert.equal(pending.messages.length, 1); assert.equal(pending.messages[0].content[0].status, 'running');
  await f.root.commit(tx => f.append(tx, 'toolResult', [{ type: 'text', text: 'committed result' }], { toolCallId: 'late', toolName: 'codemode' }), context);
  const completed = await f.history.delta('request-120');
  assert.equal(completed.messages.length, 1); assert.equal(completed.messages[0].id, pending.messages[0].id);
  assert.equal(completed.messages[0].content[0].output, 'committed result'); assert.equal(completed.messages[0].content[0].status, 'completed');
});

test('navigation spans the full conversation and freezes its revision across new live replies', async t => {
  const f = await fixture(t, 230), first = await f.history.navigation();
  assert.equal(first.anchors.length, 400); assert.equal(first.total, 460); assert.equal(first.hasMore, true);
  await f.seed(230, 231);
  const rest = await f.history.navigation('request-230', first.nextOffset, first.revision);
  assert.equal(rest.revision, first.revision); assert.equal(rest.total, 460); assert.equal(rest.anchors.length, 60); assert.equal(rest.hasMore, false);
  const all = [...first.anchors, ...rest.anchors];
  for (let i = 0; i < all.length; i++) { assert.equal(all[i].messageIndex, i); assert.equal(all[i].text, (i % 2 ? 'answer-' : 'question-') + Math.floor(i / 2)); }
  assert.equal((await f.history.navigation('request-230')).total, 462);
});

test('a checkpoint burst larger than the cached tail sends every new message exactly once', async t => {
  const f = await fixture(t); await f.history.delta('request-119');
  await f.root.commit(async tx => {
    for (let i = 0; i < 65; i++) await f.append(tx, 'assistant', [{type:'text',text:'checkpoint-' + i}]);
  }, context);
  const patch = await f.history.delta('request-119');
  assert.equal(patch.messages.length, 65);
  assert.deepEqual(patch.messages.map(message => message.text), Array.from({length:65}, (_, i) => 'checkpoint-' + i));
  assert.ok(patch.messages.every(message => message.runId === 'request-119'));
  assert.equal((await f.history.delta('request-119')).messages.length, 0);
});

test('large message pages stop at a visible entry boundary and reject invalid cursors', async t => {
  const f = await fixture(t, 0);
  await f.root.commit(async tx => { for (let i = 0; i < 60; i++) await f.append(tx, 'user', 'x'.repeat(100000)); }, context);
  const page = await f.history.page(); assert.ok(page.messages.length < 40); assert.ok(page.history.before);
  assert.ok(JSON.stringify(page).length < 4 * 1024 * 1024);
  for (const cursor of ['-1', '0', 'NaN', '1.1', '01', '9007199254740992']) await assert.rejects(f.history.page({ direction: 'before', cursor }), /无效/);
});
