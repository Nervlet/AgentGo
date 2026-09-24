import {normalizedDiff} from './tool-diff.mjs';
import fs from 'node:fs';
import path from 'node:path';
import { EventEmitter } from 'node:events';
import { createHash, randomUUID } from 'node:crypto';
import { fail, identifier, text } from './errors.mjs';
import { privateDirectory, canonicalCwd, durableAppend } from './paths.mjs';
import { contentText, conversationContent, hasConversationContent, inputPreview, TOOL_OUTPUT_LIMIT, MAX_CONTENT_BLOCKS, boundRestoredConversation, planToolPreviewTrim } from './conversation-content.mjs';

const finished = new Set(['run.completed','run.failed','run.stopped','run.interrupted']);
export class EventStore extends EventEmitter {
  constructor(dataDir) {
    super(); this.root = privateDirectory(path.join(dataDir, 'sessions')); this.sessions = new Map();
    this.deletedRoot = privateDirectory(path.join(dataDir, 'deleted-sessions'));
    // IDs alone prevent stale clients from recreating erased conversations; no history is retained.
    for (const name of fs.readdirSync(this.deletedRoot)) {
      if (/^[A-Za-z0-9_-]{1,100}$/.test(name)) fs.rmSync(this.directory(name), {recursive:true, force:true});
    }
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
      if (boundRestoredConversation(record.snapshot)) record.projectedThroughSeq=record.snapshot.latestSeq;
      this.sessions.set(item.name, record);
    }
  }
  emptyRecord(sessionId) {
    return { snapshot: { sessionId, cwd: '', projectId: '', title: '', status: 'idle', activeRunId: null, latestSeq: 0, updatedAt: '', messages: [], queue: [], activity: {type:'idle'} }, events: [], bytes: 0, requests: new Map() };
  }
  directory(sessionId) { return path.join(this.root, identifier(sessionId)); }
  record(sessionId) { if (fs.existsSync(path.join(this.deletedRoot, identifier(sessionId)))) fail('SESSION_DELETED', '此会话已彻底删除'); const record = this.sessions.get(identifier(sessionId)); if (!record) fail('SESSION_NOT_FOUND', '会话不存在'); return record; }
  snapshot(sessionId) { return structuredClone(this.record(sessionId).snapshot); }
  eventsAfter(sessionId, afterSeq) {
    const record=this.record(sessionId);
    // Replaying a pre-upgrade journal would rebuild the oversized projection on
    // the phone again. The authoritative bounded snapshot replaces old cursors.
    return afterSeq < (record.projectedThroughSeq ?? 0) ? [] : record.events.filter(event=>event.seq > afterSeq);
  }
  list() { return [...this.sessions.values()].map(({snapshot:s}) => ({sessionId:s.sessionId,cwd:s.cwd,projectId:s.projectId,title:s.title,status:s.status,latestSeq:s.latestSeq,updatedAt:s.updatedAt})); }
  ensure(params) {
    const sessionId = identifier(params.sessionId);
    if (fs.existsSync(path.join(this.deletedRoot, sessionId))) fail('SESSION_DELETED', '此会话已彻底删除，请新建会话'); const cwd = canonicalCwd(text(params.cwd, '目录', 4096));
    const existing = this.sessions.get(sessionId);
    if (existing) { if (existing.snapshot.cwd !== cwd) fail('SESSION_CONFLICT', '此会话已绑定其他目录'); return this.snapshot(sessionId); }
    if (this.sessions.size >= 200) fail('CAPACITY_EXCEEDED', '远端会话数量达到当前版本上限');
    privateDirectory(this.directory(sessionId)); this.sessions.set(sessionId, this.emptyRecord(sessionId));
    try { this.append(sessionId, null, 'session.created', { cwd, projectId: typeof params.projectId === 'string' ? params.projectId.slice(0,200) : '', title: typeof params.title === 'string' ? params.title.slice(0,200) : path.basename(cwd) }); }
    catch(error) { this.sessions.delete(sessionId); throw error; }
    return this.snapshot(sessionId);
  }
  setTitle(params) {
    const current=this.snapshot(params.sessionId);
    const title=text(params.title,'会话名称',80),revision=params.titleRevision;
    if(!Number.isSafeInteger(revision)||revision<0)fail('INVALID_ARGUMENT','标题版本无效');
    if(revision<(current.titleRevision??0))return {updated:false};
    if(title!==current.title||revision!==(current.titleRevision??0))this.append(current.sessionId,null,'session.title',{title,titleRevision:revision});
    return {updated:true};
  }
  deleteSession(params) {
    const sessionId = identifier(params.sessionId), record = this.sessions.get(sessionId);
    const expectedProject = text(params.projectId, '项目标识', 200), suppliedCwd = text(params.cwd, '目录', 4096);
    if (record) {
      let expectedCwd; try { expectedCwd = canonicalCwd(suppliedCwd); } catch { expectedCwd = path.resolve(suppliedCwd); }
      if (record.snapshot.projectId !== expectedProject || record.snapshot.cwd !== expectedCwd)
        fail('SESSION_CONFLICT', '会话所属项目或目录不匹配，未删除');
      if (record.snapshot.activeRunId) fail('RUN_ACTIVE', '当前会话仍有运行任务');
    }
    const marker = path.join(this.deletedRoot, sessionId);
    // Persist the deletion intent before touching files. Retrying after disconnect or process death is safe.
    if (!fs.existsSync(marker)) { durableAppend(marker, {deleted:true}); const fd=fs.openSync(this.deletedRoot,'r');try{fs.fsyncSync(fd);}finally{fs.closeSync(fd);} }
    fs.rmSync(this.directory(sessionId), {recursive:true, force:true});
    this.sessions.delete(sessionId);
    return {sessionId, deleted:true};
  }
  append(sessionId, runId, type, data) {
    const record = this.record(sessionId);
    const event = { sessionId, runId, seq: record.snapshot.latestSeq + 1, type, time: new Date().toISOString(), data };
    const size = Buffer.byteLength(JSON.stringify(event)) + 1;
    if (!finished.has(type) && size > 2 * 1024 * 1024) fail('STATE_LIMIT', '单条会话内容过大，请减少内容后重试');
    if (!finished.has(type) && (record.bytes + size > 64 * 1024 * 1024 || record.events.length >= 100000)) fail('STATE_LIMIT', '会话记录达到上限，请新建会话');
    if (type === 'run.started' || type.startsWith('message.') || type.startsWith('tool.') || type.startsWith('session.')) {
      const next = structuredClone(record.snapshot); const preview = {...record,snapshot:next,requests:new Map(record.requests)};this.apply(preview,event);
      const projectedBytes=Buffer.byteLength(JSON.stringify(next));
      if (projectedBytes > 2 * 1024 * 1024) {
        const previews=type==='session.toolPreviews'?[]:planToolPreviewTrim(record.snapshot,projectedBytes,data);
        if(!previews.length)fail('STATE_LIMIT', '会话显示内容达到上限，请从消息处分叉或新建会话继续；完整记录已保留');
        const trimmed=structuredClone(record.snapshot), trial={...record,snapshot:trimmed,requests:new Map(record.requests)};
        this.apply(trial,{...event,type:'session.toolPreviews',data:{previews}});
        this.apply(trial,event);
        if(Buffer.byteLength(JSON.stringify(trimmed))>2*1024*1024)fail('STATE_LIMIT','会话显示内容达到上限，请从消息处分叉继续；完整记录已保留');
        this.append(sessionId,runId,'session.toolPreviews',{previews});
        return this.append(sessionId,runId,type,data);
      }
    }
    durableAppend(path.join(this.directory(sessionId), 'events.jsonl'), event);record.bytes += size;
    this.apply(record, event); record.events.push(event); this.emit('event', event); return event;
  }
  apply(record, event) {
    const s = record.snapshot, d = event.data;
    if(event.type==='session.title'){s.title=d.title;s.titleRevision=d.titleRevision;} s.latestSeq = event.seq; s.updatedAt = event.time;
    if (event.type === 'session.created') { Object.assign(s, d); }
    else if(event.type==='session.toolPreviews') {
      for(const patch of d.previews) {
        const block=s.messages.find(message=>message.id===patch.messageId)?.content?.find(block=>block.type==='toolCall'&&block.toolCallId===patch.toolCallId);
        if(!block)fail('STATE_CORRUPT','工具预览记录不匹配');
        if(patch.input!==undefined)block.input=patch.input;
        if(patch.output!==undefined)block.output=patch.output;
        if(patch.diff!==undefined)block.diff=structuredClone(patch.diff);
      }
    }
    else if (event.type === 'run.started') {
      s.status = 'running'; s.activeRunId = event.runId; delete s.lastError;
      record.requests.set(d.requestId, {runId:event.runId,hash:d.payloadHash,...(d.operation==='compact'?{kind:'compact'}:{})});
      s.activity={type:d.operation==='compact'?'compacting':'idle'};
      if(d.operation!=='compact')s.messages.push({id:'user-' + event.runId,role:'user',text:d.prompt,...(d.images?.length?{images:structuredClone(d.images)}:{}),runId:event.runId,createdAt:event.time});
    } else if(event.type==='session.queue'){
      s.queue=structuredClone(d.queue);
      if(d.request)record.requests.set(d.request.requestId,{runId:event.runId,hash:d.request.hash,kind:'queue'});
    } else if(event.type==='session.usage'){s.usage=structuredClone(d.usage);
    } else if(event.type==='session.activity'){s.activity=structuredClone(d.activity);
    } else if(event.type==='session.forked'){
      s.messages=structuredClone(d.messages);s.fork=structuredClone(d.fork);
    } else if(event.type==='message.user'){
      if(!s.messages.some(message=>message.id===d.messageId))s.messages.push({id:d.messageId,role:'user',text:d.text,...(d.images?.length?{images:structuredClone(d.images)}:{}),runId:event.runId,createdAt:event.time,...(d.requestId?{requestId:d.requestId}:{})});
    } else if(event.type==='message.context'){
      const message=s.messages.find(item=>item.id===d.messageId&&item.role==='user');if(message)message.piEntryId=d.piEntryId;
    } else if (event.type === 'message.delta') {
      if (typeof d.delta !== 'string' || !d.delta) return;
      const message = this.assistantMessage(s, event, d.messageId);
      message.status = 'streaming';
      if (d.contentType || Number.isInteger(d.contentIndex) || message.content) {
        message.content ??= message.text ? [{type:'text',text:message.text}] : [];
        const kind = d.contentType === 'thinking' ? 'thinking' : 'text';
        const index = Number.isInteger(d.contentIndex) ? d.contentIndex : Math.max(0, message.content.findLastIndex(block => block.type === kind));
        if (index < 0 || index >= MAX_CONTENT_BLOCKS) fail('STATE_LIMIT', '消息内容块数量达到上限');
        while (message.content.length <= index) message.content.push({type:'text',text:''});
        if (message.content[index].type !== kind) message.content[index] = {type:kind,text:''};
        message.content[index].text = (message.content[index].text ?? '') + d.delta;
        message.text = contentText(message.content);
      } else message.text += d.delta;
    } else if (event.type === 'message.completed') {
      const message = this.assistantMessage(s, event, d.messageId);
      if (Array.isArray(d.content)) {
        const previousTools = new Map(s.messages.filter(item => item.runId === event.runId).flatMap(item => item.content ?? [])
          .filter(block => block.type === 'toolCall').map(block => [block.toolCallId, block]));
        const content = conversationContent(d.content);
        if (!content.length && d.text) content.push({type:'text',text:d.text});
        for (const block of content) {
          if (block.type !== 'toolCall') continue;
          const previous = previousTools.get(block.toolCallId);
          if (previous) {
            if (previous.status && previous.status !== 'running') block.status = previous.status;
            if(previous.diff)block.diff=structuredClone(previous.diff);
            if (previous.output !== undefined) block.output = previous.output;
            if (block.input === undefined && previous.input !== undefined) block.input = previous.input;
          }
        }
        const toolIds = new Set(content.filter(block => block.type === 'toolCall').map(block => block.toolCallId));
        for (const block of message.content ?? []) if (block.type === 'toolCall' && !toolIds.has(block.toolCallId)) content.push(block);
        if (content.length > MAX_CONTENT_BLOCKS) fail('STATE_LIMIT', '消息内容块数量达到上限');
        message.content = content;message.text = contentText(content);
        // Older tool events can arrive before their assistant envelope. Adopt their
        // execution state once, instead of leaving a duplicate synthetic message.
        s.messages = s.messages.filter(item => item === message || item.runId !== event.runId ||
          !item.id.startsWith('tool-') || !item.content?.every(block => block.type === 'toolCall' && toolIds.has(block.toolCallId)));
      } else {
        message.text = typeof d.text === 'string' ? d.text : '';
        if (message.content) message.content = [{type:'text',text:message.text},...message.content.filter(block => block.type !== 'text')];
      }
      message.status = ['failed','interrupted'].includes(d.status) ? d.status : d.error ? 'failed' : 'completed';
      if (typeof d.error === 'string' && d.error) message.error = d.error;else delete message.error;
      if (!hasConversationContent(message)) s.messages = s.messages.filter(item => item !== message);
    } else if (event.type.startsWith('tool.')) {
      if (!['tool.started','tool.output','tool.completed'].includes(event.type) || typeof d.toolCallId !== 'string' || !d.toolCallId) return;
      let message = s.messages.find(item => item.runId === event.runId && item.content?.some(block => block.type === 'toolCall' && block.toolCallId === d.toolCallId));
      if (!message) {
        message = this.assistantMessage(s, event, 'tool-' + event.runId + '-' + d.toolCallId);
        message.content = [{type:'toolCall',toolCallId:d.toolCallId,toolName:d.toolName ?? '',status:'running'}];
        message.status = 'completed';
      }
      const block = message.content.find(block => block.type === 'toolCall' && block.toolCallId === d.toolCallId);
      if (d.toolName) block.toolName = d.toolName;
      if (event.type === 'tool.started') { block.input = inputPreview(d.input);block.status ??= 'running'; }
      else {
        block.output = typeof d.text === 'string' ? d.text.slice(-TOOL_OUTPUT_LIMIT) : '';
        if (event.type === 'tool.completed') {block.status = d.isError ? 'failed' : 'completed';const diff=normalizedDiff(d.diff);if(diff&&!d.isError)block.diff=diff;}
      }
    } else if (finished.has(event.type)) {
      s.activeRunId = null;
      s.activity={...s.activity,type:'idle'};
      for(const item of s.queue??[])if(item.runId===event.runId&&item.status==='queued'){item.status=event.type==='run.completed'?'failed':'interrupted';item.error=event.type==='run.completed'?'任务已结束，消息未执行':'任务已中断，消息未确认执行，请核对后重试';}
      s.status = event.type === 'run.interrupted' ? 'interrupted' : event.type === 'run.failed' ? 'failed' : 'idle';
      if (event.type === 'run.failed' || event.type === 'run.interrupted') s.lastError = {code:d.code ?? 'REMOTE_ERROR',message:d.message ?? '远端执行中断'};
      for (const message of s.messages) {
        if (message.role !== 'assistant' || message.runId !== event.runId) continue;
        if (!message.status || message.status === 'streaming') {
          message.status = event.type === 'run.completed' ? 'completed' : event.type === 'run.failed' ? 'failed' : 'interrupted';
          if (s.lastError && (event.type === 'run.failed' || event.type === 'run.interrupted')) message.error = s.lastError.message;
        }
        for (const block of message.content ?? []) if (block.type === 'toolCall' && block.status === 'running') block.status = event.type === 'run.failed' ? 'failed' : 'interrupted';
      }
      s.messages = s.messages.filter(message => message.role !== 'assistant' || hasConversationContent(message));
    }
  }
  assistantMessage(snapshot, event, id) {
    let message = snapshot.messages.find(item => item.id === id && item.runId === event.runId);
    if (!message) { message = {id,role:'assistant',text:'',runId:event.runId,createdAt:event.time};snapshot.messages.push(message); }
    return message;
  }
  requestHash(prompt, model, operation='prompt', images=[]) { return createHash('sha256').update(JSON.stringify({prompt,model,...(images.length?{images}:{}),...(operation==='compact'?{operation}:{})})).digest('hex'); }
  existingRequest(sessionId, requestId, hash) {
    const request = this.record(sessionId).requests.get(requestId);
    if (request && request.hash !== hash) fail('REQUEST_CONFLICT', '此请求标识已用于不同内容');
    return request;
  }
  begin(sessionId, requestId, prompt, model, operation='prompt', images=[]) {
    const runId = randomUUID(); this.append(sessionId, runId, 'run.started', {requestId,prompt,model,...(images.length?{images}:{}),...(operation==='compact'?{operation}:{}),payloadHash:this.requestHash(prompt,model,operation,images)}); return runId;
  }
  commitFork(stage,params,messages,fork){
    const sessionId=identifier(params.sessionId);if(fs.existsSync(path.join(this.deletedRoot,sessionId)))fail('SESSION_DELETED','此会话已彻底删除');if(this.sessions.has(sessionId)||fs.existsSync(this.directory(sessionId)))fail('SESSION_CONFLICT','目标会话已存在');
    if(this.sessions.size>=200)fail('CAPACITY_EXCEEDED','远端会话数量达到当前版本上限');
    const record=this.emptyRecord(sessionId);const time=new Date().toISOString();
    const events=[{sessionId,runId:null,seq:1,type:'session.created',time,data:{cwd:params.cwd,projectId:params.projectId.slice(0,200),title:params.title.slice(0,200)}},{sessionId,runId:null,seq:2,type:'session.forked',time,data:{messages,fork}}];
    for(const event of events){this.apply(record,event);record.events.push(event);}
    if(Buffer.byteLength(JSON.stringify(record.snapshot))>2*1024*1024)fail('STATE_LIMIT','会话内容较多，无法创建分支');
    privateDirectory(stage);for(const event of events)durableAppend(path.join(stage,'events.jsonl'),event);
    record.bytes=fs.statSync(path.join(stage,'events.jsonl')).size;fs.renameSync(stage,this.directory(sessionId));this.sessions.set(sessionId,record);
    for(const event of events)this.emit('event',event);return this.snapshot(sessionId);
  }
  recoverInterrupted() {
    for (const {snapshot:s} of this.sessions.values()) if (s.activeRunId) {
      this.append(s.sessionId, s.activeRunId, 'run.interrupted', {code:'REMOTE_RESTARTED',message:'远端服务已重启，上次操作结果可能未完整记录，请先核对再继续'});
    }
  }
}
