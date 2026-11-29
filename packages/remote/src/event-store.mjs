import {normalizedDiff} from './tool-diff.mjs';
import {normalizeModel} from './model.mjs';
import fs from 'node:fs';
import path from 'node:path';
import { PiHistory, HISTORY_PAGE_BYTES } from './pi-history.mjs';
import { EventEmitter } from 'node:events';
import { createHash, randomUUID } from 'node:crypto';
import { fail, identifier, text } from './errors.mjs';
import { privateDirectory, canonicalCwd, durableAppend } from './paths.mjs';
import { ControlStore } from './control-store.mjs';
import { contentText, conversationContent, hasConversationContent, inputPreview, TOOL_OUTPUT_LIMIT, MAX_CONTENT_BLOCKS } from './conversation-content.mjs';

const sessionDirectories=s=>[s.cwd,s.workspace?.sourceCwd,s.retainedWorkspace?.sourceCwd,
  ...(s.retainedWorkspace?[path.join(s.retainedWorkspace.root,path.relative(s.retainedWorkspace.sourceRoot,s.retainedWorkspace.sourceCwd))]:[])];

const finished = new Set(['run.completed','run.failed','run.stopped','run.interrupted']);
const eventTypes = new Set([...finished, 'session.created', 'session.title', 'session.queue', 'session.workspace',
  'session.usage', 'session.activity', 'session.history', 'session.model', 'run.started', 'message.user', 'message.context',
  'message.delta', 'message.completed', 'tool.started', 'tool.output', 'tool.completed', 'artifact.presented']);
export class EventStore extends EventEmitter {
  constructor(dataDir) {
    super(); this.root = privateDirectory(path.join(dataDir, 'sessions')); this.sessions = new Map();
    this.deletedRoot = privateDirectory(path.join(dataDir, 'deleted-sessions'));
    // IDs alone prevent stale clients from recreating erased conversations; no history is retained.
    for (const name of fs.readdirSync(this.deletedRoot)) {
      if (/^[A-Za-z0-9_-]{1,100}$/.test(name)) fs.rmSync(this.directory(name), {recursive:true, force:true});
    }
    this.control = new ControlStore(dataDir);
    for (const row of this.control.load()) {
      const sessionId = row.sessionId, directory = this.directory(sessionId);
      if (fs.existsSync(path.join(this.deletedRoot, sessionId))) { this.control.deleteSession(sessionId); continue; }
      if (!fs.existsSync(directory) || !fs.lstatSync(directory).isDirectory()) fail('STATE_CORRUPT', '远端会话目录缺失，未自动重试任务');
      const record = this.emptyRecord(sessionId);
      record.snapshot = {...row.snapshot, latestSeq:row.sequenceCeiling, messages:row.pendingMessage?[row.pendingMessage]:[]};
      record.sequenceCeiling = row.sequenceCeiling; record.pendingMessage=row.pendingMessage;
      record.requests = row.requests; record.runs = row.runs;
      record.history = new PiHistory(directory, row.snapshot.cwd, {historyCwd:row.snapshot.historyCwd});
      this.sessions.set(sessionId, record);
    }
  }
  emptyRecord(sessionId) {
    return { snapshot: { sessionId, cwd: '', projectId: '', title: '', status: 'idle', activeRunId: null, latestSeq: 0, updatedAt: '', messages: [], queue: [], activity: {type:'idle'} }, sequenceCeiling:0, requests:new Map(), runs:new Map(), history:null, committedSinceCheckpoint:0 };
  }
  directory(sessionId) { return path.join(this.root, identifier(sessionId)); }
  record(sessionId) { if (fs.existsSync(path.join(this.deletedRoot, identifier(sessionId)))) fail('SESSION_DELETED', '此会话已彻底删除'); const record = this.sessions.get(identifier(sessionId)); if (!record) fail('SESSION_NOT_FOUND', '会话不存在'); return record; }
  snapshot(sessionId, params = {}) {
    const record = this.record(sessionId), snapshot = structuredClone(record.snapshot);
    const page = record.history.page({...params, activeRunId:snapshot.activeRunId});
    const durable = new Set(page.messages.map(message => message.piEntryId));
    const nativeUserRuns = new Set(record.history.messages.filter(ref => ref.role === 'user').map(ref => ref.effectiveRunId));
    const completedNativeRuns = new Set(record.history.messages.filter(ref => ref.role === 'assistant' &&
      record.runs.get(ref.effectiveRunId)?.status === 'completed').map(ref => ref.effectiveRunId));
    for(const message of page.messages){
      const live=snapshot.messages.find(item=>item.piEntryId===message.piEntryId&&item.runId===snapshot.activeRunId);
      for(const block of message.content??[]){
        if(block.type!=='toolCall'||block.status!=='running')continue;
        const preview=live?.content?.find(item=>item.toolCallId===block.toolCallId);
        if(preview?.output)block.output=preview.output;
      }
    }
    snapshot.messages = page.history.after ? page.messages : page.messages.concat(snapshot.messages.filter(message =>
      !durable.has(message.piEntryId) && !record.history.entries.has(message.piEntryId) &&
      // Nested calls are already recorded inside the native parent result, including
      // failed/cancelled runs. They never form an additional assistant turn.
      !(message.content?.length && message.content.every(block =>
        ['toolCall','image'].includes(block.type) && record.history.nestedCalls.has(message.runId + ':' + block.toolCallId))) &&
      // Only unfinished previews belong after the native tail. A successful run's native
      // transcript supersedes its unanchored transport remnants; never append them to a
      // later question. Failed/interrupted output and active streams remain inspectable.
      !(!message.piEntryId && message.role === 'assistant' && completedNativeRuns.has(message.runId) &&
        !message.error && ['streaming','completed'].includes(message.status)) &&
      !(message.id === record.pendingMessage?.id && nativeUserRuns.has(message.runId))));
    if(!page.history.after && record.pendingMessage && !nativeUserRuns.has(record.pendingMessage.runId) && !snapshot.messages.some(message=>message.id===record.pendingMessage.id))snapshot.messages.push(structuredClone(record.pendingMessage));
    snapshot.history = page.history;
    return snapshot;
  }
  page(sessionId, params) { const {messages,history}=this.snapshot(sessionId,params); return {messages,history}; }
  navigation(sessionId, params) { return this.record(sessionId).history.navigationPage(params); }
  detail(sessionId, params) { return this.record(sessionId).history.detail(params); }
  persist(record) { this.control.save(record); }
  list() { return [...this.sessions.values()].map(({snapshot:s}) => ({sessionId:s.sessionId,cwd:s.cwd,projectId:s.projectId,title:s.title,status:s.status,latestSeq:s.latestSeq,updatedAt:s.updatedAt})); }
  ensure(params) {
    const sessionId = identifier(params.sessionId);
    if (fs.existsSync(path.join(this.deletedRoot, sessionId))) fail('SESSION_DELETED', '此会话已彻底删除，请新建会话'); const cwd = canonicalCwd(text(params.cwd, '目录', 4096));
    const existing = this.sessions.get(sessionId);
    if (existing) { if (!sessionDirectories(existing.snapshot).includes(cwd)) fail('SESSION_CONFLICT', '此会话已绑定其他目录'); return this.snapshot(sessionId); }
    privateDirectory(this.directory(sessionId)); const record=this.emptyRecord(sessionId); record.history=new PiHistory(this.directory(sessionId),cwd); this.sessions.set(sessionId,record);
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
  setModel(params) {
    const current=this.record(params.sessionId).snapshot;
    if(current.activeRunId)fail('RUN_ACTIVE','The chat is running. Wait for it to finish before changing its model.');
    const revision=current.modelRevision??0;
    if(!Number.isSafeInteger(params.modelRevision)||params.modelRevision!==revision)
      fail('MODEL_CONFLICT','The chat model changed on another device. Refresh and choose again.');
    const model=normalizeModel(params.model);
    this.append(current.sessionId,null,'session.model',{model,modelRevision:revision+1});
    return {snapshot:this.snapshot(current.sessionId)};
  }
  validateDeletion(params) {
    const sessionId = identifier(params.sessionId), record = this.sessions.get(sessionId);
    const expectedProject = text(params.projectId, '项目标识', 200), suppliedCwd = text(params.cwd, '目录', 4096);
    if (record) {
      let expectedCwd; try { expectedCwd = canonicalCwd(suppliedCwd); } catch { expectedCwd = path.resolve(suppliedCwd); }
      if (record.snapshot.projectId !== expectedProject || !sessionDirectories(record.snapshot).includes(expectedCwd))
        fail('SESSION_CONFLICT', '会话所属项目或目录不匹配，未删除');
      if (record.snapshot.activeRunId) fail('RUN_ACTIVE', '当前会话仍有运行任务');
    }
    return sessionId;
  }
  deleteSession(params) {
    const sessionId=this.validateDeletion(params);
    const marker = path.join(this.deletedRoot, sessionId);
    // Persist the deletion intent before touching files. Retrying after disconnect or process death is safe.
    if (!fs.existsSync(marker)) { durableAppend(marker, {deleted:true}); const fd=fs.openSync(this.deletedRoot,'r');try{fs.fsyncSync(fd);}finally{fs.closeSync(fd);} }
    this.control.deleteSession(sessionId);
    fs.rmSync(this.directory(sessionId), {recursive:true, force:true});
    this.sessions.delete(sessionId);
    return {sessionId, deleted:true};
  }
  append(sessionId, runId, type, data) {
    if (!eventTypes.has(type)) fail('INVALID_EVENT', '不支持的会话事件');
    if(type==='message.delta'&&(!['text','thinking'].includes(data.contentType)||!Number.isInteger(data.contentIndex)||data.contentIndex<0||data.contentIndex>=MAX_CONTENT_BLOCKS))fail('INVALID_EVENT','消息缺少有效的内容块标识');
    if(type==='message.completed'&&(!Array.isArray(data.content)||!['completed','failed','interrupted'].includes(data.status)))fail('INVALID_EVENT','消息缺少内容块或完成状态');
    const record = this.record(sessionId);
    const event = { sessionId, runId, seq: record.snapshot.latestSeq + 1, type, time: new Date().toISOString(), data };
    const transient=type.startsWith('message.')||type.startsWith('tool.')||type==='session.history';
    // Control changes become visible only after their atomic save succeeds. Token
    // deltas only touch the bounded live cache; restart always reads a fresh Pi page.
    const candidate = transient ? record : {...record, snapshot:structuredClone(record.snapshot),
      requests:new Map(record.requests), runs:new Map(record.runs), pendingMessage:structuredClone(record.pendingMessage)};
    if(event.seq > candidate.sequenceCeiling) {
      const reserved={...candidate,sequenceCeiling:event.seq+4095};
      if(transient)this.persist(reserved);
      candidate.sequenceCeiling=reserved.sequenceCeiling;
    }
    this.apply(candidate,event);
    if(type==='run.started')candidate.runs.set(runId,{status:'running',updatedAt:event.time});
    if(finished.has(type))candidate.runs.set(runId,{status:({'run.completed':'completed','run.failed':'failed','run.stopped':'cancelled','run.interrupted':'interrupted'})[type],updatedAt:event.time,error:data.message??''});
    if(!transient){this.persist(candidate);Object.assign(record,candidate);}
    // Only the uncheckpointed live tail is cached. Completed history belongs to Pi.
    while(record.snapshot.messages.length>80|| (record.snapshot.messages.length>1&&Buffer.byteLength(JSON.stringify(record.snapshot.messages))>HISTORY_PAGE_BYTES))record.snapshot.messages.shift();
    this.emit('event',event);
    if(type==='message.context')record.committedSinceCheckpoint++;
    if(finished.has(type)||record.committedSinceCheckpoint>=20){
      record.committedSinceCheckpoint=0;
      const page=this.snapshot(sessionId);
      record.snapshot.messages=structuredClone(page.messages);
      this.append(sessionId,null,'session.history',{messages:page.messages,history:page.history});
    }
    return event;
  }
  apply(record, event) {
    const s = record.snapshot, d = event.data;
    s.latestSeq = event.seq; s.updatedAt = event.time;
    if(event.type==='session.model'){s.model=structuredClone(d.model);s.modelRevision=d.modelRevision;}
    else if(event.type==='session.title'){s.title=d.title;s.titleRevision=d.titleRevision;}
    else if(event.type==='session.workspace'){
      s.workspace=structuredClone(d.workspace);
      if(d.workspaceMode){s.retainedWorkspace=structuredClone(d.retainedWorkspace);s.historyCwd=d.historyCwd;}
      if(d.cwd)s.cwd=d.cwd;
    }
    else if (event.type === 'session.created') { Object.assign(s, {cwd:d.cwd,projectId:d.projectId,title:d.title}); }
    else if(event.type==='session.history') {}
    else if (event.type === 'run.started') {
      if (d.replaceEntryId) { const index = s.messages.findIndex(message => message.piEntryId === d.replaceEntryId); if (index >= 0) s.messages = s.messages.slice(0, index); }
      s.status = 'running'; s.activeRunId = event.runId; delete s.lastError;
      if(!s.model&&d.model){s.model=structuredClone(d.model);s.modelRevision=(s.modelRevision??0)+1;}
      s.activeModel=structuredClone(d.model);
      if(s.workspace&&d.operation!=='compact')s.workspace={...s.workspace,state:'working',message:'正在修改独立工作区'};
      record.requests.set(d.requestId, {runId:event.runId,hash:d.payloadHash,...(d.operation?{kind:d.operation}:{})});
      s.activity={type:d.operation==='compact'?'compacting':'idle'};
      if(!d.operation){record.pendingMessage={id:'user-' + event.runId,role:'user',text:d.prompt,...(d.images?.length?{images:structuredClone(d.images)}:{}),runId:event.runId,createdAt:event.time};s.messages.push(record.pendingMessage);}
    } else if(event.type==='session.queue'){
      s.queue=structuredClone(d.queue);
      if(d.request)record.requests.set(d.request.requestId,{runId:event.runId,hash:d.request.hash,kind:'queue'});
    } else if(event.type==='session.usage'){s.usage=structuredClone(d.usage);
    } else if(event.type==='session.activity'){s.activity=structuredClone(d.activity);

    } else if(event.type==='message.user'){
      if(!s.messages.some(message=>message.id===d.messageId))s.messages.push({id:d.messageId,role:'user',text:d.text,...(d.images?.length?{images:structuredClone(d.images)}:{}),runId:event.runId,createdAt:event.time,...(d.requestId?{requestId:d.requestId}:{})});
    } else if(event.type==='message.context'){
      const message=s.messages.find(item=>item.id===d.messageId);if(message)message.piEntryId=d.piEntryId;
      if(record.pendingMessage?.id===d.messageId)record.pendingMessage.piEntryId=d.piEntryId;
      record.history?.sync();if(record.history?.entries.has(record.pendingMessage?.piEntryId))delete record.pendingMessage;
    } else if (event.type === 'artifact.presented') {
      if(!s.messages.some(message=>message.id===d.messageId))s.messages.push({id:d.messageId,piEntryId:d.piEntryId,role:'assistant',text:'',
        runId:event.runId,createdAt:event.time,status:'completed',content:structuredClone(d.content)});
    } else if (event.type === 'message.delta') {
      if (typeof d.delta !== 'string' || !d.delta) return;
      const message = this.assistantMessage(s, event, d.messageId);
      message.status = 'streaming';
      if (!['text','thinking'].includes(d.contentType) || !Number.isInteger(d.contentIndex) || d.contentIndex < 0 || d.contentIndex >= MAX_CONTENT_BLOCKS)
        fail('INVALID_EVENT', '消息缺少有效的内容块标识');
      const kind = d.contentType, index = d.contentIndex;
      while (message.content.length <= index) message.content.push({type:'text',text:''});
      if (message.content[index].type !== kind) message.content[index] = {type:kind,text:''};
      message.content[index].text = ((message.content[index].text ?? '') + d.delta).slice(0,64000);
      message.text = contentText(message.content);
    } else if (event.type === 'message.completed') {
      const message = this.assistantMessage(s, event, d.messageId);
      if (!Array.isArray(d.content) || !['completed','failed','interrupted'].includes(d.status)) fail('INVALID_EVENT', '消息缺少内容块或完成状态');
      const previousTools = new Map(s.messages.filter(item => item.runId === event.runId).flatMap(item => item.content ?? [])
        .filter(block => block.type === 'toolCall').map(block => [block.toolCallId, block]));
      const content = conversationContent(d.content);
      for (const block of content) {
        if (block.type !== 'toolCall') continue;
        const previous = previousTools.get(block.toolCallId);
        if (previous) {
          if (previous.status && previous.status !== 'running') block.status = previous.status;
          if(previous.diff)block.diff=structuredClone(previous.diff);
          if (previous.output !== undefined) block.output = previous.output;
          if (block.input === undefined && previous.input !== undefined) block.input = previous.input;
          if (!block.startedAt && previous.startedAt) block.startedAt = previous.startedAt;
        }
      }
      const toolIds = new Set(content.filter(block => block.type === 'toolCall').map(block => block.toolCallId));
      for (const item of s.messages.filter(item => item.runId === event.runId)) for (const block of item.content ?? []) {
        if (block.type === 'image' && toolIds.has(block.toolCallId) && !content.some(value =>
          value.type === 'image' && value.toolCallId === block.toolCallId && value.detailRef === block.detailRef)) content.push(block);
      }
      for (const block of message.content) if (block.type === 'toolCall' && !toolIds.has(block.toolCallId)) content.push(block);
      content.splice(MAX_CONTENT_BLOCKS);
      message.content = content;message.text = contentText(content);
      // Tool execution can precede completion of its assistant envelope. Adopt
      // its execution state once, without leaving a duplicate synthetic message.
      s.messages = s.messages.filter(item => item === message || item.runId !== event.runId ||
        !item.id.startsWith('tool-') || !item.content?.every(block => ['toolCall','image'].includes(block.type) && toolIds.has(block.toolCallId)));
      message.status = d.status;
      if (typeof d.error === 'string' && d.error) message.error = d.error;else delete message.error;
      if (!hasConversationContent(message)) s.messages = s.messages.filter(item => item !== message);
    } else if (event.type.startsWith('tool.')) {
      if (!['tool.started','tool.output','tool.completed'].includes(event.type) || typeof d.toolCallId !== 'string' || !d.toolCallId)
        fail('INVALID_EVENT', '工具事件无效');
      let message = s.messages.find(item => item.runId === event.runId && item.content?.some(block => block.type === 'toolCall' && block.toolCallId === d.toolCallId));
      if (!message) {
        message = this.assistantMessage(s, event, 'tool-' + event.runId + '-' + d.toolCallId);
        message.content = [{type:'toolCall',toolCallId:d.toolCallId,toolName:d.toolName ?? '',status:'running',startedAt:event.time}];
        message.status = 'completed';
      }
      const block = message.content.find(block => block.type === 'toolCall' && block.toolCallId === d.toolCallId);
      if (d.toolName) block.toolName = d.toolName;
      if (event.type === 'tool.started') { block.input = inputPreview(d.input);block.status ??= 'running';if(!block.startedAt)block.startedAt=event.time; }
      else {
        block.output = typeof d.text === 'string' ? d.text.slice(-TOOL_OUTPUT_LIMIT) : '';
        if (event.type === 'tool.completed') {block.status = d.isError ? 'failed' : 'completed';const diff=normalizedDiff(d.diff);if(diff&&!d.isError)block.diff=diff;}
      }
      if (event.type === 'tool.completed' && Array.isArray(d.content)) {
        const images=conversationContent(d.content).filter(value => value.type==='image').map(value=>({...value,toolCallId:d.toolCallId}));
        message.content=message.content.filter(value=>value.type!=='image'||value.toolCallId!==d.toolCallId).concat(images).slice(0,MAX_CONTENT_BLOCKS);
      }
    } else if (finished.has(event.type)) {
      s.activeRunId = null; delete s.activeModel;
      s.activity={...s.activity,type:'idle'};
      for(const item of s.queue??[])if(item.runId===event.runId&&item.status==='queued'){item.status=event.type==='run.completed'?'failed':'interrupted';item.error=event.type==='run.completed'?'任务已结束，消息未执行':'任务已中断，消息未确认执行，请核对后重试';}
      s.status = event.type === 'run.interrupted' || event.type === 'run.stopped' ? 'interrupted' : event.type === 'run.failed' ? 'failed' : 'idle';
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
    } else fail('INVALID_EVENT', '不支持的会话事件，原始记录未修改');
  }
  assistantMessage(snapshot, event, id) {
    let message = snapshot.messages.find(item => item.id === id && item.runId === event.runId);
    if (!message) { message = {id,role:'assistant',text:'',content:[],status:'streaming',runId:event.runId,createdAt:event.time};snapshot.messages.push(message); }
    return message;
  }
  requestHash(prompt, model, operation='prompt', images=[], replaceEntryId, recoverySeq) { return createHash('sha256').update(JSON.stringify({prompt,model,...(recoverySeq!==undefined?{recoverySeq}:{}),...(replaceEntryId?{replaceEntryId}:{}),...(images.length?{images}:{}),...(operation!=='prompt'?{operation}:{})})).digest('hex'); }
  existingRequest(sessionId, requestId, hash) {
    const request = this.record(sessionId).requests.get(requestId);
    if (request && request.hash !== hash) fail('REQUEST_CONFLICT', '此请求标识已用于不同内容');
    return request;
  }
  begin(sessionId, requestId, prompt, model, operation='prompt', images=[], replaceEntryId, recoverySeq, choice=model) {
    const runId = randomUUID(); this.append(sessionId, runId, 'run.started', {requestId,prompt,model:choice,...(replaceEntryId?{replaceEntryId}:{}),...(images.length?{images}:{}),...(operation!=='prompt'?{operation}:{}),payloadHash:this.requestHash(prompt,model,operation,images,replaceEntryId,recoverySeq)}); return runId;
  }
  commitFork(stage,params,fork){
    const sessionId=identifier(params.sessionId);if(fs.existsSync(path.join(this.deletedRoot,sessionId)))fail('SESSION_DELETED','此会话已彻底删除');
    if(this.sessions.has(sessionId)||fs.existsSync(this.directory(sessionId)))fail('SESSION_CONFLICT','目标会话已存在');
    const record=this.emptyRecord(sessionId);
    record.snapshot={...record.snapshot,cwd:params.cwd,projectId:params.projectId.slice(0,200),title:params.title.slice(0,200),fork,
       ...(params.model?{model:normalizeModel(params.model),modelRevision:1}:{})};
    privateDirectory(stage);fs.renameSync(stage,this.directory(sessionId));
    record.history=new PiHistory(this.directory(sessionId),params.cwd);this.sessions.set(sessionId,record);
    try{this.append(sessionId,null,'session.created',{cwd:params.cwd,projectId:record.snapshot.projectId,title:record.snapshot.title});}
    catch(error){this.sessions.delete(sessionId);fs.rmSync(this.directory(sessionId),{recursive:true,force:true});throw error;}
    return this.snapshot(sessionId);
  }
  recoverInterrupted() {
    for (const {snapshot:s} of this.sessions.values()) if (s.activeRunId) {
      this.append(s.sessionId, s.activeRunId, 'run.interrupted', {code:'REMOTE_RESTARTED',message:'远端服务已重启，上次操作结果可能未完整记录，请先核对再继续'});
    }
  }
}
