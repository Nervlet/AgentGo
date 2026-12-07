import { remoteErrorMessage } from './RemoteAgentMessages';
import { localized } from '../../shared/i18n/Localization';
import { AgentParams, AgentResult, AgentEnvelope, AgentEvent, AgentRequest } from './AgentProtocol';
import { SshTextWriter } from '../ssh/SshTextWriter';
import { modelChoiceAvailable, modelServiceUnavailable } from './AgentProviderPolicy';
import { LocalBrowserReply, LocalBrowserRequest, LocalBrowserResult, validLocalBrowserRequest } from '../browser/LocalBrowserRuntime';
/** A well-formed server rejection is distinct from an unconfirmed send/timeout/disconnect. */
export class AgentRemoteError extends Error {
  code: string;
  originalMessage: string;
  constructor(code: string, message: string) {
    super(remoteErrorMessage(code, message)); this.name = 'AgentRemoteError'; this.code = code; this.originalMessage = message;
  }
}
interface PendingRequest { resolve: (value: AgentResult) => void; reject: (error: Error) => void; timer: number; }
const MAX_FRAME_LENGTH: number = 4 * 1024 * 1024;
function validEvent(event: AgentEvent): boolean {
  return !!event && typeof event.sessionId === 'string' && /^[a-zA-Z0-9_-]{1,100}$/.test(event.sessionId) &&
    Number.isSafeInteger(event.seq) && event.seq >= 1 && typeof event.type === 'string' &&
    event.type.length > 0 && event.type.length <= 100 && typeof event.time === 'string' &&
    event.time.length <= 80 && Number.isFinite(Date.parse(event.time)) &&
    (event.runId === null || (typeof event.runId === 'string' && event.runId.length > 0 && event.runId.length <= 160)) &&
    !!event.data && typeof event.data === 'object' && !Array.isArray(event.data);
}
/** Owns JSON framing and request correlation; it never logs request bodies or retries side effects. */
export class AgentRpcClient {
  private wire: SshTextWriter;
  private buffer: string = '';
  private nextId: number = 0;
  private closed: boolean = false;
  private pending: Map<string, PendingRequest> = new Map<string, PendingRequest>();
  private onEvent: (event: AgentEvent) => void;
  private onClosed: (reason: string) => void;
  private onBrowser?: (request: LocalBrowserRequest, current: () => boolean) => Promise<LocalBrowserResult>;
  private browserBusy: boolean = false;
  private browserTimeoutMs: number;
  constructor(wire: SshTextWriter, onEvent: (event: AgentEvent) => void, onClosed: (reason: string) => void = (_reason: string): void => {},
    onBrowser?: (request: LocalBrowserRequest, current: () => boolean) => Promise<LocalBrowserResult>, browserTimeoutMs: number = 12000) {
    this.wire = wire; this.onEvent = onEvent; this.onClosed = onClosed; this.onBrowser = onBrowser;
    this.browserTimeoutMs = browserTimeoutMs;
  }
  private async browser(request: LocalBrowserRequest): Promise<void> {
    const handler = this.onBrowser;
    if (this.closed || !handler) return;
    if (this.browserBusy) {
      await this.replyBrowser({ id: request.id, error: 'Another browser request is still running. Check its result before trying again.' });
      return;
    }
    this.browserBusy = true;
    let live = true;
    let timer = -1;
    const deadline = Date.now() + this.browserTimeoutMs;
    let reply: LocalBrowserReply;
    try {
      const timeout = new Promise<LocalBrowserResult>((_resolve, reject) => {
        timer = setTimeout(() => {
          reject(new Error('The App browser did not finish in time. Inspect the page before repeating an action.'));
        }, this.browserTimeoutMs);
      });
      const current = (): boolean => live && !this.closed && Date.now() < deadline;
      reply = { id: request.id, result: await Promise.race([handler(request, current), timeout]) };
    } catch (error) {
      reply = { id: request.id, error: ((error as Error).message || 'Browser operation failed.').slice(0, 240) };
    } finally {
      live = false;
      if (timer !== -1) clearTimeout(timer);
      this.browserBusy = false;
    }
    await this.replyBrowser(reply);
  }
  private async replyBrowser(reply: LocalBrowserReply): Promise<void> {
    try { if (!this.closed) await this.request('browser.reply', { browserReply: reply }, 5000); }
    catch (_) {} // A changed or gone owner must not replay a device-side operation.
  }
  request(method: string, params: AgentParams, timeout: number = 45000): Promise<AgentResult> {
    if (this.closed) return Promise.reject(new Error(localized($r('app.string.agent_remote_connection_closed_114'))));
    if (typeof method !== 'string' || !method || method.length > 100 || !params || typeof params !== 'object' ||
      Array.isArray(params) || !Number.isFinite(timeout) || timeout <= 0) return Promise.reject(new Error(localized($r('app.string.agent_invalid_remote_request_parameters_115'))));
    if (params.model && !modelChoiceAvailable(params.model)) return Promise.reject(modelServiceUnavailable());
    const id = 'rpc-' + Date.now() + '-' + (++this.nextId);
    const request: AgentRequest = { v: 3, id, method, params };
    let frame: string;
    try { frame = JSON.stringify(request) + '\n'; }
    catch (_) { return Promise.reject(new Error(localized($r('app.string.agent_could_not_encode_the_remote_request_116')))); }
    if (frame.length > MAX_FRAME_LENGTH) return Promise.reject(new Error(localized($r('app.string.agent_remote_request_exceeds_the_limit_117'))));
    return new Promise<AgentResult>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id); reject(new Error(localized($r('app.string.agent_remote_response_timed_out_reconnect_to_sync_state_and_118'))));
      }, timeout);
      this.pending.set(id, { resolve, reject, timer });
      try { this.wire.send(frame).catch(() => this.sendFailed(id)); }
      catch (_) { this.sendFailed(id); }
    });
  }
  private sendFailed(id: string): void {
    const pending = this.pending.get(id);
    if (pending) { clearTimeout(pending.timer); this.pending.delete(id); pending.reject(new Error(localized($r('app.string.agent_send_failed_reconnect_to_sync_state_119')))); }
  }
  receive(chunk: string): void {
    if (this.closed) return;
    this.buffer += chunk;
    // The same limit applies to complete frames and unterminated fragments.
    while (true) {
      const end = this.buffer.indexOf('\n');
      if ((end < 0 && this.buffer.length > MAX_FRAME_LENGTH) || end > MAX_FRAME_LENGTH) {
        this.close(localized($r('app.string.agent_remote_message_exceeds_the_limit_120'))); return;
      }
      if (end < 0) return;
      const line = this.buffer.slice(0, end); this.buffer = this.buffer.slice(end + 1);
      if (!line.trim()) continue;
      let envelope: AgentEnvelope;
      try { envelope = JSON.parse(line) as AgentEnvelope; } catch (_) { this.close(localized($r('app.string.agent_invalid_remote_protocol_format_121'))); return; }
      if (!envelope || envelope.v !== 3) { this.close(localized($r('app.string.agent_incompatible_remote_protocol_version_122'))); return; }
      if (envelope.browser !== undefined) {
        if (!this.onBrowser || !validLocalBrowserRequest(envelope.browser) || envelope.event || envelope.id !== undefined ||
          envelope.result !== undefined || envelope.error !== undefined) {
          this.close(localized($r('app.string.agent_invalid_remote_protocol_format_121'))); return;
        }
        void this.browser(envelope.browser);
        continue;
      }
      if (envelope.event) {
        const event = envelope.event;
        if (!validEvent(event) || envelope.id !== undefined || envelope.result !== undefined || envelope.error !== undefined) {
          this.close(localized($r('app.string.agent_invalid_remote_event_123'))); return;
        }
        try { this.onEvent(event); } catch (_) { this.close(localized($r('app.string.agent_could_not_process_the_remote_event_reconnect_to_sync_124'))); return; }
        continue;
      }
      if (typeof envelope.id !== 'string' || !envelope.id || envelope.id.length > 160) { this.close(localized($r('app.string.agent_remote_response_is_missing_a_request_id_125'))); return; }
      if (envelope.error !== undefined && (!envelope.error || typeof envelope.error.code !== 'string' ||
        typeof envelope.error.message !== 'string' || envelope.result !== undefined)) { this.close(localized($r('app.string.agent_invalid_remote_error_response_format_126'))); return; }
      if (envelope.result !== undefined && (!envelope.result || typeof envelope.result !== 'object' || Array.isArray(envelope.result))) {
        this.close(localized($r('app.string.agent_invalid_remote_response_result_127'))); return;
      }
      const pending = this.pending.get(envelope.id); if (!pending) continue;
      clearTimeout(pending.timer); this.pending.delete(envelope.id);
      if (envelope.error) pending.reject(new AgentRemoteError(envelope.error.code, envelope.error.message || localized($r('app.string.agent_remote_request_failed_128'))) as Error);
      else if (envelope.result !== undefined) pending.resolve(envelope.result);
      else pending.reject(new Error(localized($r('app.string.agent_remote_response_is_missing_a_result_129'))));
    }
  }
  close(reason: string = localized($r('app.string.agent_disconnected_remote_tasks_continue_running_reconnect_to_sync_progress_130'))): void {
    if (this.closed) return;
    this.closed = true; this.buffer = '';
    this.pending.forEach((pending: PendingRequest) => { clearTimeout(pending.timer); pending.reject(new Error(reason)); });
    this.pending.clear();
    // Mark closed before notifying so recursive transport cleanup cannot emit a second notification.
    try { this.onClosed(reason); } catch (_) {}
  }
}
