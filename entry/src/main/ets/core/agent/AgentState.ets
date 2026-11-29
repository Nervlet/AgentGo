import { validModelChoice } from './AgentModelChoice';
import { localized } from '../../shared/i18n/Localization';
import { AgentEvent, AgentSnapshot, AgentMessage, AgentContentBlock, AgentMessageStatus, AgentQueuedMessage, AgentUsage, AgentActivity, AgentImageInput, AgentToolDiff, AgentResource, AgentHistory, AgentNavigation, AgentNavigationEntry } from './AgentProtocol';
import { AgentTurnChanges, AgentFileChange } from './AgentProtocol';
import { validAgentWorkspace, copyAgentWorkspace } from './AgentWorkspace';

export function validAgentTurnChanges(value: AgentTurnChanges | undefined): boolean {
  return value === undefined || (!!value && typeof value.turnId === 'string' && /^[A-Za-z0-9_-]{1,100}$/.test(value.turnId) &&
    typeof value.root === 'string' && ['running', 'completed', 'unavailable'].includes(value.state) && Number.isSafeInteger(value.fileCount) && value.fileCount >= 0 &&
    Array.isArray(value.files) && value.files.length <= value.fileCount &&
    value.files.every((file: AgentFileChange): boolean => !!file && typeof file.path === 'string' && !!file.path &&
      typeof file.previousPath === 'string' && typeof file.status === 'string' && Number.isSafeInteger(file.added) && file.added >= 0 &&
      Number.isSafeInteger(file.removed) && file.removed >= 0 && typeof file.binary === 'boolean') &&
    (value.patch === undefined || typeof value.patch === 'string') && (value.path === undefined || typeof value.path === 'string') &&
    (value.error === undefined || typeof value.error === 'string') && (value.truncated === undefined || typeof value.truncated === 'boolean'));
}

export function validAgentImages(images: AgentImageInput[] | undefined): boolean {
  return images === undefined || (Array.isArray(images) && images.length <= 10 && images.every((image: AgentImageInput): boolean =>
    !!image && typeof image.path === 'string' && image.path.startsWith('/') && image.path.length <= 4096 &&
    !/[\x00-\x1f]/.test(image.path) && ['image/png', 'image/jpeg', 'image/gif', 'image/webp'].includes(image.mimeType)));
}
export function copyAgentImages(images: AgentImageInput[] | undefined): AgentImageInput[] | undefined {
  return images?.map((image: AgentImageInput): AgentImageInput => ({ path: image.path, mimeType: image.mimeType }));
}
export function validAgentToolDiff(diff: AgentToolDiff | undefined): boolean {
  return diff === undefined || (!!diff && typeof diff.path === 'string' && !!diff.path && diff.path.length <= 4096 &&
    !/[\x00-\x1f]/.test(diff.path) && typeof diff.patch === 'string' && diff.patch.length <= 65536 &&
    Number.isSafeInteger(diff.added) && diff.added >= 0 && Number.isSafeInteger(diff.removed) && diff.removed >= 0 &&
    typeof diff.truncated === 'boolean');
}
export function copyAgentToolDiff(diff: AgentToolDiff | undefined): AgentToolDiff | undefined {
  return diff ? { path: diff.path, patch: diff.patch, added: diff.added, removed: diff.removed, truncated: diff.truncated } : undefined;
}

export function validAgentHistory(history: AgentHistory | undefined, requireTotal: boolean = true): boolean {
  return history === undefined || (!!history && ((!requireTotal && history.total === undefined) || (Number.isSafeInteger(history.total) && (history.total ?? -1) >= 0)) &&
    (history.revision === undefined || (typeof history.revision === 'string' && /^[A-Za-z0-9_-]{1,100}$/.test(history.revision))) &&
    [history.before, history.after].every((cursor: string | undefined): boolean =>
      cursor === undefined || (typeof cursor === 'string' && /^[A-Za-z0-9_-]{1,100}$/.test(cursor))));
}

export function validAgentNavigation(page: AgentNavigation | undefined, offset: number): boolean {
  return !!page && typeof page.revision === 'string' && /^[A-Za-z0-9_-]{1,100}$/.test(page.revision) &&
    Number.isSafeInteger(page.total) && page.total >= 0 && Array.isArray(page.anchors) && page.anchors.length <= 1000 &&
    Number.isSafeInteger(page.nextOffset) && page.nextOffset === offset + page.anchors.length && page.nextOffset <= page.total &&
    typeof page.hasMore === 'boolean' && page.hasMore === (page.nextOffset < page.total) && (!page.hasMore || page.anchors.length > 0) &&
    page.anchors.every((entry: AgentNavigationEntry): boolean => !!entry &&
      typeof entry.piEntryId === 'string' && /^[A-Za-z0-9_-]{1,100}$/.test(entry.piEntryId) &&
      Number.isSafeInteger(entry.messageIndex) && entry.messageIndex >= 0 && ['user', 'assistant'].includes(entry.role) &&
      typeof entry.text === 'string' && entry.text.length <= 512 && typeof entry.preview === 'string' && entry.preview.length <= 512 &&
      typeof entry.createdAt === 'string' && entry.createdAt.length <= 100);
}

export function validAgentContent(content: AgentContentBlock[] | undefined): boolean {
  if (content === undefined) return true;
  if (!Array.isArray(content) || content.length > 1024) return false;
  const tools = new Set<string>();
  return content.every((block: AgentContentBlock): boolean => {
    if (!block || typeof block !== 'object' || Array.isArray(block) ||
      !['text', 'thinking', 'toolCall', 'image'].includes(block.type) ||
      (block.text !== undefined && typeof block.text !== 'string') ||
      (block.input !== undefined && typeof block.input !== 'string') ||
      (block.output !== undefined && typeof block.output !== 'string') ||
      (block.toolCallId !== undefined && typeof block.toolCallId !== 'string') ||
      (block.toolName !== undefined && typeof block.toolName !== 'string') ||
      (block.mimeType !== undefined && typeof block.mimeType !== 'string') ||
      (block.data !== undefined && typeof block.data !== 'string') ||
      (block.detailRef !== undefined && (typeof block.detailRef !== 'string' || !/^[A-Za-z0-9_-]{1,100}:(all|[0-9]+)$/.test(block.detailRef))) ||
      (block.startedAt !== undefined && (typeof block.startedAt !== 'string' || block.startedAt.length > 40)) ||
      (block.artifactMode !== undefined && (block.type !== 'image' || !['result', 'action'].includes(block.artifactMode) ||
        !block.detailRef || block.detailRef.endsWith(':all') || !!block.data || !!block.toolCallId || !block.text?.trim() ||
        block.text.length > 160 || /[\u0000-\u001f\u007f\u2028\u2029]/.test(block.text))) ||
      !validAgentToolDiff(block.diff) || (block.diff !== undefined && block.type !== 'toolCall') ||
      (block.status !== undefined && !['running', 'completed', 'failed', 'interrupted'].includes(block.status))) return false;
    if (block.type === 'text' || block.type === 'thinking') return typeof block.text === 'string';
    if (block.type === 'image') return /^image\/(png|jpeg|gif|webp)$/.test(block.mimeType ?? '') &&
      (!!block.data || !!block.detailRef);
    if (typeof block.toolCallId !== 'string' || !block.toolCallId || tools.has(block.toolCallId)) return false;
    tools.add(block.toolCallId); return true;
  });
}

export function validAgentMessageStatus(status: AgentMessageStatus | undefined): boolean {
  return status === undefined || ['streaming', 'completed', 'failed', 'interrupted'].includes(status);
}

export function validAgentMessage(message: AgentMessage): boolean {
  return !!message && typeof message.id === 'string' && !!message.id && typeof message.text === 'string' &&
    typeof message.runId === 'string' && !!message.runId && (message.role === 'user' || message.role === 'assistant') &&
    typeof message.createdAt === 'string' && validAgentTurnChanges(message.turnChanges) && validAgentImages(message.images) && validAgentContent(message.content) && validAgentMessageStatus(message.status) &&
    (message.role !== 'assistant' || (Array.isArray(message.content) && message.status !== undefined)) &&
    (message.error === undefined || typeof message.error === 'string') &&
    (message.piEntryId === undefined || (typeof message.piEntryId === 'string' && !!message.piEntryId && message.piEntryId.length <= 160));
}


function nonNegative(value: number | undefined): boolean { return typeof value === 'number' && Number.isFinite(value) && value >= 0; }
export function validAgentQueue(queue: AgentQueuedMessage[] | undefined): boolean {
  if (queue === undefined) return true;
  if (!Array.isArray(queue) || queue.length > 1024) return false;
  const ids = new Set<string>();
  return queue.every((entry: AgentQueuedMessage): boolean => {
    if (!entry || typeof entry.requestId !== 'string' || !entry.requestId || entry.requestId.length > 160 ||
      ids.has(entry.requestId) || typeof entry.runId !== 'string' || !entry.runId || entry.runId.length > 160 ||
      !validAgentImages(entry.images) || !['steer', 'followUp'].includes(entry.mode) || typeof entry.prompt !== 'string' || !entry.prompt.trim() || entry.prompt.length > 128000 ||
      !['queued', 'delivered', 'cancelled', 'failed', 'interrupted'].includes(entry.status) ||
      (entry.messageId !== undefined && (typeof entry.messageId !== 'string' || !entry.messageId || entry.messageId.length > 200)) ||
      (entry.error !== undefined && (typeof entry.error !== 'string' || entry.error.length > 16000))) return false;
    ids.add(entry.requestId); return true;
  });
}
export function validAgentUsage(usage: AgentUsage | undefined): boolean {
  if (usage === undefined) return true;
  if (!usage || !usage.tokens || !nonNegative(usage.cost) ||
    ![usage.tokens.input, usage.tokens.output, usage.tokens.cacheRead, usage.tokens.cacheWrite, usage.tokens.total]
      .every((value: number): boolean => nonNegative(value))) return false;
  const context = usage.contextUsage;
  return context === undefined || (!!context && nonNegative(context.contextWindow) && context.contextWindow > 0 &&
    (context.tokens === null || nonNegative(context.tokens)) && (context.percent === null || nonNegative(context.percent)));
}
export function validAgentActivity(activity: AgentActivity | undefined): boolean {
  return activity === undefined || (!!activity && ['idle', 'compacting', 'retrying'].includes(activity.type) &&
    [activity.attempt, activity.maxAttempts, activity.delayMs, activity.tokensBefore, activity.tokensAfter]
      .every((value: number | undefined): boolean => value === undefined || nonNegative(value)) &&
    (activity.message === undefined || (typeof activity.message === 'string' && activity.message.length <= 16000)) &&
    (activity.summary === undefined || (typeof activity.summary === 'string' && activity.summary.length <= 128000)));
}
export function copyAgentQueue(queue: AgentQueuedMessage[] | undefined): AgentQueuedMessage[] {
  return (queue ?? []).map((entry: AgentQueuedMessage): AgentQueuedMessage => ({ requestId: entry.requestId,
    runId: entry.runId, mode: entry.mode, prompt: entry.prompt, status: entry.status, messageId: entry.messageId, error: entry.error, images: copyAgentImages(entry.images) }));
}

export function copyAgentContent(content: AgentContentBlock[] | undefined): AgentContentBlock[] | undefined {
  return content?.map((block: AgentContentBlock): AgentContentBlock => {
    return { type: block.type, detailRef: block.detailRef, text: block.text, toolCallId: block.toolCallId, toolName: block.toolName,
      input: block.input, output: block.output, status: block.status, mimeType: block.mimeType, data: block.data,
      startedAt: block.startedAt, artifactMode: block.artifactMode, diff: copyAgentToolDiff(block.diff) };
  });
}

function visibleMessage(message: AgentMessage): boolean {
  return !!message.text.trim() || !!message.error || !!message.content?.some((block: AgentContentBlock): boolean =>
    block.type === 'toolCall' || (block.type === 'image' && !!(block.data || block.detailRef)) || !!block.text?.trim());
}

function textContent(content: AgentContentBlock[]): string {
  return content.filter((block: AgentContentBlock) => block.type === 'text').map((block: AgentContentBlock) => block.text ?? '').join('\n');
}

function toolBlock(messages: AgentMessage[], runId: string, id: string): AgentContentBlock | undefined {
  for (let index = 0; index < messages.length; index += 1) {
    const message = messages[index];
    if (message.runId !== runId) continue;
    const block = message.content?.find((item: AgentContentBlock) => item.type === 'toolCall' && item.toolCallId === id);
    if (block) return block;
  }
  return undefined;
}

function completedContent(messages: AgentMessage[], message: AgentMessage, content: AgentContentBlock[]): AgentContentBlock[] {
  const copied = copyAgentContent(content) ?? [];
  copied.forEach((block: AgentContentBlock): void => {
    if (block.type !== 'toolCall') return;
    const previous = toolBlock(messages, message.runId, block.toolCallId ?? '');
    block.input = inputPreview(block.input ?? previous?.input);
    if (previous) {
      block.output = previous.output ?? block.output;
      block.diff = copyAgentToolDiff(previous.diff ?? block.diff);
      block.input = block.input ?? previous.input;
      block.startedAt = block.startedAt ?? previous.startedAt;
      if (previous.status && previous.status !== 'running') block.status = previous.status;
      else block.status = block.status ?? previous.status ?? 'running';
    } else block.status = block.status ?? 'running';
  });
  const toolIds = copied.filter((block: AgentContentBlock) => block.type === 'toolCall').map((block: AgentContentBlock) => block.toolCallId);
  message.content?.forEach((block: AgentContentBlock): void => {
    if (block.type === 'toolCall' && !toolIds.includes(block.toolCallId)) copied.push(block);
  });
  messages.filter((item: AgentMessage) => item.runId === message.runId).forEach((item: AgentMessage): void => {
    item.content?.forEach((block: AgentContentBlock): void => {
      if (block.type === 'image' && toolIds.includes(block.toolCallId) && !copied.some((value: AgentContentBlock): boolean =>
        value.type === 'image' && value.toolCallId === block.toolCallId && value.detailRef === block.detailRef)) copied.push(block);
    });
  });
  copied.splice(1024);
  return copied;
}

function inputPreview(input: Object | undefined): string {
  const value = typeof input === 'string' ? input : JSON.stringify(input ?? {});
  return value.length > 8000 ? value.slice(0, 8000) + '\n…' : value;
}

function settleRun(messages: AgentMessage[], runId: string, status: AgentMessageStatus, error?: string): void {
  messages.forEach((message: AgentMessage): void => {
    if (message.role !== 'assistant' || message.runId !== runId) return;
    if (!message.status || message.status === 'streaming') {
      message.status = status;
      if (error) message.error = error;
    }
    message.content?.forEach((block: AgentContentBlock): void => {
      if (block.type === 'toolCall' && (!block.status || block.status === 'running'))
        block.status = status === 'failed' ? 'failed' : 'interrupted';
    });
  });
  for (let index = messages.length - 1; index >= 0; index -= 1) {
    if (messages[index].role === 'assistant' && !visibleMessage(messages[index])) messages.splice(index, 1);
  }
}

function snapshotHistory(snapshot: AgentSnapshot, messages: AgentMessage[], history: AgentHistory | undefined): AgentSnapshot {
  return { sessionId: snapshot.sessionId, cwd: snapshot.cwd, projectId: snapshot.projectId, title: snapshot.title,
    titleRevision: snapshot.titleRevision, status: snapshot.status, activeRunId: snapshot.activeRunId,
    latestSeq: snapshot.latestSeq, updatedAt: snapshot.updatedAt, lastError: snapshot.lastError,
    queue: snapshot.queue, usage: snapshot.usage, activity: snapshot.activity, workspace: snapshot.workspace,
    model: snapshot.model, modelRevision: snapshot.modelRevision, activeModel: snapshot.activeModel, messages, history };
}

/** Merge adjacent pages and native checkpoints without replacing already displayed history. */
export function mergeAgentHistory(previous: AgentSnapshot, incoming: AgentSnapshot,
  direction: 'before' | 'after' | 'latest' | 'around' | 'refresh'): AgentSnapshot {
  if (previous.sessionId !== incoming.sessionId || previous.cwd !== incoming.cwd || incoming.latestSeq < previous.latestSeq ||
    (previous.history?.total !== undefined && incoming.history?.total !== undefined && incoming.history.total < previous.history.total) ||
    (previous.messages.length === 0 && (direction === 'refresh' || direction === 'latest')))
    return incoming;
  const byId = new Map<string, number>();
  const byEntry = new Map<string, number>();
  previous.messages.forEach((message: AgentMessage, index: number): void => {
    byId.set(message.id, index); if (message.piEntryId) byEntry.set(message.piEntryId, index);
  });
  let firstOverlap = previous.messages.length;
  const updates = new Map<string, AgentMessage>();
  const page = incoming.messages.map((message: AgentMessage): AgentMessage => {
    const savedIndex = byId.get(message.id) ?? (message.piEntryId ? byEntry.get(message.piEntryId) : undefined);
    if (savedIndex === undefined) return message;
    const saved = previous.messages[savedIndex];
    if (saved.role !== message.role || saved.runId !== message.runId ||
      (saved.piEntryId && message.piEntryId && saved.piEntryId !== message.piEntryId))
      throw new Error(localized($r('app.string.agent_conflicting_remote_history_message_ids_sync_again_249')));
    firstOverlap = Math.min(firstOverlap, savedIndex);
    // Native Pi IDs replace transport IDs at checkpoints. Keep the UI row ID and disclosure anchors stable.
    const updated: AgentMessage = { id: saved.id, role: message.role, text: message.text, runId: message.runId,
      createdAt: message.createdAt, content: message.content, status: message.status, error: message.error,
      piEntryId: message.piEntryId ?? saved.piEntryId, images: message.images ?? saved.images, turnChanges: message.turnChanges };
    updates.set(saved.id, updated); return updated;
  });
  // A distant jump is a new contiguous window. Never imply that the skipped messages were loaded.
  if (direction === 'around') return snapshotHistory(incoming, page, incoming.history);
  const overlaps = firstOverlap < previous.messages.length;
  if (direction === 'refresh' && (previous.history?.after || (!overlaps && previous.messages.length > 0))) {
    const last = previous.messages.slice().reverse().find((message: AgentMessage): boolean => !!message.piEntryId);
    if (previous.history?.after || last) return snapshotHistory(incoming, previous.messages,
      { before: previous.history?.before, after: previous.history?.after ?? last?.piEntryId,
        total: incoming.history?.total ?? previous.history?.total, revision: incoming.history?.revision });
    return incoming;
  }
  if (direction === 'latest' && (!overlaps || previous.history?.after)) return incoming;
  const retained = previous.messages.map((message: AgentMessage): AgentMessage => updates.get(message.id) ?? message);
  let candidates: AgentMessage[];
  if (direction === 'before') candidates = page.concat(retained);
  else if (direction === 'after') candidates = retained.concat(page);
  else {
    // Weave around shared anchors, rather than putting every unmatched old row after the
    // entire new page. A delayed stream/context must stay before its next known question.
    const positions = new Map<string, number>();
    const nativeRuns = new Set<string>();
    page.forEach((message: AgentMessage, index: number): void => {
      positions.set(message.id, index);
      if (message.piEntryId && message.role === 'assistant') nativeRuns.add(message.runId);
    });
    candidates = [];
    let cursor = 0;
    retained.forEach((message: AgentMessage, index: number): void => {
      const position = positions.get(message.id);
      if (position !== undefined) {
        while (cursor <= position) candidates.push(page[cursor++]);
      } else {
        // Native history supersedes stale, unanchored previews of inactive runs in this
        // refreshed range. Keep active streams, earlier loaded pages and genuine failures.
        const superseded = index >= firstOverlap && !message.piEntryId && message.role === 'assistant' &&
          message.runId !== incoming.activeRunId && nativeRuns.has(message.runId) && !message.error &&
          (message.status === 'streaming' || message.status === 'completed');
        if (!superseded) candidates.push(message);
      }
    });
    candidates.push(...page.slice(cursor));
  }
  const ids = new Set<string>();
  const entries = new Set<string>();
  const messages = candidates.filter((message: AgentMessage): boolean => {
    if (ids.has(message.id) || (message.piEntryId && entries.has(message.piEntryId))) return false;
    ids.add(message.id); if (message.piEntryId) entries.add(message.piEntryId); return true;
  });
  const history: AgentHistory = { before: direction === 'before' || !previous.history ? incoming.history?.before : previous.history.before,
    after: direction === 'before' ? previous.history?.after : incoming.history?.after,
    total: incoming.history?.total ?? previous.history?.total, revision: incoming.history?.revision };
  return snapshotHistory(incoming, messages, history);
}

export function applyAgentEvent(previous: AgentSnapshot, event: AgentEvent): AgentSnapshot {
  if (event.sessionId !== previous.sessionId || event.seq <= previous.latestSeq) return previous;
  if (!Number.isSafeInteger(event.seq) || event.seq !== previous.latestSeq + 1) throw new Error(localized($r('app.string.agent_a_gap_was_detected_in_remote_events_sync_again_250')));
  if (!event.data || typeof event.data !== 'object' || Array.isArray(event.data)) throw new Error(localized($r('app.string.agent_invalid_remote_event_content_sync_again_251')));
  const runEvent = event.type.startsWith('run.') || (event.type.startsWith('message.') && event.type !== 'message.context') ||
    event.type.startsWith('tool.') || event.type === 'artifact.presented';
  if (runEvent && (typeof event.runId !== 'string' || !event.runId ||
    ((event.type === 'run.started' || event.type === 'run.resumed') ? previous.activeRunId !== null : previous.activeRunId !== event.runId))) {
    throw new Error(localized($r('app.string.agent_remote_run_ids_do_not_match_sync_again_252')));
  }
  const messages = event.type.startsWith('session.') ? previous.messages : previous.messages.map((message: AgentMessage): AgentMessage => {
    // Loaded historical runs are immutable. Do not recopy all their content on every live token.
    if (message.runId !== event.runId && !(event.type === 'message.context' && message.id === event.data.messageId)) return message;
    return { id: message.id, role: message.role, text: message.text, runId: message.runId, createdAt: message.createdAt,
      content: copyAgentContent(message.content), status: message.status, error: message.error, piEntryId: message.piEntryId, images: copyAgentImages(message.images), turnChanges: message.turnChanges };
  });
  const next: AgentSnapshot = { sessionId: previous.sessionId, cwd: previous.cwd, projectId: previous.projectId,
    title: previous.title, titleRevision: previous.titleRevision, status: previous.status, activeRunId: previous.activeRunId,
    latestSeq: event.seq, updatedAt: event.time, messages, history: previous.history, lastError: previous.lastError,
    queue: previous.queue, usage: previous.usage, activity: previous.activity, workspace: previous.workspace,
    model: previous.model, modelRevision: previous.modelRevision, activeModel: previous.activeModel };
  if (previous.history?.after && (event.type.startsWith('message.') || event.type.startsWith('tool.') || event.type === 'artifact.presented')) {
    next.messages = previous.messages; return next;
  }
  const data = event.data;
  if (event.type === 'session.model') {
    if (!data.model || !validModelChoice(data.model) || !Number.isSafeInteger(data.modelRevision) || data.modelRevision! < 0)
      throw new Error(localized($r('app.string.agent_invalid_shared_model')));
    next.model = data.model; next.modelRevision = data.modelRevision;
  } else if (event.type === 'session.title') {
    if (typeof data.title !== 'string' || !data.title.trim() || data.title.length > 80 || !Number.isSafeInteger(data.titleRevision) || data.titleRevision! < 0) throw new Error(localized($r('app.string.agent_invalid_remote_title_253')));
    next.title = data.title; next.titleRevision = data.titleRevision;
  } else if (event.type === 'session.workspace') {
    if ((!data.workspace && (data.workspaceMode !== 'current' || !data.cwd)) || !validAgentWorkspace(data.workspace) ||
      (data.cwd !== undefined && (typeof data.cwd !== 'string' || !data.cwd.startsWith('/')))) throw new Error(localized($r('app.string.agent_invalid_remote_workspace_data_254')));
    next.workspace = copyAgentWorkspace(data.workspace); if (data.cwd) next.cwd = data.cwd;
  } else if (event.type === 'run.resumed') {
    next.status = 'running'; next.activeRunId = event.runId; next.lastError = undefined;
  } else if (event.type === 'run.paused') {
    settleRun(messages, event.runId ?? '', 'interrupted'); next.status = 'interrupted'; next.activeRunId = null; next.lastError = undefined;
  } else if (event.type === 'run.started') {
    if (!validAgentImages(data.images) || (data.operation !== 'compact' && typeof data.prompt !== 'string')) throw new Error(localized($r('app.string.agent_invalid_remote_task_content_sync_again_255')));
    if (data.replaceEntryId) { const index = messages.findIndex((message: AgentMessage) => message.piEntryId === data.replaceEntryId); if (index >= 0) messages.splice(index); }
    next.status = 'running'; next.activeRunId = event.runId; next.lastError = undefined;
    if (data.model && validModelChoice(data.model)) {
      next.activeModel = data.model;
      if (!next.model) { next.model = data.model; next.modelRevision = (next.modelRevision ?? 0) + 1; }
    }
    const id = 'user-' + event.runId;
    if (!previous.history?.after && !data.operation && !messages.some((item: AgentMessage) => item.id === id))
      messages.push({ id, role: 'user', text: data.prompt ?? '', runId: event.runId ?? '', createdAt: event.time, images: copyAgentImages(data.images) });
  } else if (event.type === 'session.history') {
    if (!Array.isArray(data.messages) || !data.messages.every((message: AgentMessage) => validAgentMessage(message)) || !data.history || !validAgentHistory(data.history) ||
      new Set<string>(data.messages.map((message: AgentMessage) => message.id)).size !== data.messages.length)
      throw new Error(localized($r('app.string.agent_invalid_remote_history_page_sync_again_256')));
    return mergeAgentHistory(previous, snapshotHistory(next, data.messages, data.history), 'refresh');
  } else if (event.type === 'session.queue') {
    if (!data.queue || !validAgentQueue(data.queue)) throw new Error(localized($r('app.string.agent_invalid_remote_message_queue_sync_again_257')));
    next.queue = copyAgentQueue(data.queue);
  } else if (event.type === 'session.usage') {
    if (!data.usage || !validAgentUsage(data.usage)) throw new Error(localized($r('app.string.agent_invalid_remote_usage_data_sync_again_258')));
    next.usage = data.usage;
  } else if (event.type === 'session.activity') {
    if (!data.activity || !validAgentActivity(data.activity)) throw new Error(localized($r('app.string.agent_invalid_remote_task_state_sync_again_259')));
    next.activity = data.activity;
  } else if (event.type === 'message.user') {
    if (typeof data.messageId !== 'string' || !data.messageId || typeof data.text !== 'string' || !data.text.trim() || !validAgentImages(data.images))
      throw new Error(localized($r('app.string.agent_invalid_remote_follow_up_message_sync_again_260')));
    const previousMessage = messages.find((message: AgentMessage) => message.id === data.messageId);
    if (previousMessage) {
      if (previousMessage.role !== 'user' || previousMessage.runId !== event.runId || previousMessage.text !== data.text || JSON.stringify(previousMessage.images ?? []) !== JSON.stringify(data.images ?? []))
        throw new Error(localized($r('app.string.agent_conflicting_remote_follow_up_message_ids_sync_again_261')));
    } else messages.push({ id: data.messageId, role: 'user', text: data.text, runId: event.runId ?? '', createdAt: event.time, images: copyAgentImages(data.images) });
  } else if (event.type === 'message.context') {
    if (typeof data.messageId !== 'string' || typeof data.piEntryId !== 'string' || !data.piEntryId || data.piEntryId.length > 160)
      throw new Error(localized($r('app.string.agent_invalid_remote_context_id_sync_again_262')));
    const message = messages.find((item: AgentMessage) => item.id === data.messageId);
    if (!message || (message.piEntryId && message.piEntryId !== data.piEntryId))
      throw new Error(localized($r('app.string.agent_conflicting_remote_context_ids_sync_again_263')));
    message.piEntryId = data.piEntryId;
    // Pi can flush JSONL before its transport context event reaches the phone. Reconcile the native row once.
    const native = messages.find((item: AgentMessage): boolean => item !== message && item.piEntryId === data.piEntryId);
    if (native) {
      if (native.role !== message.role || native.runId !== message.runId) throw new Error(localized($r('app.string.agent_conflicting_remote_context_ids_sync_again_263')));
      const liveIndex = messages.indexOf(message);
      messages[messages.indexOf(native)] = message; messages.splice(liveIndex, 1);
    }
  } else if (event.type === 'artifact.presented') {
    if (!data.messageId || typeof data.messageId !== 'string' || typeof data.piEntryId !== 'string' || !/^[A-Za-z0-9_-]{1,100}$/.test(data.piEntryId) ||
      !validAgentContent(data.content) || data.content?.length !== 1 || !data.content[0].artifactMode)
      throw new Error(localized($r('app.string.agent_invalid_remote_message_content_sync_again_264')));
    if (!messages.some((message: AgentMessage) => message.id === data.messageId || message.piEntryId === data.piEntryId))
      messages.push({ id: data.messageId, piEntryId: data.piEntryId, text: '', role: 'assistant', runId: event.runId ?? '',
        content: copyAgentContent(data.content), status: 'completed', createdAt: event.time });
  } else if (event.type === 'message.delta' || event.type === 'message.completed') {
    if (typeof data.messageId !== 'string' || !data.messageId ||
      (event.type === 'message.delta' ? typeof data.delta !== 'string' : typeof data.text !== 'string') ||
      !validAgentContent(data.content) || !validAgentMessageStatus(data.status) ||
      (data.error !== undefined && typeof data.error !== 'string') ||
      (event.type === 'message.delta' ? (!Number.isInteger(data.contentIndex) || data.contentIndex! < 0 || data.contentIndex! >= 1024 ||
        (data.contentType !== 'text' && data.contentType !== 'thinking')) :
        (!Array.isArray(data.content) || !['completed', 'failed', 'interrupted'].includes(data.status ?? '')))) {
      throw new Error(localized($r('app.string.agent_invalid_remote_message_content_sync_again_264')));
    }
    if (event.type === 'message.delta' && !data.delta) return next;
    let message = messages.find((item: AgentMessage) => item.id === data.messageId);
    if (message && (message.runId !== event.runId || message.role !== 'assistant')) throw new Error(localized($r('app.string.agent_conflicting_remote_message_ids_sync_again_265')));
    if (!message) {
      message = { id: data.messageId, role: 'assistant', text: '', content: [], status: 'streaming', runId: event.runId ?? '', createdAt: event.time };
      messages.push(message);
    }
    if (event.type === 'message.delta') {
      message.status = 'streaming';
      const type = data.contentType!;
      const content = message.content!;
      const index = data.contentIndex!;
      while (content.length <= index) content.push({ type: 'text', text: '' });
      const previousBlock = content[index];
      if (previousBlock.type !== type && (previousBlock.type !== 'text' || !!previousBlock.text))
        throw new Error(localized($r('app.string.agent_conflicting_remote_message_block_ids_sync_again_266')));
      content[index] = { type, text: (previousBlock.text ?? '') + data.delta! };
      message.text = textContent(content);
    } else {
      message.content = completedContent(messages, message, data.content!);
      // A tool result may arrive before its assistant message is replayed. Adopt it once.
      const adopted: string[] = [];
      const adoptedRunId = message.runId;
      message.content.forEach((block: AgentContentBlock): void => {
        if (block.type !== 'toolCall') return;
        adopted.push('tool-' + adoptedRunId + '-' + block.toolCallId);
      });
      for (let index = messages.length - 1; index >= 0; index -= 1) {
        if (messages[index] !== message && messages[index].runId === message.runId && adopted.includes(messages[index].id))
          messages.splice(index, 1);
      }
      message.text = textContent(message.content);
      message.status = data.status;
      message.error = data.error;
      if (!visibleMessage(message)) messages.splice(messages.indexOf(message), 1);
    }
  } else if (event.type === 'tool.started' || event.type === 'tool.output' || event.type === 'tool.completed') {
    if (typeof data.toolCallId !== 'string' || !data.toolCallId || (data.toolName !== undefined && typeof data.toolName !== 'string') ||
      (data.text !== undefined && typeof data.text !== 'string') || !validAgentToolDiff(data.diff) || (data.isError !== undefined && typeof data.isError !== 'boolean') ||
      !validAgentContent(data.content) || (data.content !== undefined && (event.type !== 'tool.completed' ||
      data.content.some((item: AgentContentBlock): boolean => item.type !== 'image' || !!item.artifactMode || item.toolCallId !== data.toolCallId))))
      throw new Error(localized($r('app.string.agent_invalid_remote_tool_content_sync_again_267')));
    let block = toolBlock(messages, event.runId ?? '', data.toolCallId);
    if (!block) {
      block = { type: 'toolCall', toolCallId: data.toolCallId, toolName: data.toolName ?? '', status: 'running', startedAt: event.time };
      const id = 'tool-' + event.runId + '-' + data.toolCallId;
      if (messages.some((message: AgentMessage) => message.id === id)) throw new Error(localized($r('app.string.agent_conflicting_remote_tool_ids_sync_again_268')));
      messages.push({ id, role: 'assistant', text: '', runId: event.runId ?? '', createdAt: event.time,
        status: 'completed', content: [block] });
    }
    if (data.toolName) block.toolName = data.toolName;
    if (event.type === 'tool.started') { block.input = inputPreview(data.input); block.startedAt = block.startedAt ?? event.time; }
    else block.output = (data.text ?? '').slice(-16000);
    if (event.type === 'tool.completed') {
      block.status = data.isError ? 'failed' : 'completed';
      if (data.diff) block.diff = copyAgentToolDiff(data.diff);
      if (data.content) {
        const owner = messages.find((message: AgentMessage) => message.content?.includes(block!));
        if (owner) owner.content = (owner.content ?? []).filter((item: AgentContentBlock): boolean =>
          item.type !== 'image' || item.toolCallId !== data.toolCallId).concat(copyAgentContent(data.content) ?? []).slice(0, 1024);
      }
    }
    else if (!block.status) block.status = 'running';
  } else if (event.type === 'run.completed' || event.type === 'run.stopped') {
    settleRun(messages, event.runId ?? '', event.type === 'run.completed' ? 'completed' : 'interrupted');
    next.status = event.type === 'run.stopped' ? 'interrupted' : 'idle'; next.activeRunId = null;
  } else if (event.type === 'run.failed' || event.type === 'run.interrupted') {
    const status: AgentMessageStatus = event.type === 'run.failed' ? 'failed' : 'interrupted';
    settleRun(messages, event.runId ?? '', status, data.message ?? localized($r('app.string.agent_remote_execution_interrupted_269')));
    next.status = status; next.activeRunId = null;
    next.lastError = { code: data.code ?? 'REMOTE_ERROR', message: data.message ?? localized($r('app.string.agent_remote_execution_interrupted_269')) };
  } else if (event.type !== 'session.created') {
    throw new Error(localized($r('app.string.agent_remote_event_type_is_no_longer_supported_sync_again_270')));
  }
  if (!next.activeRunId) next.activeModel = undefined;
  return next;
}

export function validAgentResources(resources: AgentResource[] | undefined): boolean {
  if (!Array.isArray(resources) || resources.length > 256) return false;
  const ids = new Set<string>();
  return resources.every((resource: AgentResource): boolean => {
    if (!resource || typeof resource.id !== 'string' || !resource.id || resource.id.length > 256 || ids.has(resource.id) ||
      !['skill', 'prompt'].includes(resource.kind) || typeof resource.name !== 'string' || !resource.name || resource.name.length > 200 ||
      typeof resource.description !== 'string' || resource.description.length > 2000 || typeof resource.path !== 'string' ||
      !resource.path.startsWith('/') || resource.path.length > 4096 || /[\x00-\x1f]/.test(resource.path) ||
      typeof resource.command !== 'string' || !resource.command.startsWith('/') || resource.command.length > 256 ||
      /[\s\x00-\x1f]/.test(resource.command)) return false;
    ids.add(resource.id); return true;
  });
}
