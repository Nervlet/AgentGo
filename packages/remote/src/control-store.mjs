import fs from 'node:fs';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { fail } from './errors.mjs';
import { privateDirectory } from './paths.mjs';

export const CONTROL_DB = 'control.sqlite3';
export const CONTROL_SCHEMA_VERSION = 1;
export const CONTROL_SCHEMA = `
CREATE TABLE IF NOT EXISTS meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS sessions (
  session_id TEXT PRIMARY KEY,
  snapshot TEXT NOT NULL,
  sequence_ceiling INTEGER NOT NULL CHECK (sequence_ceiling >= 0),
  pending_message TEXT
);
CREATE TABLE IF NOT EXISTS requests (
  session_id TEXT NOT NULL REFERENCES sessions(session_id) ON DELETE CASCADE,
  request_id TEXT NOT NULL,
  run_id TEXT,
  hash TEXT NOT NULL,
  kind TEXT,
  PRIMARY KEY(session_id, request_id)
);
CREATE INDEX IF NOT EXISTS requests_session ON requests(session_id);
CREATE TABLE IF NOT EXISTS runs (
  run_id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL REFERENCES sessions(session_id) ON DELETE CASCADE,
  status TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  error TEXT
);
CREATE INDEX IF NOT EXISTS runs_session ON runs(session_id);
CREATE TABLE IF NOT EXISTS worker_leases (
  session_id TEXT PRIMARY KEY REFERENCES sessions(session_id) ON DELETE CASCADE,
  pid INTEGER NOT NULL CHECK (pid > 0),
  run_id TEXT NOT NULL
);
`;

function hasLegacyState(dataDir) {
  const root = path.join(dataDir, 'sessions');
  if (!fs.existsSync(root)) return false;
  return fs.readdirSync(root, {withFileTypes:true}).some(item => item.isDirectory() &&
    /^[A-Za-z0-9_-]{1,100}$/.test(item.name) && fs.existsSync(path.join(root, item.name, 'state.json')));
}

/**
 * AgentGo's session control plane. Pi's native JSONL remains the conversation
 * transcript; this database owns request deduplication, run/queue metadata,
 * sequence reservations and the pending prompt. One transaction owns every
 * control transition, so a crash cannot expose half of a request/run update.
 */
export class ControlStore {
  constructor(dataDir) {
    this.dataDir = privateDirectory(dataDir);
    const file = path.join(this.dataDir, CONTROL_DB);
    if (!fs.existsSync(file) && hasLegacyState(this.dataDir))
      fail('CONTROL_MIGRATION_REQUIRED', '旧版 state.json 尚未迁移到 SQLite；请先运行一次性迁移脚本');
    this.database = new DatabaseSync(file);
    fs.chmodSync(file, 0o600);
    this.database.exec('PRAGMA journal_mode=WAL');
    this.database.exec('PRAGMA synchronous=FULL');
    this.database.exec('PRAGMA foreign_keys=ON');
    this.database.exec('PRAGMA busy_timeout=5000');
    this.database.exec(CONTROL_SCHEMA);
    const version = this.database.prepare('SELECT value FROM meta WHERE key=?').get('schema_version');
    if (!version) this.database.prepare('INSERT INTO meta(key,value) VALUES(?,?)').run('schema_version', String(CONTROL_SCHEMA_VERSION));
    else if (Number(version.value) !== CONTROL_SCHEMA_VERSION) fail('STATE_VERSION', '远端控制面数据库版本不支持');
    this.upsertSession = this.database.prepare(`INSERT INTO sessions(session_id,snapshot,sequence_ceiling,pending_message)
      VALUES(?,?,?,?) ON CONFLICT(session_id) DO UPDATE SET snapshot=excluded.snapshot,
      sequence_ceiling=excluded.sequence_ceiling,pending_message=excluded.pending_message`);
    this.deleteRequests = this.database.prepare('DELETE FROM requests WHERE session_id=?');
    this.insertRequest = this.database.prepare('INSERT INTO requests(request_id,session_id,run_id,hash,kind) VALUES(?,?,?,?,?)');
    this.deleteRuns = this.database.prepare('DELETE FROM runs WHERE session_id=?');
    this.insertRun = this.database.prepare('INSERT INTO runs(run_id,session_id,status,updated_at,error) VALUES(?,?,?,?,?)');
    this.deleteSessionRow = this.database.prepare('DELETE FROM sessions WHERE session_id=?');
    this.readLeaseRow = this.database.prepare('SELECT pid,run_id FROM worker_leases WHERE session_id=?');
    this.upsertLease = this.database.prepare(`INSERT INTO worker_leases(session_id,pid,run_id) VALUES(?,?,?)
      ON CONFLICT(session_id) DO UPDATE SET pid=excluded.pid,run_id=excluded.run_id`);
    this.deleteLease = this.database.prepare('DELETE FROM worker_leases WHERE session_id=? AND run_id=?');
  }

  readLease(sessionId) {
    const row = this.readLeaseRow.get(sessionId);
    if (!row) return null;
    if (!Number.isInteger(row.pid) || row.pid <= 0 || typeof row.run_id !== 'string' || !row.run_id)
      fail('STATE_CORRUPT', '执行进程记录损坏，请核对远端进程后恢复');
    return {pid:row.pid, runId:row.run_id};
  }

  writeLease(sessionId, lease) {
    if (!Number.isInteger(lease?.pid) || lease.pid <= 0 || typeof lease.runId !== 'string' || !lease.runId)
      fail('STATE_WRITE_FAILED', '无法保存执行进程记录，任务未开始');
    try { this.upsertLease.run(sessionId, lease.pid, lease.runId); }
    catch { fail('STATE_WRITE_FAILED', '无法保存执行进程记录，任务未开始'); }
  }

  clearLease(sessionId, runId) {
    try { this.deleteLease.run(sessionId, runId); }
    catch { fail('STATE_WRITE_FAILED', '无法清除执行进程记录'); }
  }

  load() {
    let sessions;
    try {
      sessions = this.database.prepare('SELECT session_id,snapshot,sequence_ceiling,pending_message FROM sessions').all();
    } catch (error) {
      fail('STATE_CORRUPT', '远端控制面数据库损坏，未自动重试任务');
    }
    const requests = new Map(), runs = new Map();
    for (const row of this.database.prepare('SELECT request_id,session_id,run_id,hash,kind FROM requests').all()) {
      if (!requests.has(row.session_id)) requests.set(row.session_id, []);
      requests.get(row.session_id).push([row.request_id, {runId:row.run_id, hash:row.hash, ...(row.kind ? {kind:row.kind} : {})}]);
    }
    for (const row of this.database.prepare('SELECT run_id,session_id,status,updated_at,error FROM runs').all()) {
      if (!runs.has(row.session_id)) runs.set(row.session_id, []);
      runs.get(row.session_id).push([row.run_id, {status:row.status, updatedAt:row.updated_at, error:row.error ?? ''}]);
    }
    return sessions.map(row => {
      let snapshot, pendingMessage;
      try {
        snapshot = JSON.parse(row.snapshot);
        pendingMessage = row.pending_message === null ? undefined : JSON.parse(row.pending_message);
      } catch (error) {
        fail('STATE_CORRUPT', '远端控制面数据库损坏，未自动重试任务');
      }
      if (!snapshot || snapshot.sessionId !== row.session_id || !Number.isSafeInteger(row.sequence_ceiling) || row.sequence_ceiling < 0)
        fail('STATE_CORRUPT', '远端控制面数据库损坏，未自动重试任务');
      return { sessionId:row.session_id, snapshot, sequenceCeiling:row.sequence_ceiling, pendingMessage,
        requests:new Map(requests.get(row.session_id) ?? []), runs:new Map(runs.get(row.session_id) ?? []) };
    });
  }

  save(record) {
    const snapshot = structuredClone(record.snapshot);
    delete snapshot.messages;
    delete snapshot.history;
    const pending = record.pendingMessage === undefined ? null : JSON.stringify(record.pendingMessage);
    try {
      this.database.exec('BEGIN IMMEDIATE');
      this.upsertSession.run(record.snapshot.sessionId, JSON.stringify(snapshot), record.sequenceCeiling, pending);
      this.deleteRequests.run(record.snapshot.sessionId);
      for (const [requestId, request] of record.requests)
        this.insertRequest.run(requestId, record.snapshot.sessionId, request.runId ?? null, request.hash, request.kind ?? null);
      this.deleteRuns.run(record.snapshot.sessionId);
      for (const [runId, run] of record.runs)
        this.insertRun.run(runId, record.snapshot.sessionId, run.status, run.updatedAt, run.error ?? '');
      this.database.exec('COMMIT');
    } catch (error) {
      try { this.database.exec('ROLLBACK'); } catch (_) {}
      fail('STATE_WRITE_FAILED', '远端控制面写入失败，未自动重试任务');
    }
  }

  deleteSession(sessionId) {
    try {
      this.database.exec('BEGIN IMMEDIATE');
      this.deleteSessionRow.run(sessionId);
      this.database.exec('COMMIT');
    } catch (error) {
      try { this.database.exec('ROLLBACK'); } catch (_) {}
      fail('STATE_WRITE_FAILED', '远端控制面写入失败，未自动重试任务');
    }
  }
}
