import fs from 'node:fs';
import path from 'node:path';
import { EventEmitter } from 'node:events';
import { createHash, randomUUID } from 'node:crypto';
import { fail, identifier, text } from './errors.mjs';
import { privateDirectory, canonicalCwd, durableAppend } from './paths.mjs';

const finished = new Set(['run.completed','run.failed','run.stopped','run.interrupted']);
export class EventStore extends EventEmitter {
  constructor(dataDir) {
    super(); this.root = privateDirectory(path.join(dataDir, 'sessions')); this.sessions = new Map();
    for (const item of fs.readdirSync(this.root, { withFileTypes: true })) {
      if (!item.isDirectory() || !/^[A-Za-z0-9_-]{1,100}$/.test(item.name)) continue;
      const file = path.join(this.root, item.name, 'events.jsonl');
      if (!fs.existsSync(file)) continue;
      if (!fs.lstatSync(file).isFile()) fail('STATE_CORRUPT', '运行记录不是普通文件');
      const buffer = fs.readFileSync(file);
      if (buffer.length > 66 * 1024 * 1024) fail('STATE_LIMIT', '会话记录过大，请先归档');
      const end = buffer.lastIndexOf(10);
      const journal = buffer.subarray(0, end + 1).toString('utf8');
      const record = this.emptyRecord(item.name);
      for (const line of journal.split('\n')) {
        if (!line) continue;
        let event; try { event = JSON.parse(line); } catch { fail('STATE_CORRUPT', '运行记录损坏，未自动重试任务'); }
        if (!event || typeof event.data !== 'object' || event.data === null || (record.snapshot.latestSeq === 0 && event.type !== 'session.created') || event.sessionId !== item.name || event.seq !== record.snapshot.latestSeq + 1) fail('STATE_CORRUPT', '运行事件顺序损坏');
        this.apply(record, event); record.events.push(event);
      }
      record.bytes = end + 1;
      if (buffer.length !== end + 1) fs.truncateSync(file, end + 1);
      if (!record.snapshot.cwd) continue; // discard only an incomplete final write
      this.sessions.set(item.name, record);
    }
  }
  emptyRecord(sessionId) {
    return { snapshot: { sessionId, cwd: '', projectId: '', title: '', status: 'idle', activeRunId: null, latestSeq: 0, updatedAt: '', messages: [], approvals: [] }, events: [], bytes: 0, requests: new Map(), decisions: new Map() };
  }
  directory(sessionId) { return path.join(this.root, identifier(sessionId)); }
  record(sessionId) { const record = this.sessions.get(identifier(sessionId)); if (!record) fail('SESSION_NOT_FOUND', '会话不存在'); return record; }
  snapshot(sessionId) { return structuredClone(this.record(sessionId).snapshot); }
  list() { return [...this.sessions.values()].map(({snapshot:s}) => ({sessionId:s.sessionId,cwd:s.cwd,projectId:s.projectId,title:s.title,status:s.status,latestSeq:s.latestSeq,updatedAt:s.updatedAt})); }
  ensure(params) {
    const sessionId = identifier(params.sessionId); const cwd = canonicalCwd(text(params.cwd, '目录', 4096));
    const existing = this.sessions.get(sessionId);
    if (existing) { if (existing.snapshot.cwd !== cwd) fail('SESSION_CONFLICT', '此会话已绑定其他目录'); return this.snapshot(sessionId); }
    if (this.sessions.size >= 200) fail('CAPACITY_EXCEEDED', '远端会话数量达到当前版本上限');
    privateDirectory(this.directory(sessionId)); this.sessions.set(sessionId, this.emptyRecord(sessionId));
    try { this.append(sessionId, null, 'session.created', { cwd, projectId: typeof params.projectId === 'string' ? params.projectId.slice(0,200) : '', title: typeof params.title === 'string' ? params.title.slice(0,200) : path.basename(cwd) }); }
    catch(error) { this.sessions.delete(sessionId); throw error; }
    return this.snapshot(sessionId);
  }
  append(sessionId, runId, type, data) {
    const record = this.record(sessionId);
    const event = { sessionId, runId, seq: record.snapshot.latestSeq + 1, type, time: new Date().toISOString(), data };
    const size = Buffer.byteLength(JSON.stringify(event)) + 1;
    if (!finished.has(type) && (record.bytes + size > 64 * 1024 * 1024 || record.events.length >= 100000)) fail('STATE_LIMIT', '会话记录达到上限，请新建会话');
    if (type === 'run.started' || type.startsWith('message.')) {
      const next = structuredClone(record.snapshot); const preview = {...record,snapshot:next,requests:new Map(record.requests)};this.apply(preview,event);
      if (Buffer.byteLength(JSON.stringify(next)) > 2 * 1024 * 1024) fail('STATE_LIMIT', '会话内容较多，请新建会话');
    }
    durableAppend(path.join(this.directory(sessionId), 'events.jsonl'), event);record.bytes += size;
    this.apply(record, event); record.events.push(event); this.emit('event', event); return event;
  }
  apply(record, event) {
    const s = record.snapshot, d = event.data; s.latestSeq = event.seq; s.updatedAt = event.time;
    if (event.type === 'session.created') { Object.assign(s, d); }
    else if (event.type === 'run.started') {
      s.status = 'running'; s.activeRunId = event.runId; delete s.lastError;
      record.requests.set(d.requestId, {runId:event.runId,hash:d.payloadHash});
      s.messages.push({id:'user-' + event.runId,role:'user',text:d.prompt,runId:event.runId,createdAt:event.time});
    } else if (event.type === 'message.delta' || event.type === 'message.completed') {
      let message = s.messages.find(m => m.id === d.messageId);
      if (!message) { message = {id:d.messageId,role:'assistant',text:'',runId:event.runId,createdAt:event.time}; s.messages.push(message); }
      message.text = event.type === 'message.delta' ? message.text + d.delta : d.text;
    } else if (event.type === 'approval.requested') {
      s.approvals.push({...d,runId:event.runId}); s.status = 'waiting_approval';
    } else if (event.type === 'approval.resolved') {
      record.decisions.set(d.approvalId, {runId:event.runId,decision:d.decision});
      s.approvals = s.approvals.filter(a=>a.approvalId!==d.approvalId);
      if (s.activeRunId) s.status = s.approvals.length ? 'waiting_approval' : 'running';
    } else if (finished.has(event.type)) {
      s.activeRunId = null; s.approvals = [];
      s.status = event.type === 'run.interrupted' ? 'interrupted' : event.type === 'run.failed' ? 'failed' : 'idle';
      if (d.code) s.lastError = {code:d.code,message:d.message};
    }
  }
  requestHash(prompt, model) { return createHash('sha256').update(JSON.stringify({prompt,model})).digest('hex'); }
  existingRequest(sessionId, requestId, hash) {
    const request = this.record(sessionId).requests.get(requestId);
    if (request && request.hash !== hash) fail('REQUEST_CONFLICT', '此请求标识已用于不同内容');
    return request;
  }
  begin(sessionId, requestId, prompt, model) {
    const runId = randomUUID(); this.append(sessionId, runId, 'run.started', {requestId,prompt,model,payloadHash:this.requestHash(prompt,model)}); return runId;
  }
  recoverInterrupted() {
    for (const {snapshot:s} of this.sessions.values()) if (s.activeRunId) {
      this.append(s.sessionId, s.activeRunId, 'run.interrupted', {code:'REMOTE_RESTARTED',message:'远端服务已重启，上次操作结果可能未完整记录，请先核对再继续'});
    }
  }
}
