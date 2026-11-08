import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { SqliteStorage } from '@earendil-works/pi-durable/storage/sqlite';
import { createStorageConformance } from '@earendil-works/pi-durable/testing';
import { BACKGROUND_CONTEXT } from '@earendil-works/chord/context';
import { NativeSqliteDatabase } from '../src/durable-storage.mjs';

function bridge() {
  const sqlite = new DatabaseSync(':memory:');
  const calls = [];
  return { calls, database: new NativeSqliteDatabase(async (_kind, packet) => {
    calls.push(packet.action);
    const values = packet.bindings.map(value => value && typeof value === 'object' ? Buffer.from(value.blob, 'base64') : value);
    switch (packet.action) {
      case 'begin': sqlite.exec('BEGIN IMMEDIATE'); break;
      case 'commit': sqlite.exec('COMMIT'); break;
      case 'rollback': sqlite.exec('ROLLBACK'); break;
      case 'exec': sqlite.exec(packet.sql); break;
      case 'run': sqlite.prepare(packet.sql).run(...values); break;
      case 'get': return JSON.stringify(sqlite.prepare(packet.sql).get(...values) ?? null);
      case 'all': return JSON.stringify(sqlite.prepare(packet.sql).all(...values));
      case 'close': sqlite.close(); break;
      default: throw Error('Unexpected operation');
    }
    return '';
  }) };
}

for (const specification of createStorageConformance({
  assertions: { ok: assert.ok, strictEqual: assert.strictEqual, deepEqual: assert.deepStrictEqual, partialDeepEqual: assert.partialDeepStrictEqual,
    greaterThan: (actual, expected) => assert.ok(actual > expected), rejects: (operation, text) => assert.rejects(operation, error => error.message.includes(text)) },
  withStorage: async use => { const { database } = bridge(); const storage = await SqliteStorage.open(database);
    try { await use(storage); } finally { await storage.close(BACKGROUND_CONTEXT); } }
})) test('native SQLite contract: ' + specification.name, specification.run);

test('transaction rollback, barriers and expired handles cross the asynchronous native bridge', async () => {
  const { database } = bridge(); let release, entered, handle;
  const inside = new Promise(resolve => { entered = resolve; });
  const held = new Promise(resolve => { release = resolve; });
  await database.exec('CREATE TABLE sample (value TEXT)');
  const transaction = database.transaction(async tx => { handle = tx; await tx.run('INSERT INTO sample VALUES (?)', 'pending'); entered(); await held; throw Error('discard'); });
  const rejected = assert.rejects(transaction, /discard/);
  await inside;
  let read = false; const observed = database.all('SELECT * FROM sample').then(rows => { read = true; return rows; });
  await new Promise(resolve => setTimeout(resolve, 5)); assert.equal(read, false);
  release(); await rejected; assert.deepEqual(await observed, []);
  await assert.rejects(handle.run('INSERT INTO sample VALUES (?)', 'late'), /no longer active/);
  await database.close();
});

test('counted writes use the same transaction connection and cannot interleave their counts', async () => {
  const { database, calls } = bridge();
  try {
    await database.exec('CREATE TABLE sample (value TEXT UNIQUE)');
    assert.equal(await database.runCounted('INSERT INTO sample VALUES (?)', 'a'), 1);
    assert.deepEqual(calls.slice(-4), ['begin', 'run', 'get', 'commit']);
    assert.deepEqual(await database.transaction(tx => Promise.all([
      tx.runCounted('INSERT OR IGNORE INTO sample VALUES (?)', 'a'),
      tx.runCounted('INSERT INTO sample VALUES (?),(?)', 'b', 'c'),
      tx.runCounted('DELETE FROM sample WHERE value = ?', 'absent')
    ])), [0, 2, 0]);
    await assert.rejects(database.transaction(async tx => {
      assert.equal(await tx.runCounted('DELETE FROM sample'), 3); throw Error('rollback');
    }), /rollback/);
    assert.equal((await database.all('SELECT * FROM sample')).length, 3);
  } finally { await database.close(); }
});
