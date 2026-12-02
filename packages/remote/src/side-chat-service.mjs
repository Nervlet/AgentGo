import { fork } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { workerEnvironment } from './environment.mjs';
import { normalizeModel, normalizeCredential } from './model.mjs';
import { fail, identifier } from './errors.mjs';
import { SIDE_CONTEXT_ENTRIES, sideChatPassage, sideChatRequest, SIDE_ANSWER_LIMIT } from './side-chat-context.mjs';

const worker = fileURLToPath(new URL('./session-title-worker.mjs', import.meta.url));

export function recentSideChatContext(history) {
  history.sync();
  return history.branch.slice(-SIDE_CONTEXT_ENTRIES).flatMap(ref => {
    if (ref.type !== 'message' || ref.length > 512 * 1024 || !['user', 'assistant', 'toolResult'].includes(ref.role)) return [];
    const item = sideChatPassage(history.read(ref).message);
    return item ? [item] : [];
  });
}

/** Socket-owned, bounded read-only requests. No worker lease or persisted records. */
export class SideChatService {
  constructor(store, { environment = () => ({}), timeoutMs = 35000, workerFactory } = {}) {
    this.store = store;
    this.environment = environment;
    this.timeoutMs = timeoutMs;
    this.jobs = new Map();
    this.workerFactory = workerFactory ?? (env => fork(worker, [], { stdio: ['ignore', 'ignore', 'ignore', 'ipc'], env, serialization: 'json' }));
  }
  async ask(params, owner) {
    const sessionId = identifier(params.sessionId);
    const requestId = identifier(params.requestId, 'Side chat request ID');
    const { history } = this.store.record(sessionId);
    if (this.jobs.has(sessionId) || this.jobs.size >= 3) fail('SIDE_CHAT_BUSY', 'A side question is already running or the side chat limit was reached.');
    let request;
    try { request = sideChatRequest(params.prompt, params.sideTurns); }
    catch { fail('INVALID_ARGUMENT', 'Invalid side question or conversation.'); }
    const model = normalizeModel(params.model), credential = normalizeCredential(model, params.credential);
    const context = recentSideChatContext(history);
    const child = this.workerFactory({ ...workerEnvironment(), ...this.environment(sessionId) });
    return new Promise(resolve => {
      let timer, done = false;
      const finish = answer => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        this.jobs.delete(sessionId);
        try { child.kill(); } catch {}
        resolve({ sideAnswer: typeof answer === 'string' && answer.trim() ? answer.trim().slice(0, SIDE_ANSWER_LIMIT) : null });
      };
      this.jobs.set(sessionId, { owner, requestId, finish });
      timer = setTimeout(() => finish(null), this.timeoutMs);
      child.on('message', value => finish(value?.sideAnswer));
      child.on('error', () => finish(null));
      child.on('exit', () => finish(null));
      try { child.send({ type: 'generate', purpose: 'side', context, request, model, credential }, error => { if (error) finish(null); }); }
      catch { finish(null); }
    });
  }
  cancel(params, owner) {
    const job = this.jobs.get(identifier(params.sessionId));
    const requestId = identifier(params.requestId, 'Side chat request ID');
    if (!job || job.owner !== owner || job.requestId !== requestId) return false;
    job.finish(null);
    return true;
  }
  cancelSession(sessionId) { this.jobs.get(sessionId)?.finish(null); }
  closeOwner(owner) { for (const job of this.jobs.values()) if (job.owner === owner) job.finish(null); }
  close() { for (const job of this.jobs.values()) job.finish(null); }
}
