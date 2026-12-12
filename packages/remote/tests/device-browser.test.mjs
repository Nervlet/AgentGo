import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { DeviceBrowserConnection } from '../src/device-browser.mjs';
import { EventStore } from '../src/event-store.mjs';
import { RunService } from '../src/run-service.mjs';

const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jhJ0AAAAASUVORK5CYII=';

test('device browser replies are one-shot, socket-owned and never rebound on reconnect', async () => {
  const sent = [];
  const connection = new DeviceBrowserConnection({ writableLength: 0, write: line => sent.push(JSON.parse(line)) });
  const other = new DeviceBrowserConnection({ writableLength: 0, write: () => {} });
  const controller = new AbortController();
  const bind = connection.bind('session', 'first-run', () => true);
  const pending = bind({ action: 'click', ref: 's1-1' }, controller.signal);
  const ask = sent[0].browser;
  assert.equal(ask.requestId, 'first-run');
  assert.equal(other.reply({ id: ask.id, result: { sent: true } }), false);
  await assert.rejects(bind({ action: 'snapshot' }, controller.signal), /pending/);
  assert.equal(connection.reply({ id: ask.id, result: { sent: true } }), true);
  assert.equal(connection.reply({ id: ask.id, result: { sent: true } }), false);
  assert.deepEqual(await pending, { sent: true });
  const cancelled = bind({ action: 'screenshot' }, controller.signal);
  const check = assert.rejects(cancelled, /cancelled/);
  controller.abort();
  await check;
  const signal = new AbortController().signal;
  const ended = bind({ action: 'snapshot' }, signal);
  const expectClose = assert.rejects(ended, /ended/);
  connection.reset();
  await expectClose;
  await assert.rejects(bind({ action: 'open', url: 'https://example.com' }, signal), /ended/);
  assert.equal(sent.length, 3);
});

test('real Pi and worker IPC can use the authorized browser on the originating connection', { timeout: 45000 }, async t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-browser-sdk-'));
  const store = new EventStore(path.join(root, 'data'));
  store.ensure({ sessionId: 'task', cwd: root, projectId: 'project' });
  const requests = [];
  const results = { open: { url: 'https://example.com/', sent: true }, snapshot: { title: 'Synthetic page', nodes: [
    { ref: 's1-1', tag: 'button', label: 'Test', clickable: true }
  ] }, click: { sent: true }, screenshot: { png } };
  const browser = new DeviceBrowserConnection({ writableLength: 0, write(line) {
    const { browser: request } = JSON.parse(line);
    requests.push(request);
    queueMicrotask(() => browser.reply({ id: request.id, result: results[request.action] }));
  } });
  const code = `await tools.device_browser({action:"open",url:"https://example.com/"});
const page = await tools.device_browser({action:"snapshot"});
await tools.device_browser({action:"click",ref:page.nodes[0].ref});
image((await tools.device_browser({action:"screenshot"})).image);
text(page.title);`;
  let turns = 0;
  let advertised = false;
  let scriptCompleted = false;
  const httpServer = http.createServer(async (req, res) => {
    const chunks = [];for await (const chunk of req) chunks.push(chunk);
    const body = JSON.parse(Buffer.concat(chunks));
    // Pi 1.10 lists Codemode APIs in the system prompt, not the tool description.
    advertised ||= JSON.stringify(body.messages.filter(message => message.role === 'system')).includes('device_browser');
    scriptCompleted ||= JSON.stringify(body.messages).includes('Synthetic page');
    turns++;
    res.writeHead(200, { 'content-type': 'text/event-stream' });
    const send = (delta, finish_reason = null) => res.write('data: ' + JSON.stringify({ id: 'browser-fixture', object: 'chat.completion.chunk',
      created: 1, model: 'deepseek-flash', choices: [{ index: 0, delta, finish_reason }] }) + '\n\n');
    send({ role: 'assistant' });
    if (turns === 1) {
      send({ tool_calls: [{ index: 0, id: 'browser-tool', type: 'function', function: { name: 'codemode', arguments: JSON.stringify({ code }) } }] });
      send({}, 'tool_calls');
    } else { send({ content: 'Synthetic browser turn complete.' }); send({}, 'stop'); }
    res.end('data: [DONE]\n\n');
  });
  await new Promise(resolve => httpServer.listen(0, '127.0.0.1', resolve));
  const runs = new RunService(store, { resourceHome: root });
  t.after(async () => {
    await runs.shutdown();browser.reset();httpServer.closeAllConnections();
    await new Promise(resolve => httpServer.close(resolve));fs.rmSync(root, { recursive: true, force: true });
  });
  const accepted = runs.start({ sessionId: 'task', requestId: 'browser-run', prompt: 'Use the authorized synthetic test page.',
    model: { provider: 'deepseek', modelId: 'deepseek-flash', baseUrl: `http://127.0.0.1:${httpServer.address().port}/v1` },
    credential: { apiKey: 'synthetic-browser-test-key' }
  }, 'prompt', browser.bind('task', 'browser-run', () => true));
  assert.equal(accepted.accepted, true);
  const deadline = Date.now() + 33000;
  while (runs.active.size && Date.now() < deadline) await delay(20);
  assert.equal(runs.active.size, 0);
  const snapshot = store.snapshot('task');
  assert.equal(snapshot.status, 'idle', JSON.stringify(snapshot.lastError));
  assert.ok(advertised, 'Codemode must advertise the browser tool for an authorized run');
  assert.ok(scriptCompleted, 'The projected page text reaches the following model request after the screenshot');
  assert.match(fs.readFileSync(store.record('task').history.file, 'utf8'), /"mimeType":"image\/png"/);
  assert.deepEqual(requests.map(request => request.action), ['open', 'snapshot', 'click', 'screenshot']);
  assert.ok(requests.every(request => request.sessionId === 'task' && request.requestId === 'browser-run'));
  assert.ok(snapshot.messages.flatMap(message => message.content ?? []).some(block => block.type === 'toolCall'));
  assert.equal(turns, 2);
});
