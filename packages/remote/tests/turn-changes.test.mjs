import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {execFileSync} from 'node:child_process';
import {TurnChangeStore, turnChangesExtension} from '../src/turn-changes.mjs';
import {PiHistory} from '../src/pi-history.mjs';
import {forkPiSession} from '../src/pi-fork.mjs';
import {SessionManager} from '@earendil-works/pi-coding-agent';

function fixture(t, repository = true) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-turn-changes-'));
  t.after(() => fs.rmSync(root, {recursive:true, force:true}));
  const cwd = path.join(root, 'project'), sessionDir = path.join(root, 'session');
  fs.mkdirSync(cwd); fs.mkdirSync(sessionDir);
  const git = (...args) => execFileSync('git', args, {cwd, encoding:'utf8'});
  if (repository) { git('init', '-q'); git('config', 'user.name', 'Fixture'); git('config', 'user.email', 'fixture@example.invalid'); }
  const write = (name, text) => fs.writeFileSync(path.join(cwd, name), text);
  return {root, cwd, sessionDir, git, write, store:new TurnChangeStore(sessionDir, cwd)};
}

test('turn snapshots preserve the dirty baseline and survive commits, later edits and deletions', async t => {
  const f = fixture(t);
  f.write('file.txt', 'committed\n'); f.write('gone.txt', 'delete me\n');
  f.git('add', '.'); f.git('commit', '-qm', 'baseline');
  f.write('file.txt', 'already staged\n'); f.git('add', 'file.txt'); f.write('file.txt', 'already dirty\n');
  f.write('ignored.tmp', 'do not capture'); f.write('.gitignore', '*.tmp\n');
  const originalIndex = fs.readFileSync(path.join(f.cwd, '.git/index'));
  const before = await f.store.capture();
  assert.deepEqual(fs.readFileSync(path.join(f.cwd, '.git/index')), originalIndex);
  f.write('file.txt', 'agent result\n'); f.write('new\nfile.txt', 'created\n'); fs.unlinkSync(path.join(f.cwd, 'gone.txt'));
  f.git('add', '-A'); f.git('commit', '-qm', 'agent commit');
  const after = await f.store.capture(before.root);
  const files = await f.store.files(before.tree, after.tree);
  assert.deepEqual(files.map(file => file.path).sort(), ['file.txt', 'gone.txt', 'new\nfile.txt']);
  assert.deepEqual(files.find(file => file.path === 'file.txt'), {path:'file.txt', previousPath:'', status:'M', added:1, removed:1, binary:false});
  const record = {turnId:'turn1', root:before.root, before:before.tree, after:after.tree, files, state:'completed'};
  await f.store.retain('turn1', 'before', before.tree); await f.store.retain('turn1', 'after', after.tree);
  f.write('file.txt', 'later turn\n');
  const saved = await new TurnChangeStore(f.sessionDir, f.cwd).read(record, 'file.txt');
  assert.match(saved.patch, /-already dirty\n\+agent result/); assert.doesNotMatch(saved.patch, /already staged|later turn|committed/);
  assert.equal(f.git('status', '--porcelain').trim(), 'M file.txt');
});

test('snapshots support ordinary directories, renamed files, binary data and subdirectory projects', async t => {
  const f = fixture(t, false);
  f.write('original.txt', 'same contents\n'); f.write('binary.bin', Buffer.from([0, 1, 2])); f.write('untouched.txt', 'preserved\n');
  const before = await f.store.capture();
  fs.renameSync(path.join(f.cwd, 'original.txt'), path.join(f.cwd, 'renamed.txt'));
  f.write('binary.bin', Buffer.from([0, 3, 4]));
  const after = await f.store.capture(before.root), files = await f.store.files(before.tree, after.tree);
  assert.equal(files.find(file => file.path === 'renamed.txt').previousPath, 'original.txt');
  assert.equal(files.find(file => file.path === 'binary.bin').binary, true);
  assert.equal(files.find(file => file.path === 'binary.bin').status, 'M');
  assert.equal(files.some(file => file.path === 'untouched.txt'), false);
  const g = fixture(t); fs.mkdirSync(path.join(g.cwd, 'sub')); g.write('root.txt', 'root\n'); g.write('sub/file', 'before\n');
  g.git('add', '.'); g.git('commit', '-qm', 'base');
  const store = new TurnChangeStore(g.sessionDir, path.join(g.cwd, 'sub'));
  const start = await store.capture(); g.write('sub/file', 'after\n');
  const end = await store.capture(start.root);
  assert.deepEqual((await store.files(start.tree, end.tree)).map(file => file.path), ['sub/file']);
});

test('Pi user entries delimit queued turns and native history keeps each immutable file summary', async t => {
  const f = fixture(t); f.write('a.txt', 'zero\n');
  const pi = path.join(f.sessionDir, 'pi'); fs.mkdirSync(pi);
  const manager = SessionManager.create(f.cwd, pi), handlers = new Map();
  const tracker = turnChangesExtension({cwd:f.cwd, sessionDir:f.sessionDir}, () => manager);
  tracker.extension.factory({on:(event, handler) => handlers.set(event, handler)});
  const user = async text => {
    const message = {role:'user', content:[{type:'text', text}], timestamp:Date.now()};
    await handlers.get('message_start')({message}); return manager.appendMessage(message);
  };
  const answer = async text => {
    const message = {role:'assistant', content:[{type:'text', text}], stopReason:'stop', timestamp:Date.now()};
    await handlers.get('message_start')({message}); return manager.appendMessage(message);
  };
  const first = await user('first'); await answer('first answer'); f.write('a.txt', 'one\n');
  const second = await user('queued follow-up'); await answer('second answer'); f.write('a.txt', 'two\n');
  await tracker.finish();
  const history = new PiHistory(f.sessionDir, f.cwd);
  const page = history.page();
  assert.deepEqual(page.messages.filter(message => message.role === 'assistant').map(message => message.turnChanges.turnId), [first, second]);
  assert.match((await history.changes({turnId:first, path:'a.txt'})).patch, /-zero\n\+one/);
  assert.match((await history.changes({turnId:second, path:'a.txt'})).patch, /-one\n\+two/);
  assert.equal((await history.changes()).turnId, second);
  await assert.rejects(history.changes({turnId:'not-in-branch'}), /当前会话分支/);
});

test('large file lists page independently without replacing the answer or inflating native history pages', async t => {
  const f = fixture(t), pi = path.join(f.sessionDir, 'pi'); fs.mkdirSync(pi);
  const manager = SessionManager.create(f.cwd, pi);
  const id = manager.appendMessage({role:'user',content:'many files',timestamp:Date.now()});
  manager.appendMessage({role:'assistant',content:[{type:'text',text:'Answer remains visible'}],stopReason:'stop',timestamp:Date.now()});
  const files = Array.from({length:1400}, (_, index) => ({path:'directory/'.repeat(32) + index + '.txt', previousPath:'', status:'M', added:1, removed:1, binary:false}));
  manager.appendCustomEntry('agentgo.turn-changes', {turnId:id, root:f.cwd, state:'completed', before:'unused', after:'unused', files});
  const history = new PiHistory(f.sessionDir, f.cwd), page = history.page();
  assert.ok(Buffer.byteLength(JSON.stringify(page)) < 2000);
  assert.equal(page.messages.at(-1).text, 'Answer remains visible');
  assert.equal(page.messages.at(-1).turnChanges.fileCount, 1400);
  const read = []; let result;
  do {
    result = await history.changes({turnId:id, offset:read.length});
    assert.ok(Buffer.byteLength(JSON.stringify(result)) < 300 * 1024);
    read.push(...result.files); assert.equal(result.nextOffset, read.length);
  } while (result.hasMore);
  assert.deepEqual(read, files);
  await assert.rejects(history.changes({turnId:id, offset:1401}), {code:'INVALID_CURSOR'});
});

test('large patches return a bounded preview while snapshot failures do not stop the conversation', async t => {
  const f = fixture(t, false), before = await f.store.capture();
  f.write('large.txt', ('a'.repeat(100) + '\n').repeat(20000));
  const after = await f.store.capture(before.root), files = await f.store.files(before.tree, after.tree);
  const preview = await f.store.read({turnId:'large', root:f.cwd, state:'completed', before:before.tree, after:after.tree, files}, 'large.txt');
  assert.equal(preview.truncated, true); assert.ok(preview.patch.length <= 256000); assert.match(preview.patch, /\+aaaaa/);
  const pi = path.join(f.sessionDir, 'pi'); fs.mkdirSync(pi);
  const manager = SessionManager.create(f.cwd, pi), handlers = new Map();
  const tracker = turnChangesExtension({cwd:path.join(f.root, 'missing'), sessionDir:f.sessionDir}, () => manager);
  tracker.extension.factory({on:(event, handler) => handlers.set(event, handler)});
  const user = {role:'user', content:'unavailable files', timestamp:Date.now()};
  await handlers.get('message_start')({message:user}); const id = manager.appendMessage(user);
  const answer = {role:'assistant', content:[{type:'text', text:'Answer is preserved'}], stopReason:'stop', timestamp:Date.now()};
  await handlers.get('message_start')({message:answer}); manager.appendMessage(answer); await tracker.finish();
  const history = new PiHistory(f.sessionDir, f.cwd);
  assert.equal(history.page().messages.at(-1).text, 'Answer is preserved');
  assert.equal((await history.changes({turnId:id})).state, 'unavailable');
});

test('forks retain completed turn snapshots independently and unavailable snapshots need no Git store', async t => {
  for (const completed of [true, false]) {
    const f = fixture(t, false), pi = path.join(f.sessionDir, 'pi'); fs.mkdirSync(pi);
    const manager = SessionManager.create(f.cwd, pi);
    const first = manager.appendMessage({role:'user', content:'first', timestamp:Date.now()});
    manager.appendMessage({role:'assistant', content:[{type:'text', text:'done'}], stopReason:'stop', timestamp:Date.now()});
    let record = {turnId:first, root:f.cwd, state:'unavailable', files:[], error:'Snapshot unavailable'};
    if (completed) {
      const before = await f.store.capture(); f.write('retained.txt', 'retained content\n');
      const after = await f.store.capture(before.root);
      record = {...record, state:'completed', before:before.tree, after:after.tree, files:await f.store.files(before.tree, after.tree)};
      await f.store.retain(first, 'before', before.tree); await f.store.retain(first, 'after', after.tree);
    }
    manager.appendCustomEntry('agentgo.turn-changes', record);
    const second = manager.appendMessage({role:'user', content:'fork here', timestamp:Date.now()});
    const targetDir = path.join(f.root, 'fork');
    await forkPiSession({sourceDir:f.sessionDir, targetDir, cwd:f.cwd, entryId:second});
    fs.rmSync(f.sessionDir, {recursive:true});
    const history = new PiHistory(targetDir, f.cwd), result = await history.changes({turnId:first, ...(completed ? {path:'retained.txt'} : {})});
    assert.equal(result.state, record.state);
    if (completed) assert.match(result.patch, /\+retained content/);
    await assert.rejects(history.changes({turnId:second}), {code:'TURN_NOT_FOUND'});
  }
});

test('manual recovery retains the original turn baseline and includes changes made before and after failure', async t => {
  const f=fixture(t),pi=path.join(f.sessionDir,'pi');fs.mkdirSync(pi);
  const manager=SessionManager.create(f.cwd,pi),handlers=new Map();
  const config={sessionDir:f.sessionDir,cwd:f.cwd};
  const tracker=turnChangesExtension(config,()=>manager);tracker.extension.factory({on:(type,fn)=>handlers.set(type,fn)});
  f.write('first.txt','before\n');f.write('second.txt','before\n');
  const user={role:'user',content:'Change both files',timestamp:Date.now()};
  await handlers.get('message_start')({message:user});const turn=manager.appendMessage(user);
  const reply={role:'assistant',content:[{type:'text',text:'Partial work'}],stopReason:'error',timestamp:Date.now()};
  await handlers.get('message_start')({message:reply});manager.appendMessage(reply);f.write('first.txt','after\n');await tracker.finish();
  const recovered=turnChangesExtension(config,()=>manager);recovered.resume();f.write('second.txt','after\n');await recovered.finish();
  const latest=manager.getBranch().findLast(e=>e.customType==='agentgo.turn-changes').data;
  assert.equal(latest.turnId,turn);assert.deepEqual(latest.files.map(f=>f.path),['first.txt','second.txt']);
  assert.equal(manager.getBranch().filter(e=>e.message?.role==='user').length,1);
});
