import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { loadEts } from '../helpers/ets-loader.mjs';
import { openNativeDurableStorage } from '../../packages/mobile-agent/src/durable-storage.mjs';

async function harness(t) {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-rdb-'));
  const relationalStore = { SecurityLevel: { S2: 2 }, async getRdbStore(_context, config) {
    const db = new DatabaseSync(path.join(directory, config.name));
    return { executeSql: async (sql, values = []) => values.length ? db.prepare(sql).run(...values) : db.exec(sql),
      beginTransaction: () => db.exec('BEGIN IMMEDIATE'), commit: () => db.exec('COMMIT'), rollBack: () => db.exec('ROLLBACK'), close: async () => db.close(),
      querySql: async (sql, values = []) => {
        const statement = db.prepare(sql), rows = statement.all(...values); let index = -1;
        return { columnNames: statement.columns().map(column => column.name), goToNextRow: () => ++index < rows.length, getRow: () => rows[index], close() {} };
      } };
  } };
  const { LocalDurableStorage } = loadEts('entry/src/main/ets/core/agent/local/LocalDurableStorage.ets', {
    '@kit.ArkData': { relationalStore }, '@kit.ArkTS': { util: { Base64Helper: class {
      decodeSync(value) { return new Uint8Array(Buffer.from(value, 'base64')); } encodeToStringSync(value) { return Buffer.from(value).toString('base64'); }
    } } }
  }, { Uint8Array });
  const store = new LocalDurableStorage({});
  t.after(async () => { await store.closeAll(); await rm(directory, { recursive: true }); });
  return { store, request: (runId, packet) => store.request('global-rdb', runId, packet) };
}

test('production ArkTS SQLite adapter opens the actual Durable schema and rejects a second engine owner', async t => {
  const h = await harness(t);
  await assert.rejects(h.request('missing', { action: 'open', requireExisting: true }), /数据库缺失/);
  const storage = await openNativeDurableStorage((_kind, packet) => h.request('one', packet));
  await assert.rejects(h.request('two', { action: 'open' }), /上一执行引擎/);
  const tables = JSON.parse(await h.request('one', { action: 'all', sql: "SELECT name FROM sqlite_master WHERE type='table'" }));
  assert.ok(tables.some(row => row.name === 'tasks')); assert.ok(tables.some(row => row.name === 'submissions'));
  await storage.close({});
  const reopened = await openNativeDurableStorage((_kind, packet) => h.request('two', packet));
  await assert.rejects(h.request('one', { action: 'exec', sql: 'DROP TABLE tasks' }), /已失效/);
  await reopened.close({});
});

test('engine death rolls back a native transaction; committed values and blobs survive reopen', async t => {
  const h = await harness(t); const run = packet => h.request('one', packet);
  await run({ action: 'open' }); await run({ action: 'exec', sql: 'CREATE TABLE data (value BLOB)' });
  await run({ action: 'run', sql: 'INSERT INTO data VALUES (?)', bindings: [{ blob: 'AQID' }] });
  await run({ action: 'begin', transactionId: 't1' });
  await run({ action: 'run', transactionId: 't1', sql: 'DELETE FROM data' });
  await assert.rejects(run({ action: 'all', sql: 'SELECT * FROM data' }), /事务已失效/);
  await h.store.closeAll(); await h.request('two', { action: 'open' });
  assert.deepEqual(JSON.parse(await h.request('two', { action: 'all', sql: 'SELECT * FROM data' })), [{ value: { blob: 'AQID' } }]);
  await assert.rejects(run({ action: 'commit', transactionId: 't1' }), /已失效/);
});
