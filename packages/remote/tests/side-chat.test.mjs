import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { createServer } from 'node:http';
import { EventEmitter, once } from 'node:events';
import { EventStore } from '../src/event-store.mjs';
import { SideChatService } from '../src/side-chat-service.mjs';
import { sideChatModelContext, sideChatRequest, sideChatAnswer } from '../src/side-chat-context.mjs';
import { startDaemon } from '../src/daemon.mjs';
import { JsonLineDecoder, sendFrame } from '../src/jsonl.mjs';
import { API_VERSION } from '../src/protocol.mjs';
import { nativeHistory } from './native-history-fixture.mjs';

const model = { provider: 'deepseek', modelId: 'deepseek-flash' };
const params = { sessionId: 's', requestId: 'side-one', model, prompt: 'What did the tool find?', credential: { apiKey: 'test-credential' } };
class Child extends EventEmitter {
  send(value, ack) { this.value = value; ack?.(); }
  kill() { this.killed = true; this.emit('exit'); }
}
function rootFor(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-side-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return root;
}
function seed(store, root) {
  store.ensure({ sessionId: 's', cwd: root, title: 'Main' });
  const run = store.begin('s', 'main-request', 'Keep editing', model);
  const native = nativeHistory(store.directory('s'), root, run);
  native.user('Keep editing');
  native.assistant([{ type: 'thinking', thinking: 'private reasoning' }, { type: 'toolCall', id: 'call-1', name: 'bash', arguments: {} }]);
  native.result('call-1', 'Config is in settings.json');
  native.append('message', { message: { role: 'assistant', stopReason: 'aborted', content: [{ type: 'text', text: 'aborted partial' }] } });
  store.append('s', run, 'message.delta', { messageId: 'partial', contentType: 'text', contentIndex: 0, delta: 'uncommitted stream' });
  fs.appendFileSync(native.file, '{"type":"message","message":{"content":"partial line"');
  return { run, native };
}

test('side context uses committed text and tool results, without editing the running branch', async t => {
  const root = rootFor(t), store = new EventStore(root);
  const { run, native } = seed(store, root);
  const before = store.snapshot('s');
  const bytes = fs.readFileSync(native.file);
  const children = [];
  const side = new SideChatService(store, { workerFactory: () => { const child = new Child(); children.push(child); return child; } });
  t.after(() => side.close());
  const owner = {};
  const pending = side.ask({ ...params, sideTurns: [{ question: 'Why?', answer: 'Use existing results.' }] }, owner);
  const config = children[0].value;
  assert.deepEqual(config.context, [
    { role: 'user', text: 'Keep editing' },
    { role: 'toolResult', text: 'Config is in settings.json' },
  ]);
  assert.equal(config.request.previous[0].question, 'Why?');
  await assert.rejects(side.ask(params, owner), { code: 'SIDE_CHAT_BUSY' });
  assert.equal(side.cancel(params, {}), false);
  assert.equal(side.cancel({ ...params, requestId: 'wrong' }, owner), false);
  children[0].emit('message', { sideAnswer: 'settings.json' });
  assert.deepEqual(await pending, { sideAnswer: 'settings.json' });
  assert.deepEqual(store.snapshot('s'), before);
  assert.equal(store.snapshot('s').activeRunId, run);
  assert.deepEqual(fs.readFileSync(native.file), bytes);
  const second = side.ask({ ...params, requestId: 'next' }, owner);
  assert.equal(side.cancel(params, owner), false);
  side.closeOwner(owner);
  assert.deepEqual(await second, { sideAnswer: null });
  assert.equal(children[1].killed, true);
});

test('model context is bounded and does not provide tools or forward reasoning and image blocks', () => {
  const passages = Array.from({ length: 70 }, (_, i) => ({ role: 'toolResult', text: i + ':' + 'x'.repeat(5000) }));
  const context = sideChatModelContext('Why?', [{ question: 'Earlier', answer: 'From the side' }], passages);
  assert.equal(context.tools, undefined);
  const { recentMainChat, earlierSideChat, question } = JSON.parse(context.messages[0].content[0].text);
  assert.equal(question, 'Why?');
  assert.equal(earlierSideChat[0].answer, 'From the side');
  assert.match(recentMainChat.at(-1).text, /^69:/);
  assert.ok(recentMainChat.reduce((n, item) => n + item.text.length, 0) < 24000);
  assert.equal(sideChatAnswer({ stopReason: 'stop', content: [{ type: 'thinking', thinking: 'hidden' }, { type: 'toolCall' }, { type: 'text', text: 'visible' }] }), 'visible');
  assert.throws(() => sideChatRequest('x'.repeat(4001)));
  assert.throws(() => sideChatRequest('Question?', new Array(5).fill({ question: 'x', answer: 'y' })));
});

test('daemon answers through the selected provider without RPC serialization or a new session', { timeout: 12000 }, async t => {
  const root = rootFor(t);
  let requestBody, reply;
  const provider = createServer((req, res) => {
    let body = '';
    req.on('data', chunk => { body += chunk; });
    req.on('end', () => {
      requestBody = JSON.parse(body);
      reply = () => {
        res.writeHead(200, { 'content-type': 'text/event-stream' });
        const chunk = { id: 'side-test', object: 'chat.completion.chunk', created: 1, model: model.modelId };
        res.end('data: ' + JSON.stringify({ ...chunk, choices: [{ index: 0, delta: { role: 'assistant', content: 'It found settings.json.' }, finish_reason: null }] }) +
          '\n\ndata: ' + JSON.stringify({ ...chunk, choices: [{ index: 0, delta: {}, finish_reason: 'stop' }] }) + '\n\ndata: [DONE]\n\n');
      };
    });
  });
  provider.listen(0, '127.0.0.1'); await once(provider, 'listening');
  t.after(async () => { provider.closeAllConnections(); await new Promise(r => provider.close(r)); });
  const daemon = await startDaemon({ dataDir: path.join(root, 'daemon') });
  const socket = net.createConnection(daemon.paths.socket);
  t.after(async () => { socket.destroy(); await daemon.close(); });
  const { run } = seed(daemon.store, root);
  await once(socket, 'connect');
  const pending = new Map();
  const decoder = new JsonLineDecoder(packet => pending.get(packet.id)?.(packet), error => { throw error; });
  socket.on('data', bytes => decoder.push(bytes));
  let serial = 0;
  function rpc(method, args = {}) {
    const id = String(++serial);
    return new Promise((resolve, reject) => {
      pending.set(id, packet => { pending.delete(id); packet.error ? reject(Error(packet.error.message)) : resolve(packet.result); });
      sendFrame(socket, { v: 3, id, method, params: args });
    });
  }
  const hello = await rpc('hello', { protocolVersion: 3, apiVersion: API_VERSION });
  assert.ok(hello.capabilities.includes('session.side'));
  const side = rpc('session.side.ask', { ...params, model: { ...model, baseUrl: 'http://127.0.0.1:' + provider.address().port + '/v1' } });
  const main = await rpc('session.read', { sessionId: 's' });
  assert.equal(main.activeRunId, run);
  for (let i = 0; !reply && i < 100; i++) await new Promise(r => setTimeout(r, 25));
  assert.equal(typeof reply, 'function');
  assert.equal(requestBody.tools, undefined);
  assert.match(JSON.stringify(requestBody.messages), /Config is in settings.json/);
  assert.doesNotMatch(JSON.stringify(requestBody.messages), /private reasoning|uncommitted stream|aborted partial/);
  reply();
  assert.deepEqual(await side, { sideAnswer: 'It found settings.json.' });
  assert.equal(daemon.store.list().length, 1);
  assert.deepEqual(await rpc('session.read', { sessionId: 's' }), main);
});
