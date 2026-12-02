import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { projectArtifact, projectEntries, plain } from './durable-projection.mjs';
import { SIDE_CONTEXT_ENTRIES, boundedSideChatPassages, sideChatPassage } from '../../remote/src/side-chat-context.mjs';
import { findSubmission, isRecoveryRequest, publicRequestId } from './durable-requests.mjs';

export const HISTORY_PAGE_SIZE = 40;
const visible = entry => !!projectArtifact(entry, '') || (entry.model ?? []).some(message => ['user', 'assistant'].includes(message.role));
const numeric = value => {
  const id = Number(value);
  if (!Number.isSafeInteger(id) || id < 1 || String(id) !== String(value)) throw Error('会话历史位置无效');
  return id;
};

/** A disposable read cache, never another persisted transcript or index. */
export function createDurableHistory(root, storage, cache = {}) {
  if (cache.conversationId !== root.id) { for (const key of Object.keys(cache)) delete cache[key]; cache.conversationId = root.id; }
  let tail = [], high = 0;
  const anchorsById = cache.anchors ??= new Map();
  const sent = new Map();
  async function loadTurns(requestId) {
    if (!cache.turns) {
      cache.turnsLoading ??= (async () => {
        const turns = []; let conversationId = root.id, maximum = Infinity;
        while (conversationId) {
          let cursor;
          do {
            const page = await storage.scanSubmissions({ conversationId }, 200, cursor, context);
            turns.push(...page.items.filter(item => item.type === 'input' && item.entry && item.entry <= maximum)
              .map(item => ({ ...item, answer: item.answer <= maximum ? item.answer : undefined }))); cursor = page.next;
          } while (cursor);
          const parent = (await storage.conversation(conversationId, context))?.parent;
          conversationId = parent?.conversationId; maximum = Math.min(maximum, parent?.at ?? Infinity);
        }
        return turns.sort((a, b) => a.entry - b.entry);
      })();
      try { cache.turns = await cache.turnsLoading; } finally { cache.turnsLoading = undefined; }
    }
    if (requestId) {
      const latest = await findSubmission(storage, root.id, requestId, context);
      if (latest?.entry) {
        let lo = 0, hi = cache.turns.length;
        while (lo < hi) { const mid = (lo + hi) >>> 1; if (cache.turns[mid].entry < latest.entry) lo = mid + 1; else hi = mid; }
        if (cache.turns[lo]?.entry === latest.entry) cache.turns[lo] = latest;
        else cache.turns.splice(lo, 0, latest);
      }
    }
  }
  function sideMessages(entries) {
    return boundedSideChatPassages(entries.slice(-SIDE_CONTEXT_ENTRIES).flatMap(entry => (entry.model ?? []).map(sideChatPassage).filter(Boolean)));
  }
  function project(entries, live) {
    const messages = projectEntries(entries), turns = cache.turns;
    for (const message of messages) {
      const id = Number(message.piEntryId);
      let lo = 0, hi = turns.length;
      while (lo < hi) { const mid = (lo + hi) >>> 1; if (turns[mid].entry <= id) lo = mid + 1; else hi = mid; }
      const turn = turns[lo - 1];
      message.runId = publicRequestId(turn?.requestId) || 'durable-run-' + (turn?.entry ?? id);
      for (const block of message.content ?? []) {
        const slot = live?.tools?.find(tool => tool.callId === block.toolCallId);
        if (block.type === 'toolCall' && slot && slot.status !== 'done') {
          block.status = 'running'; if (slot.output) block.output = slot.output.slice(-16000);
        }
      }
    }
    return messages;
  }
  async function end() { return (await root.entries({}, 1, undefined, context)).items[0]?.id ?? 0; }
  async function backward(max) {
    const entries = []; let cursor, count = 0, bytes = 0;
    do {
      const page = await root.entries({ maxEntryId: max }, 10, cursor, context);
      for (const entry of page.items) {
        entries.push(entry); bytes += JSON.stringify(entry.model ?? []).length; if (visible(entry)) count++;
        // A visible entry starts its tool round. Its newer result entries are already in this page.
        if (visible(entry) && (count >= HISTORY_PAGE_SIZE || bytes >= 1024 * 1024)) return entries.reverse();
      }
      cursor = page.next;
    } while (cursor);
    return entries.reverse();
  }
  async function forward(min, max) {
    const entries = []; let count = 0, bytes = 0, span = 512;
    // Pi scans newest first. Bounded ID ranges allow forward paging without walking the newer transcript.
    for (let from = min; from <= max;) {
      const to = Math.min(max, from + span - 1), chunk = []; let cursor;
      do { const page = await root.entries({ minEntryId: from, maxEntryId: to }, 10, cursor, context); chunk.push(...page.items); cursor = page.next; } while (cursor);
      for (const entry of chunk.reverse()) {
        if (visible(entry)) { if (count >= HISTORY_PAGE_SIZE || (count && bytes >= 1024 * 1024)) return entries; count++; }
        entries.push(entry); bytes += JSON.stringify(entry.model ?? []).length;
      }
      from = to + 1; span = chunk.length ? 512 : Math.min(span * 2, Number.MAX_SAFE_INTEGER);
    }
    return entries;
  }
  async function describe(entries, latest, messages) {
    const first = entries[0]?.id, last = entries.at(-1)?.id;
    const before = first > 1 && (await root.entries({ maxEntryId: first - 1 }, 1, undefined, context)).items.length ? String(first) : undefined;
    const after = last && last < latest ? String(last) : undefined;
    return { before, after, revision: String(latest), total: before || after ? undefined : messages.length };
  }
  async function page({ direction = 'latest', cursor, entryId, requestId, live } = {}) {
    await loadTurns(requestId); const latest = await end();
    let entries;
    if (direction === 'before') entries = await backward(numeric(cursor) - 1);
    else if (direction === 'after' || direction === 'around') entries = await forward(numeric(direction === 'around' ? entryId : cursor) + (direction === 'after' ? 1 : 0), latest);
    else entries = latest ? await backward(latest) : [];
    const messages = project(entries, live);
    return { messages, history: await describe(entries, latest, messages), ...(direction === 'latest' ? { sideMessages: sideMessages(entries) } : {}) };
  }
  async function delta(requestId, live) {
    await loadTurns(requestId); const latest = await end();
    if (!high) tail = latest ? await backward(latest) : [];
    else if (latest > high) {
      const added = []; let cursor;
      do { const page = await root.entries({ minEntryId: high + 1, maxEntryId: latest }, 10, cursor, context); added.push(...page.items); cursor = page.next; } while (cursor);
      tail.push(...added.reverse());
    }
    high = latest;
    // Send every new entry even when one checkpoint advances beyond the retained tail.
    const all = project(tail, live), messages = [];
    let count = 0, first = 0, bytes = 0;
    for (let i = tail.length - 1; i >= 0; i--) {
      bytes += JSON.stringify(tail[i].model ?? []).length;
      if (visible(tail[i]) && (++count >= HISTORY_PAGE_SIZE || bytes >= 1024 * 1024)) { first = i; break; }
    }
    tail = tail.slice(first);
    for (const message of all) { const json = JSON.stringify(message); if (sent.get(message.id) !== json) { messages.push(message); sent.set(message.id, json); } }
    const entries = new Set(tail.map(entry => String(entry.id))), retained = all.filter(message => entries.has(message.piEntryId));
    const ids = new Set(retained.map(message => message.id));
    for (const id of sent.keys()) if (!ids.has(id)) sent.delete(id);
    return { messages, history: await describe(tail, latest, retained), sideMessages: sideMessages(tail) };
  }
  async function navigation(requestId, offset = 0, revision) {
    if (!Number.isSafeInteger(offset) || offset < 0) throw Error('会话导航位置无效');
    await loadTurns(requestId);
    const latest = revision === undefined ? await end() : numeric(revision);
    const anchors = [], ids = cache.turns.flatMap(turn => [...(isRecoveryRequest(turn.requestId) ? [] : [turn.entry]), turn.answer].filter(id => id && id <= latest));
    for (const id of ids.slice(offset, offset + 400)) {
      if (!anchorsById.has(id)) {
        const stored = await storage.entry(root.id, id, context);
        const message = stored?.entry.model?.find(item => item.role === 'user' || item.role === 'assistant'); if (!message) throw Error('会话导航记录缺失');
        const text = plain(message.content).slice(0, 512);
        anchorsById.set(id, { piEntryId: String(id), role: message.role, text, preview: text, createdAt: new Date(message.timestamp ?? 0).toISOString() });
      }
      anchors.push({ ...anchorsById.get(id), messageIndex: offset + anchors.length });
    }
    return { revision: String(latest), total: ids.length, anchors, nextOffset: offset + anchors.length, hasMore: offset + anchors.length < ids.length };
  }
  async function detail({detailRef,field='output',offset=0,limit=16000}) {
    const match=typeof detailRef==='string'&&/^durable-([1-9]\d*)-([0-9]+):([0-9]+)$/.exec(detailRef);
    if(!match||field!=='output')throw Error('图片内容标识无效');
    const id=numeric(match[1]),modelIndex=Number(match[2]),index=Number(match[3]);
    if(!Number.isSafeInteger(modelIndex)||!Number.isSafeInteger(index)||index>=1024)throw Error('图片内容标识无效');
    const entry=(await root.entries({minEntryId:id,maxEntryId:id},1,undefined,context)).items.find(entry=>entry.id===id);
    const block=entry?.model?.[modelIndex]?.content?.[index];
    if(block?.type!=='image'||!/^image\/(png|jpeg|gif|webp)$/.test(block.mimeType??'')||typeof block.data!=='string'||block.data.length>28*1024*1024)
      throw Error('当前会话中没有这张图片');
    if(!Number.isSafeInteger(offset)||offset<0||offset>block.data.length||!Number.isInteger(limit)||limit<1||limit>32000)throw Error('图片读取位置无效');
    const nextOffset=Math.min(block.data.length,offset+limit);
    return {detailRef,field,text:block.data.slice(offset,nextOffset),mimeType:block.mimeType,nextOffset,hasMore:nextOffset<block.data.length};
  }
  return { page, delta, navigation, detail, track: loadTurns, async latestSubmission() { await loadTurns(); const last = cache.turns.at(-1); return last ? storage.submission(last.id, context) : undefined; } };
}
