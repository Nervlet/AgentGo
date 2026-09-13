import { AgentParams, AgentResult, AgentEnvelope, AgentEvent, AgentRequest } from '../../model/AgentProtocol';
export interface AgentWire { send(value: string): Promise<void>; }
/** A well-formed server rejection is distinct from an unconfirmed send/timeout/disconnect. */
export class AgentRemoteError extends Error {
  code: string;
  constructor(code: string, message: string) { super(message); this.name = 'AgentRemoteError'; this.code = code; }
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
  private wire: AgentWire;
  private buffer: string = '';
  private nextId: number = 0;
  private closed: boolean = false;
  private pending: Map<string, PendingRequest> = new Map<string, PendingRequest>();
  private onEvent: (event: AgentEvent) => void;
  private onClosed: (reason: string) => void;
  constructor(wire: AgentWire, onEvent: (event: AgentEvent) => void,
    onClosed: (reason: string) => void = (_reason: string): void => {}) {
    this.wire = wire; this.onEvent = onEvent; this.onClosed = onClosed;
  }
  request(method: string, params: AgentParams, timeout: number = 45000): Promise<AgentResult> {
    if (this.closed) return Promise.reject(new Error('远端连接已断开'));
    if (typeof method !== 'string' || !method || method.length > 100 || !params || typeof params !== 'object' ||
      Array.isArray(params) || !Number.isFinite(timeout) || timeout <= 0) return Promise.reject(new Error('远端请求参数无效'));
    const id = 'rpc-' + Date.now() + '-' + (++this.nextId);
    const request: AgentRequest = { v: 1, id, method, params };
    let frame: string;
    try { frame = JSON.stringify(request) + '\n'; }
    catch (_) { return Promise.reject(new Error('远端请求无法编码')); }
    if (frame.length > MAX_FRAME_LENGTH) return Promise.reject(new Error('远端请求超过限制'));
    return new Promise<AgentResult>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id); reject(new Error('远端响应超时，请重连同步状态后重试'));
      }, timeout);
      this.pending.set(id, { resolve, reject, timer });
      try { this.wire.send(frame).catch(() => this.sendFailed(id)); }
      catch (_) { this.sendFailed(id); }
    });
  }
  private sendFailed(id: string): void {
    const pending = this.pending.get(id);
    if (pending) { clearTimeout(pending.timer); this.pending.delete(id); pending.reject(new Error('发送失败，请重连同步状态')); }
  }
  receive(chunk: string): void {
    if (this.closed) return;
    this.buffer += chunk;
    // The same limit applies to complete frames and unterminated fragments.
    while (true) {
      const end = this.buffer.indexOf('\n');
      if ((end < 0 && this.buffer.length > MAX_FRAME_LENGTH) || end > MAX_FRAME_LENGTH) {
        this.close('远端消息超过限制'); return;
      }
      if (end < 0) return;
      const line = this.buffer.slice(0, end); this.buffer = this.buffer.slice(end + 1);
      if (!line.trim()) continue;
      let envelope: AgentEnvelope;
      try { envelope = JSON.parse(line) as AgentEnvelope; } catch (_) { this.close('远端协议格式错误'); return; }
      if (!envelope || envelope.v !== 1) { this.close('远端协议版本不兼容'); return; }
      if (envelope.event) {
        const event = envelope.event;
        if (!validEvent(event) || envelope.id !== undefined || envelope.result !== undefined || envelope.error !== undefined) {
          this.close('远端事件无效'); return;
        }
        try { this.onEvent(event); } catch (_) { this.close('远端事件未能处理，请重连同步状态'); return; }
        continue;
      }
      if (typeof envelope.id !== 'string' || !envelope.id || envelope.id.length > 160) { this.close('远端响应缺少请求标识'); return; }
      if (envelope.error !== undefined && (!envelope.error || typeof envelope.error.code !== 'string' ||
        typeof envelope.error.message !== 'string' || envelope.result !== undefined)) { this.close('远端错误响应格式无效'); return; }
      if (envelope.result !== undefined && (!envelope.result || typeof envelope.result !== 'object' || Array.isArray(envelope.result))) {
        this.close('远端响应结果无效'); return;
      }
      const pending = this.pending.get(envelope.id); if (!pending) continue;
      clearTimeout(pending.timer); this.pending.delete(envelope.id);
      if (envelope.error) pending.reject(new AgentRemoteError(envelope.error.code, envelope.error.message || '远端请求失败') as Error);
      else if (envelope.result !== undefined) pending.resolve(envelope.result);
      else pending.reject(new Error('远端响应缺少结果'));
    }
  }
  close(reason: string = '连接已断开；远端任务继续运行，重连可同步进度'): void {
    if (this.closed) return;
    this.closed = true; this.buffer = '';
    this.pending.forEach((pending: PendingRequest) => { clearTimeout(pending.timer); pending.reject(new Error(reason)); });
    this.pending.clear();
    // Mark closed before notifying so recursive transport cleanup cannot emit a second notification.
    try { this.onClosed(reason); } catch (_) {}
  }
}
