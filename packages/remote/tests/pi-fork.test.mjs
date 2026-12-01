import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { loadPi } from '../src/pi-adapter.mjs';
import { forkPiSession } from '../src/pi-fork.mjs';

const loaded = loadPi();
async function fixture(t, settings = true) {
  const { sdk } = await loaded;
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'nervlet-pi-fork-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const cwd = path.join(root, 'project');
  const sourceDir = path.join(root, 'source');
  const targetDir = path.join(root, 'target');
  fs.mkdirSync(cwd); fs.mkdirSync(sourceDir);
  const manager = sdk.SessionManager.create(cwd, path.join(sourceDir, 'pi'));
  if (settings) {
    manager.appendModelChange('deepseek', 'deepseek-flash');
    manager.appendThinkingLevelChange('high');
  }
  const user = text => manager.appendMessage({ role: 'user', content: text, timestamp: Date.now() });
  const assistant = text => manager.appendMessage({
    role: 'assistant', content: [{ type: 'text', text }], api: 'openai-completions',
    provider: 'deepseek', model: 'deepseek-flash', stopReason: 'stop', timestamp: Date.now(),
    usage: { input: 4, output: 3, cacheRead: 0, cacheWrite: 0, totalTokens: 7,
      cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } }
  });
  return { sdk, root, cwd, sourceDir, targetDir, manager, user, assistant,
    fork: entryId => forkPiSession({ sourceDir, targetDir, cwd, entryId }, { load: () => loaded }),
    resume: () => sdk.SessionManager.continueRecent(cwd, path.join(targetDir, 'pi')) };
}

test('fork uses durable Pi entries and resumes only the history before the selected user', async t => {
  const f = await fixture(t);
  const first = f.user('first question'); f.assistant('first answer');
  const second = f.user('second question'); f.assistant('answer to exclude');
  f.user('future question'); f.assistant('future answer');
  const before = fs.readFileSync(f.manager.getSessionFile());
  const sourceStat = fs.statSync(f.manager.getSessionFile());
  const expected = f.manager.getBranch(f.manager.getEntry(second).parentId);
  const result = await f.fork(second);
  const resumed = f.resume();
  assert.equal(result.draft, 'second question');
  assert.equal(result.entryId, second);
  assert.equal(result.sourcePiSessionId, f.manager.getSessionId());
  assert.notEqual(result.piSessionId, f.manager.getSessionId());
  assert.equal(resumed.getSessionId(), result.piSessionId);
  assert.equal(resumed.getHeader().parentSession, fs.realpathSync(f.manager.getSessionFile()));
  assert.deepEqual(resumed.getEntries(), expected);
  assert.equal(resumed.getEntry(second), undefined);
  assert.equal(resumed.getEntry(first).message.content, 'first question');
  assert.deepEqual(resumed.buildSessionContext().messages.map(m => m.role), ['user', 'assistant']);
  resumed.appendMessage({ role: 'user', content: 'edited question', timestamp: Date.now() });
  assert.equal(f.resume().getLeafEntry().message.content, 'edited question');
  assert.deepEqual(fs.readFileSync(f.manager.getSessionFile()), before);
  assert.equal(fs.statSync(f.manager.getSessionFile()).mtimeMs, sourceStat.mtimeMs);
  assert.equal(fs.statSync(resumed.getSessionFile()).mode & 0o777, 0o600);
  assert.equal(fs.statSync(path.join(f.targetDir, 'pi')).mode & 0o777, 0o700);
});

test('forking the first user with a null parent persists a resumable empty Pi context', async t => {
  const f = await fixture(t, false);
  const first = f.user('first draft'); f.assistant('excluded');
  const result = await f.fork(first);
  assert.equal(result.parentEntryId, null);
  assert.deepEqual(f.resume().getEntries(), []);
  assert.deepEqual(f.resume().buildSessionContext().messages, []);
  assert.equal(f.resume().getSessionId(), result.piSessionId);
  f.resume().appendMessage({ role: 'user', content: 'new first prompt', timestamp: Date.now() });
  assert.equal(f.resume().getEntries().length, 1);
});

test('forking first user retains prior model settings without adding a previous message', async t => {
  const f = await fixture(t);
  const first = f.user('initial'); f.assistant('excluded');
  await f.fork(first);
  assert.deepEqual(f.resume().buildSessionContext(), {
    messages: [], thinkingLevel: 'high', model: { provider: 'deepseek', modelId: 'deepseek-flash' }
  });
});

test('fork after compaction preserves the SDK summary, kept messages and tool-result context', async t => {
  const f = await fixture(t);
  f.user('old text'); f.assistant('old response');
  const kept = f.user('keep this question'); f.assistant('kept response');
  const compacted = f.manager.appendCompaction('Earlier work summary', kept, 12000, { fixture: true });
  f.manager.appendMessage({
    role: 'toolResult', toolCallId: 'call-1', toolName: 'read',
    content: [{ type: 'text', text: 'authoritative tool output' }], details: { fixture: true },
    isError: false, timestamp: Date.now()
  });
  const forkFrom = f.user('next step'); f.assistant('future answer');
  const expected = f.sdk.SessionManager.inMemory(f.cwd, undefined, [
    f.manager.getHeader(), ...f.manager.getBranch(f.manager.getEntry(forkFrom).parentId)
  ]).buildSessionContext();
  await f.fork(forkFrom);
  assert.deepEqual(f.resume().buildSessionContext(), expected);
  assert.equal(f.resume().getEntry(compacted).summary, 'Earlier work summary');
  assert.ok(f.resume().buildSessionContext().messages.some(m => m.role === 'toolResult'));
  assert.equal(f.resume().getEntry(forkFrom), undefined);
});

test('forking a message summarized by later compaction restores its original historical context', async t => {
  const f = await fixture(t);
  f.user('early question'); f.assistant('early answer');
  const chosen = f.user('historical question'); f.assistant('later answer');
  const kept = f.user('newer question'); f.assistant('newer answer');
  f.manager.appendCompaction('Summary that includes historical future', kept, 25000);
  f.user('latest question'); f.assistant('latest answer');
  await f.fork(chosen);
  const context = f.resume().buildSessionContext();
  assert.deepEqual(context.messages.map(m => m.role), ['user', 'assistant']);
  assert.equal(context.messages[0].content, 'early question');
  assert.equal(f.resume().getEntries().some(e => e.type === 'compaction'), false);
});

test('fork rejects assistant IDs, missing IDs and users on abandoned branches', async t => {
  const f = await fixture(t);
  f.user('root'); const base = f.assistant('base answer');
  const abandoned = f.user('abandoned question'); f.assistant('abandoned answer');
  f.manager.branch(base);
  const active = f.user('active question'); const assistant = f.assistant('active answer');
  for (const entryId of [abandoned, assistant, 'not-an-entry']) {
    await assert.rejects(() => f.fork(entryId), { code: 'FORK_MESSAGE_UNAVAILABLE' });
    assert.equal(fs.existsSync(f.targetDir), false);
  }
  await f.fork(active);
  assert.equal(f.resume().getEntry(abandoned), undefined);
});

test('fork selects the same latest Pi session as continueRecent and never falls back to stale history', async t => {
  const f = await fixture(t);
  const stale = f.user('stale'); f.assistant('stale answer');
  fs.utimesSync(f.manager.getSessionFile(), new Date(1000), new Date(1000));
  const newer = f.sdk.SessionManager.create(f.cwd, path.join(f.sourceDir, 'pi'));
  const active = newer.appendMessage({ role: 'user', content: 'active', timestamp: Date.now() });
  // A persisted empty/start-only history is valid and must beat older full history.
  fs.writeFileSync(newer.getSessionFile(), [newer.getHeader(), ...newer.getEntries()].map(e => JSON.stringify(e)).join('\n') + '\n');
  assert.equal(f.sdk.SessionManager.continueRecent(f.cwd, path.join(f.sourceDir, 'pi')).getSessionId(), newer.getSessionId());
  await assert.rejects(() => f.fork(stale), { code: 'FORK_MESSAGE_UNAVAILABLE' });
  await f.fork(active);
  assert.deepEqual(f.resume().getEntries(), []);
});

test('fork refuses existing target history and leaves both histories intact', async t => {
  const f = await fixture(t);
  const chosen = f.user('draft'); f.assistant('answer');
  await f.fork(chosen);
  const file = f.resume().getSessionFile();
  const before = fs.readFileSync(file);
  await assert.rejects(() => f.fork(chosen), { code: 'FORK_TARGET_EXISTS' });
  assert.deepEqual(fs.readFileSync(file), before);
});

test('fork ignores a concurrent partial tail, even if it parses, but cannot anchor to it', async t => {
  const f = await fixture(t);
  f.user('older question'); f.assistant('older answer');
  const chosen = f.user('saved question'); const tail = f.assistant('live answer');
  const file = f.manager.getSessionFile();
  fs.appendFileSync(file, JSON.stringify({type:'message', id:'uncommitted', parentId:tail,
    message:{role:'user', content:'missing final newline'}}));
  const before = fs.readFileSync(file);
  await assert.rejects(() => f.fork('uncommitted'), {code:'FORK_MESSAGE_UNAVAILABLE'});
  assert.equal(fs.existsSync(f.targetDir), false);
  assert.equal((await f.fork(chosen)).draft, 'saved question');
  assert.deepEqual(f.resume().buildSessionContext().messages.map(m => m.role), ['user', 'assistant']);
  assert.deepEqual(fs.readFileSync(file), before);
});

test('fork rejects incomplete parent chains and malformed persisted lines without creating target', async t => {
  const f = await fixture(t);
  const chosen = f.user('draft'); f.assistant('answer');
  const file = f.manager.getSessionFile();
  const original = fs.readFileSync(file, 'utf8');
  fs.appendFileSync(file, '{incomplete\n');
  await assert.rejects(() => f.fork(chosen), { code: 'FORK_HISTORY_INVALID' });
  const records = original.trim().split('\n').map(line => JSON.parse(line));
  records.at(-1).parentId = records.at(-1).id;
  fs.writeFileSync(file, records.map(e => JSON.stringify(e)).join('\n') + '\n');
  await assert.rejects(() => f.fork(chosen), { code: 'FORK_HISTORY_INVALID' });
  assert.equal(fs.existsSync(f.targetDir), false);
});

test('fork requires a durable Pi entry ID, never guesses from matching prompt text', async t => {
  const f = await fixture(t);
  f.user('same question'); f.assistant('answer');
  const before = fs.readFileSync(f.manager.getSessionFile());
  for (const entryId of [undefined, '']) await assert.rejects(() => forkPiSession({
    sourceDir: f.sourceDir, targetDir: f.targetDir, cwd: f.cwd, entryId,
    userMessages: ['same question'], userIndex: 0
  }, { load: () => loaded }), { code: 'INVALID_ARGUMENT' });
  assert.equal(fs.existsSync(f.targetDir), false);
  assert.deepEqual(fs.readFileSync(f.manager.getSessionFile()), before);
});

test('a supplied durable ID is authoritative and does not fall back to a legacy text match', async t => {
  const f = await fixture(t);
  f.user('one'); f.assistant('answer');
  await assert.rejects(() => forkPiSession({
    sourceDir: f.sourceDir, targetDir: f.targetDir, cwd: f.cwd,
    entryId: 'not-an-entry', userMessages: ['one'], userIndex: 0
  }, { load: () => loaded }), { code: 'FORK_MESSAGE_UNAVAILABLE' });
});

test('fork rejects a target inside the source before changing any source directories', async t => {
  const f = await fixture(t);
  const chosen = f.user('draft'); f.assistant('answer');
  const targetDir = path.join(f.sourceDir, 'must-not-exist', 'child');
  await assert.rejects(() => forkPiSession({
    sourceDir: f.sourceDir, targetDir, cwd: f.cwd, entryId: chosen
  }, { load: () => loaded }), { code: 'INVALID_ARGUMENT' });
  assert.equal(fs.existsSync(path.dirname(targetDir)), false);
});


test('Pi fork preserves context edits while retaining the original transcript', async t=>{
 const f=await fixture(t);
 const omitted=f.user('omit from model');f.assistant('old answer');
 const replaced=f.user('original raw text');f.assistant('next answer');
 f.manager.appendContextEdit(omitted,null);
 const edit=f.manager.appendContextEdit(replaced,{content:'replacement for model'});
 const chosen=f.user('fork here');f.assistant('excluded future');
 const before=fs.readFileSync(f.manager.getSessionFile());
 await f.fork(chosen);const resumed=f.resume();
 assert.equal(resumed.getEntry(omitted).message.content,'omit from model');
 assert.equal(resumed.getEntry(replaced).message.content,'original raw text');
 assert.equal(resumed.getEntry(edit).type,'context_edit');
 const context=JSON.stringify(resumed.buildSessionContext().messages);
 assert.ok(context.includes('replacement for model'));
 assert.ok(!context.includes('original raw text'));assert.ok(!context.includes('omit from model'));
 assert.ok(!context.includes('excluded future'));
 assert.deepEqual(fs.readFileSync(f.manager.getSessionFile()),before);
});
