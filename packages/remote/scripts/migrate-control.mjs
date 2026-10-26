import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { DatabaseSync } from 'node:sqlite';
import { CONTROL_DB, CONTROL_SCHEMA, CONTROL_SCHEMA_VERSION } from '../src/control-store.mjs';
import { runtimePaths } from '../src/paths.mjs';

const validId = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,100}$/.test(value);

function readState(file) {
  let state;
  try { state = JSON.parse(fs.readFileSync(file, 'utf8')); }
  catch { throw new Error('旧控制面 state.json 损坏: ' + file); }
  if (state?.version !== 3 || !validId(state.snapshot?.sessionId) || !Array.isArray(state.requests) || !Array.isArray(state.runs))
    throw new Error('旧控制面 state.json 格式不支持: ' + file);
  if (!Number.isSafeInteger(state.sequenceCeiling) || state.sequenceCeiling < 0)
    throw new Error('旧控制面 sequenceCeiling 无效: ' + file);
  if (state.pendingMessage !== undefined && state.pendingMessage !== null && (typeof state.pendingMessage !== 'object' || Array.isArray(state.pendingMessage)))
    throw new Error('旧控制面 pendingMessage 无效: ' + file);
  return state;
}

function insertAll(db, state) {
  const sessionId = state.snapshot.sessionId;
  db.prepare('INSERT INTO sessions(session_id,snapshot,sequence_ceiling,pending_message) VALUES(?,?,?,?)')
    .run(sessionId, JSON.stringify(state.snapshot), state.sequenceCeiling,
      state.pendingMessage === undefined ? null : JSON.stringify(state.pendingMessage));
  const request = db.prepare('INSERT INTO requests(session_id,request_id,run_id,hash,kind) VALUES(?,?,?,?,?)');
  for (const [requestId, value] of state.requests) {
    if (typeof requestId !== 'string' || !value || typeof value.hash !== 'string')
      throw new Error('旧控制面 request 无效: ' + sessionId);
    request.run(sessionId, requestId, value.runId ?? null, value.hash, value.kind ?? null);
  }
  const run = db.prepare('INSERT INTO runs(run_id,session_id,status,updated_at,error) VALUES(?,?,?,?,?)');
  for (const [runId, value] of state.runs) {
    if (typeof runId !== 'string' || !value || typeof value.status !== 'string' || typeof value.updatedAt !== 'string')
      throw new Error('旧控制面 run 无效: ' + sessionId);
    run.run(runId, sessionId, value.status, value.updatedAt, value.error ?? '');
  }
}

/**
 * One-time migration from the removed state.json control files to SQLite.
 * This is intentionally not imported by the daemon; the runtime has no JSON fallback.
 */
export function migrateControl(dataDir, {now = new Date()} = {}) {
  const root = path.resolve(dataDir);
  if (!fs.existsSync(root) || !fs.statSync(root).isDirectory()) throw new Error('数据目录不存在: ' + root);
  const final = path.join(root, CONTROL_DB);
  if (fs.existsSync(final)) throw new Error('control.sqlite3 已存在；迁移只运行一次');
  const paths = runtimePaths(root);
  if (fs.existsSync(paths.lock)) {
    let owner;
    try { owner = JSON.parse(fs.readFileSync(paths.lock, 'utf8')); } catch {}
    if (Number.isInteger(owner?.pid) && owner.pid > 0) {
      try { process.kill(owner.pid, 0); throw new Error('daemon 仍在运行；请先停止远端服务再迁移'); }
      catch (error) { if (error.message.startsWith('daemon 仍在运行')) throw error; }
    }
  }
  const sessionsRoot = path.join(root, 'sessions');
  const names = fs.existsSync(sessionsRoot) ? fs.readdirSync(sessionsRoot, {withFileTypes:true})
    .filter(item => item.isDirectory() && validId(item.name) && fs.existsSync(path.join(sessionsRoot,item.name,'state.json')))
    .map(item => item.name).sort() : [];
  if (!names.length) throw new Error('没有找到需要迁移的 state.json');
  const states = names.map(name => {
    const file = path.join(sessionsRoot, name, 'state.json');
    const state = readState(file);
    if (state.snapshot.sessionId !== name) throw new Error('sessionId 与目录不一致: ' + file);
    const workerFile = path.join(sessionsRoot, name, 'worker.json');
    let lease;
    if (fs.existsSync(workerFile)) {
      try { lease = JSON.parse(fs.readFileSync(workerFile, 'utf8')); }
      catch { throw new Error('旧执行进程记录损坏: ' + workerFile); }
      if (!Number.isInteger(lease?.pid) || lease.pid <= 0 || typeof lease.runId !== 'string' || !lease.runId)
        throw new Error('旧执行进程记录无效: ' + workerFile);
    }
    return {name, file, state, workerFile:lease ? workerFile : undefined, lease};
  });
  const stamp = now.toISOString().replace(/[:.]/g, '-');
  const backup = path.join(root, 'control-migration-backup-' + stamp);
  fs.mkdirSync(backup, {mode:0o700});
  for (const item of states) {
    const dir = path.join(backup, item.name);
    fs.mkdirSync(dir, {mode:0o700});
    fs.copyFileSync(item.file, path.join(dir, 'state.json'), fs.constants.COPYFILE_EXCL);
    if (item.lease) fs.copyFileSync(item.workerFile, path.join(dir, 'worker.json'), fs.constants.COPYFILE_EXCL);
  }
  fs.writeFileSync(path.join(backup, 'manifest.json'), JSON.stringify({schemaVersion:CONTROL_SCHEMA_VERSION,
    createdAt:new Date().toISOString(), sessions:names}, null, 2), {mode:0o600});
  const temporary = final + '.migrating-' + process.pid;
  let db;
  try {
    db = new DatabaseSync(temporary);
    db.exec('PRAGMA journal_mode=WAL');
    db.exec('PRAGMA synchronous=FULL');
    db.exec('PRAGMA foreign_keys=ON');
    db.exec(CONTROL_SCHEMA);
    db.exec('BEGIN IMMEDIATE');
    db.prepare('INSERT INTO meta(key,value) VALUES(?,?)').run('schema_version', String(CONTROL_SCHEMA_VERSION));
    for (const item of states) {
      insertAll(db, item.state);
      if (item.lease) db.prepare('INSERT INTO worker_leases(session_id,pid,run_id) VALUES(?,?,?)')
        .run(item.name, item.lease.pid, item.lease.runId);
    }
    const counts = {
      sessions: db.prepare('SELECT COUNT(*) AS n FROM sessions').get().n,
      requests: db.prepare('SELECT COUNT(*) AS n FROM requests').get().n,
      runs: db.prepare('SELECT COUNT(*) AS n FROM runs').get().n,
      workerLeases: db.prepare('SELECT COUNT(*) AS n FROM worker_leases').get().n
    };
    const expected = {
      sessions: states.length,
      requests: states.reduce((n,item) => n + item.state.requests.length, 0),
      runs: states.reduce((n,item) => n + item.state.runs.length, 0),
      workerLeases: states.filter(item => item.lease).length
    };
    if (counts.sessions !== expected.sessions || counts.requests !== expected.requests || counts.runs !== expected.runs ||
      counts.workerLeases !== expected.workerLeases)
      throw new Error('迁移校验失败: ' + JSON.stringify({counts, expected}));
    for (const item of states) {
      const row = db.prepare('SELECT snapshot,sequence_ceiling,pending_message FROM sessions WHERE session_id=?').get(item.name);
      if (!row || JSON.parse(row.snapshot).sessionId !== item.name || row.sequence_ceiling !== item.state.sequenceCeiling)
        throw new Error('迁移校验失败: ' + item.name);
    }
    db.exec('COMMIT');
    db.close(); db = null;
    fs.chmodSync(temporary, 0o600);
    fs.renameSync(temporary, final);
    const fd = fs.openSync(root, 'r'); try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
  } catch (error) {
    try { db?.close(); } catch {}
    try { fs.rmSync(temporary, {force:true}); } catch {}
    try { fs.rmSync(backup, {recursive:true,force:true}); } catch {}
    throw error;
  }
  // The backup is the rollback copy. The runtime never reads these files.
  for (const item of states) { fs.unlinkSync(item.file); if (item.workerFile) fs.unlinkSync(item.workerFile); }
  return {database:final, backup, sessions:states.length,
    requests:states.reduce((n,item) => n + item.state.requests.length, 0),
    runs:states.reduce((n,item) => n + item.state.runs.length, 0),
    workerLeases:states.filter(item => item.lease).length};
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(fileURLToPath(import.meta.url))) {
  const target = process.argv[2];
  if (!target) { console.error('usage: node packages/remote/scripts/migrate-control.mjs <data-dir>'); process.exit(2); }
  try {
    const result = migrateControl(target);
    console.log(JSON.stringify(result, null, 2));
  } catch (error) {
    console.error(error.message);
    process.exit(1);
  }
}
