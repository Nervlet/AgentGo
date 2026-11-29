import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {fail, identifier} from './errors.mjs';
import {contentText,toolResultText,conversationImageRefs} from './conversation-content.mjs';
import {normalizedDiff} from './tool-diff.mjs';
import { ARTIFACT_ENTRY, artifactImageBlock } from './artifacts.mjs';
import {TurnChangeStore, TURN_CHANGES_TYPE} from './turn-changes.mjs';

export const HISTORY_PAGE_BYTES = 512 * 1024;
export const HISTORY_PAGE_SIZE = 40;
const PREVIEW_TEXT = 16000;
// Decode one preview at a time; a screenful of attachments must not spawn many WASM workers.
let previewWork = Promise.resolve();
async function resizePreview(bytes, mimeType) {
  const {resizeImage} = await import('@earendil-works/pi-coding-agent');
  return resizeImage(bytes, mimeType, {maxWidth:320, maxHeight:240, maxBytes:18 * 1024, jpegQuality:75});
}

// Keep only small textual excerpts while indexing; never copy image data, tool inputs or outputs.
function navigationText(content) {
  let text = '';
  if (typeof content === 'string') text = content.slice(0, 512);
  else if (Array.isArray(content)) {
    for (const block of content) {
      if (block?.type !== 'text' || typeof block.text !== 'string') continue;
      text += (text ? '\n' : '') + block.text.slice(0, Math.max(0, 512 - text.length));
      if (text.length >= 512) break;
    }
    if (!text.trim() && content.some(block => block?.type === 'image')) text = '[图片]';
  }
  text = text.slice(0, 512);
  const last = text.charCodeAt(text.length - 1);
  return last >= 0xd800 && last <= 0xdbff ? text.slice(0, -1) : text;
}

function regularFile(file) {
  const stat = fs.lstatSync(file);
  if (!stat.isFile() || stat.isSymbolicLink() || (process.getuid && stat.uid !== process.getuid()))
    fail('UNSAFE_DATA_DIRECTORY', 'Pi 会话文件权限不正确');
  return stat;
}

/** A disposable byte-offset index over Pi's native JSONL, never a second transcript. */
export class PiHistory {
  constructor(directory, cwd, {resizeImage = resizePreview, historyCwd = cwd} = {}) {
    this.directory = path.join(directory, 'pi'); this.cwd = cwd; this.historyCwd = historyCwd;
    this.file = ''; this.offset = 0; this.entries = new Map(); this.branch = [];
    this.messages = []; this.results = new Map(); this.nestedCalls = new Set(); this.runId = ''; this.identity = '';
    this.navigation = []; this.revision = 'empty';
    this.imagePreviews = new Map(); this.resizeImage = resizeImage;
    this.turns = new Map(); this.changeStore = new TurnChangeStore(directory, cwd);
  }
  sync() {
    if (!fs.existsSync(this.directory)) return;
    const candidates = fs.readdirSync(this.directory).filter(name => name.endsWith('.jsonl'))
      .map(name => { const file = path.join(this.directory, name); return {file, stat:regularFile(file)}; })
      .sort((a, b) => b.stat.mtimeMs - a.stat.mtimeMs);
    const candidate = candidates[0]; if (!candidate) return;
    const identity = `${candidate.stat.dev}:${candidate.stat.ino}`;
    if (candidate.file !== this.file || this.identity !== identity || candidate.stat.size < this.offset) {
      this.file = candidate.file; this.identity = identity; this.offset = 0;
      this.entries.clear(); this.branch = []; this.messages = []; this.results.clear(); this.nestedCalls.clear(); this.runId = '';
      this.navigation = []; this.revision = 'empty';
      this.imagePreviews.clear();
    }
    if (candidate.stat.size === this.offset) return;
    const fd = fs.openSync(this.file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
    let position = this.offset, pending = Buffer.alloc(0), leaf;
    try {
      const buffer = Buffer.allocUnsafe(64 * 1024);
      while (position < candidate.stat.size) {
        const count = fs.readSync(fd, buffer, 0, Math.min(buffer.length, candidate.stat.size - position), position);
        if (!count) break;
        position += count; pending = Buffer.concat([pending, buffer.subarray(0, count)]);
        let start = 0, end;
        while ((end = pending.indexOf(10, start)) >= 0) {
          const bytes = pending.subarray(start, end); const offset = this.offset;
          this.offset += bytes.length + 1; start = end + 1;
          if (!bytes.length) continue;
          let entry; try { entry = JSON.parse(bytes.toString('utf8')); }
          catch { fail('HISTORY_INVALID', 'Pi 会话记录损坏，原始文件未修改'); }
          if (offset === 0) {
            if (entry.type !== 'session' || entry.version !== 3 || path.resolve(entry.cwd) !== this.historyCwd)
              fail('HISTORY_INVALID', 'Pi 会话目录或格式不匹配');
            continue;
          }
          if (!entry.id || this.entries.has(entry.id) || (entry.parentId !== null && !this.entries.has(entry.parentId)))
            fail('HISTORY_INVALID', 'Pi 会话分支记录不完整');
          const ref = {id:entry.id, parentId:entry.parentId, type:entry.type, role:entry.message?.role,
            offset, length:bytes.length, timestamp:entry.timestamp,
            toolCallId:entry.message?.toolCallId, toolIds:entry.message?.role==='assistant'&&Array.isArray(entry.message.content)?entry.message.content.filter(block=>block.type==='toolCall').map(block=>block.id):[],
            nestedIds:entry.message?.nestedCalls?.calls.map(call=>call.id) ?? [],
            preview: ['user', 'assistant'].includes(entry.message?.role) ? navigationText(entry.message.content) : '',
            changes:entry.type === 'custom' && entry.customType === TURN_CHANGES_TYPE ?
              {turnId:entry.data.turnId, root:entry.data.root, state:entry.data.state, fileCount:entry.data.files.length, files:[], ...(entry.data.error ? {error:entry.data.error} : {})} : undefined,
            artifact:entry.type==='custom'&&entry.customType===ARTIFACT_ENTRY?artifactImageBlock(entry.data):undefined,
            runId:entry.type === 'custom' && entry.customType === 'agentgo.run' ? entry.data?.runId : undefined};
          this.entries.set(entry.id, ref); leaf = ref;
        }
        pending = pending.subarray(start);
      }
    } catch (error) { this.identity = ''; throw error; } finally { fs.closeSync(fd); }
    // A writer may be midway through a line. Leave its bytes unread until the next sync.
    if (!leaf) return;
    const branch = []; let current = leaf;
    while (current) { branch.push(current); current = this.entries.get(current.parentId); }
    this.branch = branch.reverse(); this.messages = []; this.results = new Map(); this.nestedCalls.clear();
    let runId = '', turnId = '', explicitRun=false; const toolOwners=new Map();
    this.turns.clear(); const lastAssistants = new Map(), toolResults=new Map();
    for (const ref of this.branch) {
      if (ref.runId) {runId = ref.runId;explicitRun=true;}
      if (ref.changes) this.turns.set(ref.changes.turnId, ref);
      if(ref.artifact){
        const source=toolResults.get(ref.artifact.detailRef.split(':')[0]);
        if(source&&source.turnId===turnId&&source.effectiveRunId===runId){
          ref.turnId=turnId;ref.effectiveRunId=runId;ref.role='assistant';this.messages.push(ref);
        }
      }
      if (ref.type !== 'message') continue;
      if (ref.role === 'user') turnId = ref.id;
      ref.turnId = turnId; ref.turnChanges = undefined;
      if (ref.role === 'assistant') lastAssistants.set(turnId, ref);
      // Plain Pi sessions (including existing histories) need no AgentGo metadata.
      if (!explicitRun && ref.role === 'user') runId = 'pi-' + ref.id;
      ref.effectiveRunId = runId || 'pi-history';
      if (ref.role === 'user' || ref.role === 'assistant') {this.messages.push(ref);for(const id of ref.toolIds)toolOwners.set(id,ref.id);}
      else if (ref.role === 'toolResult') {
        toolResults.set(ref.id,ref);
        this.results.set(toolOwners.get(ref.toolCallId)+':'+ref.toolCallId, ref);
        for (const id of ref.nestedIds) this.nestedCalls.add(ref.effectiveRunId + ':' + id);
      }
    }
    for (const [id, ref] of lastAssistants) {
      ref.turnChanges = this.turns.get(id)?.changes;
    }
    this.runId = runId;
    this.revision = createHash('sha256').update(this.identity + ':' + leaf.id).digest('hex');
    this.indexNavigation();
  }
  indexNavigation() {
    const refs = this.messages, indices = [];
    const firstUser = refs.findIndex(ref => ref.role === 'user');
    if (firstUser >= 0) {
      const leading = refs.findIndex((ref, index) => index < firstUser && ref.preview.trim());
      if (leading >= 0) indices.push(leading);
      refs.forEach((ref, index) => { if (ref.role === 'user') indices.push(index); });
    } else {
      refs.forEach((ref, index) => { if (ref.role === 'assistant' && ref.preview.trim()) indices.push(index); });
      if (!indices.length && refs.length) indices.push(0);
    }
    this.navigation = indices.map((messageIndex, index) => {
      const ref = refs[messageIndex], end = indices[index + 1] ?? refs.length;
      let preview = ref.preview;
      for (let next = messageIndex + 1; next < end; next++) {
        if (refs[next].role === 'assistant' && refs[next].preview.trim()) { preview = refs[next].preview; break; }
      }
      return {piEntryId:ref.id, messageIndex, role:ref.role, text:ref.preview, preview, createdAt:ref.timestamp};
    });
  }
  navigationPage({offset = 0, limit = 400, revision} = {}) {
    this.sync();
    if (revision !== undefined && revision !== this.revision) fail('HISTORY_CHANGED', '会话目录已变化，请重新加载');
    if (!Number.isSafeInteger(offset) || offset < 0 || offset > this.navigation.length ||
      !Number.isInteger(limit) || limit < 1 || limit > 1000) fail('INVALID_CURSOR', '会话目录分页位置无效');
    const anchors = []; let bytes = 0;
    for (let index = offset; index < this.navigation.length && anchors.length < limit; index++) {
      const anchor = this.navigation[index], size = Buffer.byteLength(JSON.stringify(anchor));
      if (anchors.length && bytes + size > HISTORY_PAGE_BYTES) break;
      anchors.push({...anchor}); bytes += size;
    }
    const nextOffset = offset + anchors.length;
    return {revision:this.revision, total:this.navigation.length, anchors, nextOffset, hasMore:nextOffset < this.navigation.length};
  }
  read(ref) {
    const fd = fs.openSync(this.file, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
    try {
      const bytes = Buffer.allocUnsafe(ref.length); let offset = 0;
      while (offset < bytes.length) {
        const count = fs.readSync(fd, bytes, offset, bytes.length - offset, ref.offset + offset);
        if (!count) fail('HISTORY_CHANGED', 'Pi 会话已变化，请重新加载');
        offset += count;
      }
      return JSON.parse(bytes.toString('utf8'));
    } finally { fs.closeSync(fd); }
  }
  async changes({turnId, path: filePath, activeRunId = null, offset, limit} = {}) {
    this.sync();
    const selected = turnId || this.messages.findLast(ref => ref.role === 'user')?.id;
    const user = this.messages.find(ref => ref.role === 'user' && ref.id === selected);
    if (!user) fail('TURN_NOT_FOUND', '此轮消息不在当前会话分支中');
    const ref = this.turns.get(selected);
    if (!ref) return {turnId:selected, root:this.cwd, state:'unavailable', fileCount:0, files:[], error:'此轮未记录文件快照'};
    const record = this.read(ref).data;
    if (record.state === 'running' && user.effectiveRunId !== activeRunId)
      return {turnId:selected, root:record.root, state:'unavailable', fileCount:0, files:[], error:'本轮结束前未保存完整文件快照'};
    return this.changeStore.read(record, filePath, {offset, limit});
  }
  project(ref, activeRunId = null) {
    if(ref.artifact)return {id:'pi-'+ref.id,piEntryId:ref.id,role:'assistant',text:'',content:[ref.artifact],
      runId:ref.effectiveRunId,createdAt:ref.timestamp,status:'completed'};
    const entry = this.read(ref), raw = entry.message;
    const values = typeof raw.content === 'string' ? [{type:'text', text:raw.content}] : raw.content ?? [];
    const content = values.flatMap((block, index) => {
      const detailRef = ref.id + ':' + index;
      if (block.type === 'text' || block.type === 'thinking') {
        const text = String(block.type === 'thinking' ? block.thinking ?? '' : block.text ?? '');
        return [{type:block.type, text:text.slice(0, raw.role === 'user' ? 128000 : PREVIEW_TEXT), ...(text.length > (raw.role === 'user' ? 128000 : PREVIEW_TEXT) ? {detailRef} : {})}];
      }
      if (block.type === 'image') return [{type:'image', mimeType:block.mimeType, detailRef}];
      if (block.type !== 'toolCall') return [];
      const result = this.results.get(ref.id+':'+block.id), output = result ? this.read(result).message : undefined;
      const diff = !output?.isError ? normalizedDiff(output?.details?.agentgoDiff) : undefined;
      const args = block.arguments ?? {}, target = args.path ?? args.file_path ?? args.command ?? args.pattern ?? args.url;
      return [{type:'toolCall', toolCallId:block.id, toolName:block.name,
        input:typeof target === 'string' ? target.slice(0, 180) : '', detailRef,
        status:output ? output.isError ? 'failed' : 'completed' : ref.effectiveRunId === activeRunId ? 'running' : 'interrupted',
        ...(diff ? {diff:{...diff, patch:''}} : {})},...conversationImageRefs(output?.content,result?.id,block.id)];
    });
    return {id:'pi-' + ref.id, piEntryId:ref.id, role:raw.role, text:contentText(content), content,
      runId:ref.effectiveRunId, createdAt:entry.timestamp, ...(ref.turnChanges ? {turnChanges:ref.turnChanges.state === 'running' && ref.effectiveRunId !== activeRunId ?
        {...ref.turnChanges, state:'unavailable', error:'本轮结束前未保存完整文件快照'} : ref.turnChanges} : {}),
      ...(raw.role === 'assistant' ? {status:raw.stopReason === 'error' ? 'failed' : raw.stopReason === 'aborted' ? 'interrupted' : 'completed',
        ...(raw.errorMessage ? {error:raw.errorMessage} : {})} : {})};
  }
  page({before, after, around, limit = HISTORY_PAGE_SIZE, activeRunId = null} = {}) {
    this.sync();
    if ([before, after, around].filter(Boolean).length > 1) fail('INVALID_CURSOR', '不能同时指定多个历史位置');
    if (!Number.isInteger(limit) || limit < 1 || limit > 100) fail('INVALID_CURSOR', '历史分页数量无效');
    const refs = this.messages;
    const locate = id => { const index = refs.findIndex(ref => ref.id === id); if (index < 0) fail('INVALID_CURSOR', '历史位置已变化，请重新加载'); return index; };
    const boundary = before ? locate(before) : after ? locate(after) + 1 : refs.length;
    const positions = [];
    if (around) {
      const target = locate(around); positions.push(target);
      for (let distance = 1; positions.length < limit && (target - distance >= 0 || target + distance < refs.length); distance++) {
        if (target - distance >= 0) positions.push(target - distance);
        if (positions.length < limit && target + distance < refs.length) positions.push(target + distance);
      }
    } else {
      for (let index = after ? boundary : boundary - 1; index >= 0 && index < refs.length && positions.length < limit; index += after ? 1 : -1) positions.push(index);
    }
    const selected = []; let bytes = 0;
    for (const i of positions) {
      const message = this.project(refs[i], activeRunId), size = Buffer.byteLength(JSON.stringify(message));
      if (selected.length && bytes + size > HISTORY_PAGE_BYTES) break;
      // A pathological single native message must not prevent every later page loading.
      if (size > HISTORY_PAGE_BYTES || message.content.length > 1024) {
        message.content = [{type:'text', text:'这条消息较长，展开读取完整内容', detailRef:refs[i].id + ':all'}];
        message.text = contentText(message.content);
      }
      selected.push({index:i, message}); bytes += Math.min(size, HISTORY_PAGE_BYTES);
    }
    selected.sort((left, right) => left.index - right.index);
    return {messages:selected.map(item => item.message), history:{
      before:selected.length && selected[0].index > 0 ? selected[0].message.piEntryId : undefined,
      after:selected.length && selected.at(-1).index < refs.length - 1 ? selected.at(-1).message.piEntryId : undefined,
      total:refs.length, revision:this.revision}};
  }
  message(entryId, activeRunId = null) {
    this.sync(); const ref = this.messages.find(ref => ref.id === entryId);
    if (!ref) fail('MESSAGE_NOT_FOUND', '原生会话中没有这条消息');
    return this.project(ref, activeRunId);
  }
  detail({detailRef, field = 'output', offset = 0, limit = 16000}) {
    this.sync();
    if (field === 'thumbnail') {
      if (offset !== 0) fail('INVALID_CURSOR', '缩略图不支持分页');
      return this.imagePreview(detailRef);
    }
    if (typeof detailRef !== 'string') fail('INVALID_ARGUMENT', '缺少内容标识');
    const [entryId, index] = detailRef.split(':'); identifier(entryId);
    const ref = this.contentReference(entryId);
    if (!ref) fail('MESSAGE_NOT_FOUND', '原生会话中没有这条消息');
    const raw = this.read(ref).message;
    const content = typeof raw.content === 'string' ? [{type:'text', text:raw.content}] : raw.content;
    let text = '', diff, mimeType;
    if (index === 'all') text = content.map(block => block.text ?? block.thinking ?? (block.type === 'toolCall' ? JSON.stringify(block.arguments) : '[图片]')).join('\n');
    else {
      if (!/^\d+$/.test(index) || !content[Number(index)]) fail('INVALID_ARGUMENT', '内容标识无效');
      const block = content[Number(index)];
      if (block.type === 'toolCall') {
        const result = this.results.get(ref.id+':'+block.id), output = result ? this.read(result).message : undefined;
        diff = !output?.isError ? normalizedDiff(output?.details?.agentgoDiff) : undefined;
        if (field === 'input') text = JSON.stringify(block.arguments ?? {}, null, 2);
        else if (field === 'diff') text = diff?.patch ?? '';
        else if (field === 'output') text = toolResultText(output);
        else fail('INVALID_ARGUMENT', '工具内容字段无效');
      } else if (block.type === 'image') { text = block.data; mimeType = block.mimeType; }
      else text = block.text ?? block.thinking ?? '';
    }
    if (!Number.isSafeInteger(offset) || offset < 0 || offset > text.length || !Number.isInteger(limit) || limit < 1 || limit > 32000)
      fail('INVALID_CURSOR', '内容分页位置无效');
    const nextOffset = Math.min(text.length, offset + limit);
    return {detailRef, field, text:text.slice(offset, nextOffset), nextOffset, hasMore:nextOffset < text.length,
      ...(diff ? {diff:{...diff, patch:''}} : {}), ...(mimeType ? {mimeType} : {})};
  }
  imagePreview(detailRef) {
    if (typeof detailRef !== 'string' || !/^[A-Za-z0-9_-]{1,100}:[0-9]+$/.test(detailRef))
      fail('INVALID_ARGUMENT', '图片标识无效');
    const [entryId, index] = detailRef.split(':');
    const ref = this.contentReference(entryId);
    if (!ref) fail('MESSAGE_NOT_FOUND', '原生会话中没有这条消息');
    const cached = this.imagePreviews.get(detailRef);
    if (cached) return cached;
    const identity = this.identity;
    const pending = previewWork.then(async () => {
      if (this.identity !== identity) fail('HISTORY_CHANGED', '会话已变化，请重新加载');
      const image = this.read(ref).message.content?.[Number(index)];
      if (image?.type !== 'image' || !/^image\/(png|jpeg|webp|gif)$/.test(image.mimeType) ||
        typeof image.data !== 'string' || image.data.length > 28 * 1024 * 1024)
        fail('INVALID_ARGUMENT', '此内容不是可预览的图片');
      const result = await this.resizeImage(Buffer.from(image.data, 'base64'), image.mimeType);
      if (!result?.data || result.data.length > 24 * 1024 || !/^image\/(png|jpeg|webp|gif)$/.test(result.mimeType))
        fail('IMAGE_PREVIEW_FAILED', '缩略图生成失败，请重试');
      return {detailRef, field:'thumbnail', text:result.data, mimeType:result.mimeType, nextOffset:result.data.length, hasMore:false};
    });
    previewWork = pending.catch(() => {});
    this.imagePreviews.set(detailRef, pending);
    while (this.imagePreviews.size > 32) this.imagePreviews.delete(this.imagePreviews.keys().next().value);
    pending.catch(() => { if (this.imagePreviews.get(detailRef) === pending) this.imagePreviews.delete(detailRef); });
    return pending;
  }
  contentReference(entryId) {
    return this.messages.find(ref => ref.id === entryId) ?? [...this.results.values()].find(ref => ref.id === entryId);
  }
  runOutput(runId) {
    this.sync(); return this.messages.filter(ref => ref.effectiveRunId === runId && ref.role === 'assistant')
      .map(ref => contentText(this.read(ref).message.content)).filter(Boolean).join('\n\n');
  }
}
