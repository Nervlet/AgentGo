import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { SyncChanges } from '../sync/SyncChanges';
import { AgentModel, AgentQueueMode, AgentImageInput } from './AgentProtocol';
import { AgentProvider, defaultAgentBaseUrl, normalizeAgentAccountBaseUrl, normalizeAgentProviderConfig,
  validAgentProvider, validAgentThinkingLevel } from './AgentAccount';
export interface PendingAgentRun { replaceEntryId?: string; preserveDraft?: boolean; requestId: string; prompt: string; accountId: string; model: AgentModel; target: string; images?: AgentImageInput[]; }
export interface PendingAgentControl {
  requestId: string; kind: 'queue' | 'compact' | 'integrate' | 'revert' | 'continue' | 'retry'; recoverySeq?: number; target: string; runId?: string; prompt: string; mode?: AgentQueueMode; images?: AgentImageInput[];
}
export interface PendingAgentFork { sourceSessionId: string; messageId: string; target: string; }
export interface AgentLocalSession { taskId: string; accountId: string; modelId?: string; thinkingLevel?: string; fastMode?: boolean; enabled: boolean; pending?: PendingAgentRun; control?: PendingAgentControl; fork?: PendingAgentFork; forkDraft?: string; }
/** Local routing and outbox only; model credentials are never stored here. */
export class AgentSessionCache {
  private path: string;
  private records: AgentLocalSession[] = [];
  private loaded: boolean = false;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/agent-sessions-v1.json'; }
  private validTarget(value: string): boolean {
    if (typeof value !== 'string' || !value || value.length > 4096) return false;
    try {
      const target = JSON.parse(value) as (string | number)[];
      return Array.isArray(target) && target.length === 5 && typeof target[0] === 'string' && target[0].length > 0 &&
        typeof target[1] === 'string' && target[1].length > 0 && typeof target[2] === 'number' &&
        Number.isInteger(target[2]) && target[2] > 0 && target[2] <= 65535 &&
        typeof target[3] === 'string' && target[3].length > 0 && typeof target[4] === 'string' && target[4].length > 0;
    } catch (_) { return false; }
  }
  private validImages(images: AgentImageInput[] | undefined): boolean {
    return images === undefined || (Array.isArray(images) && images.length <= 10 && images.every((image: AgentImageInput) =>
      !!image && typeof image.path === 'string' && image.path.startsWith('/') && image.path.length <= 4096 &&
      !/[\u0000-\u001f\u007f]/.test(image.path) && typeof image.mimeType === 'string' &&
      ['image/png', 'image/jpeg', 'image/webp', 'image/gif'].includes(image.mimeType)));
  }
  private copyImages(images: AgentImageInput[] | undefined): AgentImageInput[] | undefined {
    return images?.map((image: AgentImageInput): AgentImageInput => ({ path: image.path, mimeType: image.mimeType }));
  }
  private valid(record: AgentLocalSession): boolean {
    if (!record || typeof record.taskId !== 'string' || !/^[a-zA-Z0-9_-]{1,100}$/.test(record.taskId) ||
      typeof record.accountId !== 'string' || record.accountId.length > 100 || /[\u0000-\u0020\u007f]/.test(record.accountId) ||
      typeof record.enabled !== 'boolean') return false;
    if (record.modelId !== undefined && (typeof record.modelId !== 'string' || !record.modelId.trim() ||
      record.modelId.length > 200 || /[\u0000-\u001f\u007f]/.test(record.modelId))) return false;
    if (record.fastMode !== undefined && typeof record.fastMode !== 'boolean') return false;
    if (record.thinkingLevel !== undefined && !validAgentThinkingLevel(record.thinkingLevel)) return false;
    if (record.forkDraft !== undefined && (typeof record.forkDraft !== 'string' || record.forkDraft.length > 128000)) return false;
    const control = record.control;
    if (control !== undefined && (!control || !['queue', 'compact', 'integrate', 'revert', 'continue', 'retry'].includes(control.kind) ||
      typeof control.requestId !== 'string' || !control.requestId || control.requestId.length > 160 ||
      /[\u0000-\u0020\u007f]/.test(control.requestId) || !this.validTarget(control.target) ||
      (['continue', 'retry'].includes(control.kind) && (!Number.isSafeInteger(control.recoverySeq) || (control.recoverySeq ?? -1) < 0)) ||
      typeof control.prompt !== 'string' || control.prompt.length > 128000 || !this.validImages(control.images) ||
      (control.kind !== 'queue' && !!control.images?.length) ||
      (control.kind === 'queue' && (!control.prompt.trim() || !['steer', 'followUp'].includes(control.mode ?? '') ||
        typeof control.runId !== 'string' || !control.runId || control.runId.length > 160)))) return false;
    const fork = record.fork;
    if (fork !== undefined && (!fork || typeof fork.sourceSessionId !== 'string' ||
      !/^[a-zA-Z0-9_-]{1,100}$/.test(fork.sourceSessionId) || fork.sourceSessionId === record.taskId ||
      typeof fork.messageId !== 'string' || !fork.messageId || fork.messageId.length > 200 || !this.validTarget(fork.target))) return false;
    const pending = record.pending;
    if (pending === undefined) return true;
    if (!pending || (pending.replaceEntryId !== undefined && (typeof pending.replaceEntryId !== 'string' || !pending.replaceEntryId || pending.replaceEntryId.length > 160)) || (pending.preserveDraft !== undefined && typeof pending.preserveDraft !== 'boolean') || typeof pending.requestId !== 'string' || !pending.requestId || pending.requestId.length > 160 ||
      /[\u0000-\u0020\u007f]/.test(pending.requestId) || typeof pending.prompt !== 'string' || !pending.prompt.trim() ||
      pending.prompt.length > 128000 || typeof pending.accountId !== 'string' || !pending.accountId ||
      pending.accountId.length > 100 || /[\u0000-\u0020\u007f]/.test(pending.accountId) || !pending.model ||
      !this.validTarget(pending.target) || !this.validImages(pending.images) ||
      typeof pending.model.provider !== 'string' || !validAgentProvider(pending.model.provider) ||
      typeof pending.model.modelId !== 'string' || !pending.model.modelId.trim() || pending.model.modelId.length > 200 ||
      /[\u0000-\u001f\u007f]/.test(pending.model.modelId)) return false;
    if (pending.model.fastMode !== undefined && typeof pending.model.fastMode !== 'boolean') return false;
    if (pending.model.thinkingLevel !== undefined && !validAgentThinkingLevel(pending.model.thinkingLevel)) return false;
    if (pending.model.baseUrl !== undefined && typeof pending.model.baseUrl !== 'string') return false;
    try {
      const provider = pending.model.provider as AgentProvider;
      const baseUrl = pending.model.baseUrl ?? defaultAgentBaseUrl(provider);
      if (normalizeAgentAccountBaseUrl(provider, baseUrl) !== baseUrl) return false;
      normalizeAgentProviderConfig(provider, pending.model.config);
    } catch (_) { return false; }
    return true;
  }
  load(): void {
    if (this.loaded) return;
    if (fileIo.accessSync(this.path)) {
      if (fileIo.statSync(this.path).size > 4 * 1024 * 1024) throw new Error(localized($r('app.string.agent_local_agent_records_are_too_large_241')));
      const records = JSON.parse(fileIo.readTextSync(this.path)) as AgentLocalSession[];
      const ids: Set<string> = new Set<string>();
      if (!Array.isArray(records) || records.length > 2000) throw new Error(localized($r('app.string.agent_local_agent_records_are_damaged_the_original_file_is_242')));
      for (const record of records) {
        if (!this.valid(record) || ids.has(record.taskId)) throw new Error(localized($r('app.string.agent_local_agent_records_are_damaged_or_contain_unsupported_model_243')));
        ids.add(record.taskId);
      }
      // Only public routing/outbox fields may enter memory or be written back.
      this.records = records.map((record: AgentLocalSession) => this.copy(record));
    }
    this.loaded = true;
  }
  get(taskId: string): AgentLocalSession {
    this.load();
    const record = this.records.find((item: AgentLocalSession) => item.taskId === taskId);
    return record ? this.copy(record) : { taskId, accountId: '', enabled: false };
  }
  private copy(record: AgentLocalSession): AgentLocalSession {
    let pending: PendingAgentRun | undefined;
    if (record.pending) pending = { replaceEntryId: record.pending.replaceEntryId, preserveDraft: record.pending.preserveDraft, requestId: record.pending.requestId, prompt: record.pending.prompt, target: record.pending.target,
      accountId: record.pending.accountId, images: this.copyImages(record.pending.images), model: { provider: record.pending.model.provider,
        accountSubject: record.pending.model.accountSubject,
        modelId: record.pending.model.modelId, thinkingLevel: record.pending.model.thinkingLevel, fastMode: record.pending.model.fastMode, baseUrl: record.pending.model.baseUrl,
        config: normalizeAgentProviderConfig(record.pending.model.provider as AgentProvider, record.pending.model.config) } };
    const control: PendingAgentControl | undefined = record.control ? { requestId: record.control.requestId, kind: record.control.kind,
      recoverySeq: record.control.recoverySeq, target: record.control.target, runId: record.control.runId, prompt: record.control.prompt, mode: record.control.mode, images: this.copyImages(record.control.images) } : undefined;
    const fork: PendingAgentFork | undefined = record.fork ? { sourceSessionId: record.fork.sourceSessionId,
      messageId: record.fork.messageId, target: record.fork.target } : undefined;
    return { taskId: record.taskId, accountId: record.accountId, modelId: record.modelId, thinkingLevel: record.thinkingLevel, fastMode: record.fastMode,
      enabled: record.enabled, pending, control, fork, forkDraft: record.forkDraft };
  }
  put(record: AgentLocalSession): void {
    this.load();
    if (!this.valid(record)) throw new Error(localized($r('app.string.agent_invalid_local_agent_send_record_244')));
    const next = this.records.filter((item: AgentLocalSession) => item.taskId !== record.taskId)
      .map((item: AgentLocalSession) => this.copy(item)).concat([this.copy(record)]);
    this.write(next);
  }
  remove(taskId: string): void {
    this.load();
    if (typeof taskId !== 'string' || !/^[a-zA-Z0-9_-]{1,100}$/.test(taskId)) throw new Error(localized($r('app.string.agent_invalid_local_agent_session_id_245')));
    const next = this.records.filter((item: AgentLocalSession) => item.taskId !== taskId)
      .map((item: AgentLocalSession) => this.copy(item));
    if (next.length === this.records.length) return;
    this.write(next);
  }
  private write(next: AgentLocalSession[]): void {
    if (next.length > 2000) throw new Error(localized($r('app.string.agent_maximum_number_of_local_agent_sessions_reached_246')));
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(next));
    if (bytes.length > 4 * 1024 * 1024) throw new Error(localized($r('app.string.agent_local_agent_storage_is_full_247')));
    const file = fileIo.openSync(this.path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset = 0;
      while (offset < bytes.length) {
        const count = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
        if (count <= 0) throw new Error(localized($r('app.string.agent_agent_send_record_was_not_saved_248'))); offset += count;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(this.path + '.tmp', this.path); this.records = next;
    SyncChanges.saved();
  }
}
