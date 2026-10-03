import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { loadEts } from '../helpers/ets-loader.mjs';
import { openNativeDurableStorage } from '../../packages/mobile-agent/src/durable-storage.mjs';

const mobileRequire = createRequire(new URL('../../packages/mobile-agent/package.json', import.meta.url));
const { createStorageConformance } = await import(mobileRequire.resolve('@earendil-works/pi-durable/testing'));

async function harness(t, sdkApiVersion = 26) {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-rdb-'));
  const query = (db, sql, values = []) => {
    const statement = db.prepare(sql), rows = statement.all(...values); let index = -1;
    return { rowCount: rows.length, columnNames: statement.columns().map(column => column.name), goToNextRow: () => ++index < rows.length, getRow: () => rows[index], close() {} };
  };
  let failedQuery = false;
  const relationalStore = { SecurityLevel: { S2: 2 }, TransactionType: { IMMEDIATE: 1 }, async getRdbStore(_context, config) {
    const file = path.join(directory, config.name), db = new DatabaseSync(file);
    db.exec('PRAGMA journal_mode = WAL');
    // HarmonyOS store queries use a separate reader; only a Transaction reads its own uncommitted writes.
    const reader = new DatabaseSync(file), transactions = new Set();
    return { executeSql: async (sql, values = []) => db.prepare(sql).run(...values),
      beginTransaction: () => db.exec('BEGIN IMMEDIATE'), commit: () => db.exec('COMMIT'), rollBack: () => db.exec('ROLLBACK'),
      close: async () => { assert.equal(transactions.size, 0); reader.close(); db.close(); },
      querySql: async (sql, values = []) => failedQuery ? { rowCount: -1, goToNextRow: () => false, close() {} } : query(reader, sql, values),
      createTransaction: async options => {
        assert.equal(options.transactionType, relationalStore.TransactionType.IMMEDIATE);
        const connection = new DatabaseSync(file); connection.exec('BEGIN IMMEDIATE'); transactions.add(connection);
        const finish = sql => { connection.exec(sql); connection.close(); transactions.delete(connection); };
        return { execute: async (sql, values = []) => connection.prepare(sql).run(...values),
          querySql: async (sql, values = []) => query(connection, sql, values),
          commit: async () => finish('COMMIT'), rollback: async () => finish('ROLLBACK') };
      } };
  } };
  const { LocalDurableStorage } = loadEts('entry/src/main/ets/core/agent/local/LocalDurableStorage.ets', {
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion } },
    '@kit.ArkData': { relationalStore }, '@kit.ArkTS': { util: { Base64Helper: class {
      decodeSync(value) { return new Uint8Array(Buffer.from(value, 'base64')); } encodeToStringSync(value) { return Buffer.from(value).toString('base64'); }
    } } }
  }, { Uint8Array });
  const store = new LocalDurableStorage({});
  t.after(async () => { await store.closeAll(); await rm(directory, { recursive: true }); });
  return { store, failQuery: () => { failedQuery = true; }, request: (runId, packet) => store.request('global-rdb', runId, packet) };
}

test('production ArkTS SQLite adapter opens the actual Durable schema and rejects a second engine owner', async t => {
  const h = await harness(t);
  await assert.rejects(h.request('missing', { action: 'open', requireExisting: true }), /数据库缺失/);
  const storage = await openNativeDurableStorage((_kind, packet) => h.request('one', packet));
  await assert.rejects(h.request('two', { action: 'open' }), /上一执行引擎/);
  const tables = JSON.parse(await h.request('one', { action: 'all', sql: "SELECT name FROM sqlite_master WHERE type='table'" }));
  assert.ok(tables.some(row => row.name === 'tasks')); assert.ok(tables.some(row => row.name === 'submissions'));
  await storage.close({});
  const reopened = await openNativeDurableStorage((_kind, packet) => h.request('two', { ...packet, requireExisting: true }));
  await assert.rejects(h.request('one', { action: 'exec', sql: 'DROP TABLE tasks' }), /已失效/);
  await reopened.close({});
});

test('a transaction reads its newly created schema and writes before committing', async t => {
  const h = await harness(t), run = packet => h.request('one', packet);
  await run({ action: 'open' });
  await run({ action: 'begin', transactionId: 't1' });
  await run({ action: 'exec', transactionId: 't1', sql: 'CREATE TABLE sample (value TEXT)' });
  await run({ action: 'run', transactionId: 't1', sql: 'INSERT INTO sample VALUES (?)', bindings: ['pending'] });
  assert.deepEqual(JSON.parse(await run({ action: 'get', transactionId: 't1', sql: 'SELECT * FROM sample' })), { value: 'pending' });
  await run({ action: 'commit', transactionId: 't1' });
  await run({ action: 'begin', transactionId: 't2' });
  await run({ action: 'run', transactionId: 't2', sql: 'UPDATE sample SET value = ?', bindings: ['changed'] });
  assert.deepEqual(JSON.parse(await run({ action: 'all', transactionId: 't2', sql: 'SELECT * FROM sample' })), [{ value: 'changed' }]);
  await run({ action: 'rollback', transactionId: 't2' });
  assert.deepEqual(JSON.parse(await run({ action: 'all', sql: 'SELECT * FROM sample' })), [{ value: 'pending' }]);
});

test('a failed native ResultSet is an error, never an empty schema or missing record', async t => {
  const h = await harness(t); await h.request('one', { action: 'open' }); h.failQuery();
  await assert.rejects(h.request('one', { action: 'get', sql: 'SELECT 1' }), /数据库查询失败/);
  await h.store.closeAll();
  await assert.rejects(h.request('two', { action: 'open', requireExisting: true }), /数据库查询失败/);
});

test('unsupported systems fail clearly before opening Durable storage', async t => {
  const h = await harness(t, 12);
  await assert.rejects(h.request('one', { action: 'open' }), /API 14/);
});

test('the production ArkTS adapter satisfies Durable storage semantics with separate readers', async t => {
  const specifications = createStorageConformance({
    assertions: { ok: assert.ok, strictEqual: assert.strictEqual, deepEqual: assert.deepStrictEqual, partialDeepEqual: assert.partialDeepStrictEqual,
      greaterThan: (actual, expected) => assert.ok(actual > expected), rejects: (operation, text) => assert.rejects(operation, error => error.message.includes(text)) },
    withStorage: async use => {
      const h = await harness(t);
      const storage = await openNativeDurableStorage((_kind, packet) => h.request('conformance', packet));
      try { await use(storage); } finally { await storage.close({}); }
    }
  });
  for (const specification of specifications) await t.test(specification.name, specification.run);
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
