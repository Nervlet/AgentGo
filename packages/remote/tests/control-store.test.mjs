import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { EventStore } from '../src/event-store.mjs';
import { migrateControl } from '../scripts/migrate-control.mjs';
import { assertNoLegacyState, controlFile, readControl } from './helpers/control.mjs';

const model = {provider:'deepseek', modelId:'deepseek-flash'};

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-control-'));
  t.after(() => fs.rmSync(root, {recursive:true, force:true}));
  const cwd = path.join(root, 'project');
  fs.mkdirSync(cwd);
  return {root, cwd};
}

function legacyState(sessionId, cwd) {
  return {
    version: 3,
    snapshot: {sessionId, cwd, projectId:'project-1', title:'Legacy title', titleRevision:2,
      status:'idle', activeRunId:null, latestSeq:17, updatedAt:'2026-10-01T00:00:00.000Z',
      messages:[], queue:[], activity:{type:'idle'}},
    sequenceCeiling: 4095,
    requests: [['request-1', {runId:'run-1', hash:'hash-1'}]],
    runs: [['run-1', {status:'completed', updatedAt:'2026-10-01T00:00:00.000Z', error:''}]]
  };
}

test('control state survives reopen in SQLite and never writes state.json', t => {
  const {root, cwd} = fixture(t);
  const store = new EventStore(root);
  store.ensure({sessionId:'s1', cwd, projectId:'project-1', title:'Title'});
  const runId = store.begin('s1', 'request-1', 'Inspect', model);
  assert.equal(store.snapshot('s1').activeRunId, runId);
  const reopened = new EventStore(root);
  assert.equal(reopened.snapshot('s1').activeRunId, runId);
  assert.equal(reopened.record('s1').requests.get('request-1').runId, runId);
  assert.equal(fs.existsSync(controlFile(root)), true);
  assertNoLegacyState(root);
  const state = JSON.parse(readControl(root).sessions[0].snapshot);
  assert.equal(state.messages, undefined);
});

test('a failed control transaction leaves no request, run or activeRun in memory', t => {
  const {root, cwd} = fixture(t);
  const store = new EventStore(root);
  store.ensure({sessionId:'s1', cwd});
  const before = store.snapshot('s1');
  const db = new DatabaseSync(controlFile(root));
  db.exec("CREATE TRIGGER fail_request BEFORE INSERT ON requests BEGIN SELECT RAISE(ABORT,'forced'); END");
  assert.throws(() => store.begin('s1', 'retryable', 'Work', model));
  db.exec('DROP TRIGGER fail_request');
  db.close();
  assert.equal(store.record('s1').requests.has('retryable'), false);
  assert.deepEqual(store.snapshot('s1'), before);
  assert.equal(new EventStore(root).snapshot('s1').activeRunId, null);
  const runId = store.begin('s1', 'retryable', 'Work', model);
  assert.equal(new EventStore(root).record('s1').requests.get('retryable').runId, runId);
});

test('the one-time migration imports legacy state.json and removes the runtime JSON path', t => {
  const {root, cwd} = fixture(t);
  const directory = path.join(root, 'sessions', 's1');
  fs.mkdirSync(directory, {recursive:true});
  fs.writeFileSync(path.join(directory, 'state.json'), JSON.stringify(legacyState('s1', cwd)));
  fs.writeFileSync(path.join(directory, 'worker.json'), JSON.stringify({pid:12345, runId:'run-1'}));
  const result = migrateControl(root, {now:new Date('2026-10-26T00:00:00.000Z')});
  assert.equal(result.sessions, 1);
  assert.equal(result.requests, 1);
  assert.equal(result.runs, 1);
  assert.equal(result.workerLeases, 1);
  assert.equal(fs.existsSync(result.database), true);
  assert.equal(fs.existsSync(path.join(result.backup, 's1', 'state.json')), true);
  assertNoLegacyState(root);
  const store = new EventStore(root);
  assert.equal(store.snapshot('s1').title, 'Legacy title');
  assert.equal(store.snapshot('s1').titleRevision, 2);
  assert.equal(store.record('s1').requests.get('request-1').hash, 'hash-1');
  assert.equal(store.record('s1').runs.get('run-1').status, 'completed');
  assert.equal(store.snapshot('s1').latestSeq, 4095);
  assert.deepEqual(store.control.readLease('s1'), {pid:12345, runId:'run-1'});
});

test('migration is one-time and does not accept a missing legacy state', t => {
  const {root} = fixture(t);
  assert.throws(() => migrateControl(root), /没有找到需要迁移/);
  const directory = path.join(root, 'sessions', 's1');
  fs.mkdirSync(directory, {recursive:true});
  fs.writeFileSync(path.join(directory, 'state.json'), JSON.stringify(legacyState('s1', root)));
  migrateControl(root);
  assert.throws(() => migrateControl(root), /已存在/);
});
