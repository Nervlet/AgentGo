import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parseMarkdown } from '../../packages/chat-markdown/src/index.js';
import { conversationListModel, presentationModel, frameModel } from '../helpers/conversation-list-model.mjs';

const plain = value => JSON.parse(JSON.stringify(value));
function fixture(registerImmediately = true) {
  let parses = 0;
  const { ConversationListData } = conversationListModel(source => { parses++; return parseMarkdown(source); });
  const data = new ConversationListData(), changes = [];
  // ArkUI binds one update API family to each LazyForEach listener for its lifetime.
  let notificationFamily;
  const useFamily = family => {
    if (notificationFamily && notificationFamily !== family) throw new Error('onDatasetChange cannot be used with other interface');
    notificationFamily = family;
  };
  const listener = {
    onDataReloaded() { useFamily('legacy'); changes.push({ type: 'reload' }); },
    onDatasetChange(operations) { useFamily('batch'); changes.push(...plain(operations)); }
  };
  const register = () => data.registerDataChangeListener(listener);
  if (registerImmediately) register();
  return { data, changes, register, parses: () => parses };
}
const message = (id, text, role = 'assistant') => new presentationModel.ChatMessageState({ id, role, text, content: [{ type: 'text', text }], time: '12:00' });
const rows = data => Array.from({ length: data.totalCount() }, (_, i) => data.getData(i));

test('only adjacent, settled process and file disclosures share a connector as the same rows update', () => {
  const { data } = fixture();
  const turn = new presentationModel.ChatMessageState({
    id: 'run', kind: 'process', role: 'assistant', text: '', time: '',
    items: [{ id: 'item', block: { type: 'text', text: 'Read the project' }, time: '' }], turnChanges: { turnId: 't', fileCount: 2 }
  });
  const linkedKinds = () => {
    data.update('task', [turn]);
    return rows(data).filter(row => row.linkedStep).map(row => row.kind);
  };
  assert.deepEqual(linkedKinds(), ['process', 'changedFiles']);
  const first = rows(data)[1];
  turn.expanded = true;
  assert.deepEqual(linkedKinds(), []);
  turn.expanded = false;
  turn.running = true;
  assert.deepEqual(linkedKinds(), []);
  turn.running = false;
  assert.deepEqual(linkedKinds(), ['process', 'changedFiles']);
  assert.equal(rows(data)[1], first);
  turn.changeCount = 0;
  assert.deepEqual(linkedKinds(), []);
  turn.changeCount = 1;
  turn.items = [];
  assert.deepEqual(linkedKinds(), []);
});

test('recovery shares the partial answer footer and removes the duplicate interruption notice', () => {
  const h = fixture(), answer = message('stopped', 'Partial answer'); answer.status = 'interrupted';
  h.data.update('task', [answer], answer.id);
  assert.equal(rows(h.data).filter(row => row.kind === 'replyActions').length, 1);
  assert.equal(rows(h.data).some(row => row.kind === 'notice'), false);
  const footer = rows(h.data).at(-1);
  h.data.update('task', [answer]);
  assert.equal(rows(h.data).at(-1), footer, 'the copy footer keeps its identity when recovery is hidden');
  assert.equal(rows(h.data).some(row => row.kind === 'notice'), true, 'historical stops retain their notice');
});

test('recovery remains available without answer text and disappears when that turn is no longer active', () => {
  const h = fixture();
  for (const tail of [message('input', 'Question', 'user'),
    new presentationModel.ChatMessageState({ id: 'failure', role: 'assistant', text: '', time: '', error: 'Unavailable', content: [] }),
    new presentationModel.ChatMessageState({ id: 'tools', role: 'assistant', kind: 'process', text: '', time: '', items: [] })]) {
    h.data.update('task', [tail], tail.id);
    assert.equal(rows(h.data).at(-1).kind, tail.error ? 'error' : 'replyActions');
    assert.equal(rows(h.data).at(-1).message, tail);
    assert.equal(presentationModel.assistantReplyText(tail), '', 'no empty copy action is presented');
    h.data.update('task', [tail]);
    assert.equal(rows(h.data).some(row => row.kind === 'replyActions'), false);
  }
});

test('user image details belong to the message and do not create standalone process or detail rows', () => {
  const h=fixture();
  const picture = new presentationModel.ChatMessageState({id:'photo',role:'user',text:'看看图片',time:'12:00',
    content:[{type:'text',text:'看看图片'},{type:'image',mimeType:'image/png',detailRef:'entry:1'}],
    attachments:[{id:'photo:image:0',name:'图片',path:'',mimeType:'image/png',source:'',detailRef:'entry:1'}]});
  h.data.update('task',[picture]);
  assert.deepEqual(rows(h.data).map(row=>row.kind),['message']);
  picture.blocks[1].expanded=true;h.data.update('task',[picture]);
  assert.equal(h.data.totalCount(),1);
});

test('1000-message history exposes lazy rows with stable message indexes and no width-dependent parsing', () => {
  const h = fixture();
  const messages = Array.from({ length: 1000 }, (_, i) => message('m' + i, 'Paragraph ' + i + '\n\nSecond paragraph', i % 2 ? 'assistant' : 'user'));
  h.data.update('task', messages);
  assert.equal(h.data.totalCount(), 2500); assert.equal(h.parses(), 500);
  const original = rows(h.data); h.changes.length = 0;
  for (let width = 280; width <= 800; width += 10) {
    // The list measures only its currently mounted rows when the available width changes.
    for (let i = 1300; i < 1310; i++) h.data.measure(h.data.getData(i).id, 40 + 800 / width);
  }
  assert.equal(h.parses(), 500); assert.deepEqual(h.changes, []);
  assert.equal(h.data.messageIndex('m999'), 2496);
  h.data.update('task', messages);
  rows(h.data).forEach((row, i) => assert.equal(row, original[i]));
  assert.equal(h.parses(), 500); assert.deepEqual(h.changes, []);
});

test('a multi-page reply is broken into independent paragraph, code and table rows without changing content', () => {
  const h = fixture();
  const source = 'Intro\n\n```js\nconst n = 1;\n```\n\n| A | B |\n| - | - |\n| 1 | 2 |\n\n' +
    Array.from({ length: 300 }, (_, i) => 'Paragraph ' + i).join('\n\n');
  h.data.update('task', [message('long', source)]);
  assert.equal(h.data.totalCount(), 305);
  assert.equal(h.data.getData(0).kind, 'header');
  assert.equal(h.data.getData(2).markdown.code, 'const n = 1;\n');
  assert.equal(h.data.getData(3).markdown.kind, 'table');
  assert.equal(h.data.getData(303).markdown.runs[0].text, 'Paragraph 299');
  assert.equal(h.data.getData(304).kind, 'replyActions');
  assert.equal(presentationModel.assistantReplyText(h.data.getData(304).message), source);
  assert.equal(new Set(rows(h.data).map(row => row.id)).size, h.data.totalCount());
});

test('streaming mutates only the changed Markdown block and appends rows without reloading history', () => {
  const h = fixture(), first = message('first', 'Unaffected'), last = message('last', 'Stable\n\nGrowing');
  h.data.update('task', [first, last]);
  const original = rows(h.data); h.changes.length = 0;
  last.update({ id: 'last', role: 'assistant', text: 'Stable\n\nGrowing text', content: [{ type: 'text', text: 'Stable\n\nGrowing text' }], time: '12:00' });
  h.data.update('task', [first, last]);
  assert.equal(h.parses(), 3); assert.deepEqual(h.changes, []);
  assert.equal(h.data.getData(5), original[5]);
  assert.equal(h.data.getData(5).markdown.runs[0].text, 'Growing text');
  assert.equal(h.data.getData(1).markdown, original[1].markdown);
  last.update({ id: 'last', role: 'assistant', text: 'Stable\n\nGrowing text\n\nNew block', content: [{ type: 'text', text: 'Stable\n\nGrowing text\n\nNew block' }], time: '12:00' });
  h.data.update('task', [first, last]);
  assert.deepEqual(h.changes, [{ type: 'add', index: 6, count: 1 }]);
  assert.equal(h.data.getData(4), original[4]);
  assert.equal(h.data.getData(7), original[6], 'streaming retains the copy footer');
});

test('process disclosure inserts and removes only its rows, retaining following replies and expanded content state', () => {
  const h = fixture();
  const process = new presentationModel.ChatMessageState({ id: 'process', role: 'assistant', kind: 'process', text: '', time: '',
    items: [{ id: 'think', block: { type: 'thinking', text: 'First\n\nSecond' } },
      { id: 'tool', block: { type: 'toolCall', toolName: 'read', input: 'README', output: 'Result', status: 'completed' } }] });
  const reply = message('reply', 'Finished');
  h.data.update('task', [process, reply]); const replyRow = h.data.getData(2);
  process.expanded = true; h.changes.length = 0; h.data.update('task', [process, reply]);
  assert.deepEqual(h.changes, [{ type: 'add', index: 2, count: 2 }]);
  process.items[0].expanded = true; h.data.update('task', [process, reply]);
  assert.equal(rows(h.data).filter(row => row.kind === 'markdown').length, 3);
  process.items[1].expanded = true; h.data.update('task', [process, reply]);
  assert.deepEqual(rows(h.data).filter(row => row.kind === 'toolText').map(row => row.text), ['输入\nREADME', '输出预览\nResult']);
  const parsed = h.parses(); process.expanded = false; h.changes.length = 0; h.data.update('task', [process, reply]);
  assert.deepEqual(h.changes, [{ type: 'delete', index: 2, count: 6 }]);
  assert.equal(h.data.getData(2), replyRow);
  process.expanded = true; h.data.update('task', [process, reply]);
  assert.equal(h.parses(), parsed); assert.equal(process.items[0].expanded, true);
});

test('a replaced session releases its cached content, measurements and old navigation indexes', () => {
  const h = fixture(); h.data.update('first', [message('old', 'Old text')]);
  h.data.measure(h.data.getData(1).id, 10000);
  h.changes.length = 0; h.data.update('second', [message('new', 'New text')]);
  assert.equal(h.data.messageIndex('old'), -1); assert.equal(h.data.messageIndex('new'), 0);
  assert.ok(h.data.estimatedHeight() < 10000); assert.deepEqual(h.changes, [{ type: 'reload' }]);
  h.data.measure('first:old:header', 20000); assert.ok(h.data.estimatedHeight() < 10000);
});

test('frame coalescing runs the newest update once and cancelled callbacks cannot modify a new gesture', () => {
  const frame = new frameModel.FrameUpdate(), callbacks = [], updates = [];
  const context = { postFrameCallback: callback => callbacks.push(callback) };
  for (let i = 0; i < 500; i++) frame.request(context, () => updates.push(i));
  assert.equal(callbacks.length, 1); callbacks.shift().onFrame(0); assert.deepEqual(updates, [499]);
  frame.request(context, () => updates.push('stale')); const stale = callbacks.shift(); frame.cancel();
  frame.request(context, () => updates.push('new')); stale.onFrame(0); callbacks.shift().onFrame(0);
  assert.deepEqual(updates, [499, 'new']);
});


test('one mounted list can stream, switch repeatedly through empty sessions and restore its history', () => {
  const h=fixture();
  const answer=message('answer','First block');
  h.data.update('first',[answer]);
  for(let i=0;i<20;i++) {
    h.changes.length=0;
    answer.update({id:'answer',role:'assistant',text:'First block\n\nReply '+i,content:[{type:'text',text:'First block\n\nReply '+i}],time:'12:00'});
    h.data.update('first',[answer]);
    assert.equal(h.data.getData(h.data.totalCount()-2).markdown.runs[0].text,'Reply '+i);
    assert.equal(h.data.getData(h.data.totalCount()-1).kind,'replyActions');
    h.data.update('second',[message('second-user','Other question','user')]);
    h.data.update('empty',[]); assert.equal(h.data.totalCount(),0);
    h.data.update('empty',[message('draft-user','First question','user')]);
    assert.equal(h.data.messageIndex('draft-user'),0);
    h.data.update('first',[answer]); assert.equal(h.data.messageIndex('answer'),0);
    assert.ok(h.changes.some(change=>change.type==='add'));
    assert.ok(h.changes.some(change=>change.type==='reload'));
  }
});


test('late native listener registration permits batch updates followed by session switches and fork preview cancellation', () => {
  const h=fixture(false);
  const first=[message('user','Original question','user'),message('reply','Reply')];
  h.data.update('first',first); h.register();
  const continued=first.concat(message('next','Continue','user'));
  h.data.update('first',continued); assert.deepEqual(h.changes,[{type:'add',index:4,count:1}]);
  h.data.update('second',[message('other','Other session','user')]);
  h.data.update('first',continued);
  const original=rows(h.data)[0];
  h.changes.length=0; h.data.update('first',continued.slice(0,1));
  assert.deepEqual(h.changes,[{type:'delete',index:1,count:4}]);
  h.data.update('first',continued); assert.equal(h.data.getData(0),original);
  assert.deepEqual(h.changes.at(-1),{type:'add',index:1,count:4});
  h.data.update('second',[]); assert.deepEqual(h.changes.at(-1),{type:'reload'});
});

test('native user attachments keep a lazy detail row through disclosure without duplicating the user bubble',()=>{
 const h=fixture(),user=new presentationModel.ChatMessageState({id:'pi-user',role:'user',text:'See picture\n[图片]',time:'12:00',
  content:[{type:'text',text:'See picture'},{type:'text',text:'[图片]',detailRef:'native:1'}]});
 h.data.update('task',[user]);assert.deepEqual(rows(h.data).map(row=>row.kind),['message','content']);
 user.blocks[1].expanded=true;h.data.update('task',[user]);
 assert.deepEqual(rows(h.data).map(row=>row.kind),['message','content','detail']);assert.equal(rows(h.data)[2].content.detailRef,'native:1');
});
