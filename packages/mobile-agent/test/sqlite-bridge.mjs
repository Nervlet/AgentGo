import { DatabaseSync } from 'node:sqlite';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { after } from 'node:test';

/** File-backed native-bridge fixture: close really releases SQLite; a new run reopens the same database. */
export function sqliteBridge() {
  const directory = mkdtempSync(path.join(tmpdir(), 'agentgo-bridge-'));
  const databases = new Map();
  after(() => { for (const owner of databases.values()) owner.db.close(); rmSync(directory, { recursive: true }); });
  return packet => {
    let owner = databases.get(packet.taskId);
    if (packet.action === 'open') {
      if (owner && owner.runId !== packet.runId) throw Error('Storage already owned');
      if (!owner) { owner = { runId: packet.runId, db: new DatabaseSync(path.join(directory, packet.taskId + '.db')) }; databases.set(packet.taskId, owner); }
      return '';
    }
    if (!owner || owner.runId !== packet.runId) throw Error('Stale storage owner');
    const db = owner.db;
    const bindings = (packet.bindings ?? []).map(value => value && typeof value === 'object' ? Buffer.from(value.blob, 'base64') : value);
    switch (packet.action) {
      case 'begin': db.exec('BEGIN IMMEDIATE'); break;
      case 'commit': db.exec('COMMIT'); break;
      case 'rollback': db.exec('ROLLBACK'); break;
      case 'exec': db.exec(packet.sql); break;
      case 'run': db.prepare(packet.sql).run(...bindings); break;
      case 'get': return JSON.stringify(db.prepare(packet.sql).get(...bindings) ?? null);
      case 'all': return JSON.stringify(db.prepare(packet.sql).all(...bindings));
      case 'close': db.close(); databases.delete(packet.taskId); break;
      default: throw Error('Invalid storage action');
    }
    return '';
  };
}
