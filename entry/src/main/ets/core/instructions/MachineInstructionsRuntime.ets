import { REMOTE_ENVIRONMENT } from '../../shared/model/RuntimeEnvironment';
import { LocalInstructionsStore } from './LocalInstructionsStore';
import { common } from '@kit.AbilityKit';
import { SshExecChannel, SshExecResult } from '../ssh/SshExecChannel';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { nativeSshDataTransport } from '../ssh/SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { MachineInstructionsTarget, MachineInstructionsDocument, MachineInstructionsError, validateInstructionsTarget,
  validateInstructionsRevision, instructionsContentBytes, copyInstructionsDocument, InstructionsReadCancellation } from './MachineInstructionsModels';
import { instructionsCommand, parseInstructionsReply } from './MachineInstructionsProtocol';

type InstructionsListener = (target: MachineInstructionsTarget, document: MachineInstructionsDocument) => void;
interface InstructionsRequest { action: string; content?: string; expectedRevision?: string; }

/** Shared by the settings editor and App tools; neither path bypasses SSH trust or revision checks. */
export class MachineInstructionsRuntime {
  private static instance?: MachineInstructionsRuntime;
  private trust: KnownHostsStore;
  private local: LocalInstructionsStore;
  private queues: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private channels: Set<SshExecChannel> = new Set<SshExecChannel>();
  private listeners: Set<InstructionsListener> = new Set<InstructionsListener>();
  private closed: boolean = false;
  private constructor(context: common.UIAbilityContext) {
    CredentialRuntime.configure(context); this.trust = new KnownHostsStore(context); this.local = new LocalInstructionsStore(context);
  }
  static configure(context: common.UIAbilityContext): void {
    if (!MachineInstructionsRuntime.instance) MachineInstructionsRuntime.instance = new MachineInstructionsRuntime(context);
  }
  private static current(): MachineInstructionsRuntime {
    if (!MachineInstructionsRuntime.instance || MachineInstructionsRuntime.instance.closed)
      throw new MachineInstructionsError('NOT_READY', '机器指令服务未初始化');
    return MachineInstructionsRuntime.instance;
  }
  static subscribe(listener: InstructionsListener): () => void {
    const current = MachineInstructionsRuntime.current(); current.listeners.add(listener);
    return (): void => { current.listeners.delete(listener); };
  }
  static read(target: MachineInstructionsTarget, cancellation?: InstructionsReadCancellation): Promise<MachineInstructionsDocument> {
    const current = MachineInstructionsRuntime.current(); const snapshot = validateInstructionsTarget(target);
    return current.serial(snapshot, (): Promise<MachineInstructionsDocument> => current.execute(snapshot, { action: 'read' }, cancellation), cancellation);
  }
  static write(target: MachineInstructionsTarget, content: string, expectedRevision: string): Promise<MachineInstructionsDocument> {
    const current = MachineInstructionsRuntime.current(); const snapshot = validateInstructionsTarget(target);
    instructionsContentBytes(content); validateInstructionsRevision(expectedRevision);
    return current.serial(snapshot, (): Promise<MachineInstructionsDocument> => current.execute(snapshot,
      { action: 'write', content, expectedRevision }));
  }
  static dispose(): void {
    const current = MachineInstructionsRuntime.instance; MachineInstructionsRuntime.instance = undefined;
    if (!current) return;
    current.closed = true; current.listeners.clear(); current.channels.forEach((channel: SshExecChannel) => channel.close()); current.channels.clear();
  }
  private serial(target: MachineInstructionsTarget, operation: () => Promise<MachineInstructionsDocument>, cancellation?: InstructionsReadCancellation): Promise<MachineInstructionsDocument> {
    const key = target.host ? JSON.stringify([target.host.hostname, target.host.port, target.host.username]) : 'local';
    const previous = this.queues.get(key) ?? Promise.resolve();
    const result = previous.then(async (): Promise<MachineInstructionsDocument> => {
      if (this.closed) throw new MachineInstructionsError('CLOSED', '机器指令读取已取消，请重试');
      cancellation?.check();
      const document = await operation(); cancellation?.check();
      if (!this.closed) this.listeners.forEach((listener: InstructionsListener): void => {
        try { listener(validateInstructionsTarget(target), copyInstructionsDocument(document)); } catch (_) {}
      });
      return copyInstructionsDocument(document);
    });
    const tail = result.then((): void => {}, (): void => {}); this.queues.set(key, tail);
    tail.then((): void => { if (this.queues.get(key) === tail) this.queues.delete(key); });
    return result;
  }
  private async execute(target: MachineInstructionsTarget, request: InstructionsRequest, cancellation?: InstructionsReadCancellation): Promise<MachineInstructionsDocument> {
    if (!target.host) return request.action === 'write' ? this.local.write(request.content!, request.expectedRevision!) : this.local.read();
    if (!target.host.credentialId) throw new MachineInstructionsError('AUTH_REQUIRED', '请先在 SSH 连接中为此机器保存登录凭据');
    let interaction = ''; let timer = -1; let stopCancelling: (() => void) | undefined;
    const channel = new SshExecChannel(nativeSshDataTransport(), this.trust, CredentialRuntime.connections(),
      (state: SshConnectionState): void => {
        if (state.requiresInteraction && (state.phase === 'verify' || state.phase === 'auth')) {
          interaction = '请先在工作台连接此机器，确认指纹并解锁或保存 SSH 凭据';
          channel.close();
        }
      });
    this.channels.add(channel);
    try {
      const operation = (async (): Promise<SshExecResult> => {
        await channel.open(target.host!, instructionsCommand(REMOTE_ENVIRONMENT)); await channel.ready;
        if (this.closed) throw new MachineInstructionsError('CLOSED', '机器指令读取已取消，请重试');
        const transfer = (async (): Promise<SshExecResult> => {
          await channel.send(JSON.stringify(request)); await channel.finishInput(); return await channel.done;
        })();
        // A missing interpreter can exit before accepting stdin; keep its exit code.
        return await Promise.race<SshExecResult>([channel.done, transfer]);
      })();
      const cancelled = new Promise<SshExecResult>((_resolve, reject) => {
        stopCancelling = cancellation?.subscribe((): void => {
          reject(new MachineInstructionsError('CANCELLED', '已取消读取机器指令')); channel.close();
        });
      });
      const result = await Promise.race<SshExecResult>([operation, cancelled, new Promise<SshExecResult>((_resolve, reject) => {
        timer = setTimeout((): void => {
          reject(new MachineInstructionsError('TIMEOUT', request.action === 'write' ?
            '保存响应超时，请重新读取确认是否已保存；当前草稿已保留' : '读取超时，请检查 SSH 连接后重试'));
          channel.close();
        }, 45000);
      })]);
      if (result.exitCode === 127 || /python3.*(not found|command not found|No such file)/i.test(result.stderr))
        throw new MachineInstructionsError('PYTHON_REQUIRED', '远端未找到 Python 3；请在该机器安装 Python 3 后重试');
      if (result.exitCode !== 0) throw new MachineInstructionsError('REMOTE_FAILED', '远端文件操作未完成，请检查 SSH 连接和文件权限后重试');
      return parseInstructionsReply(result.stdout);
    } catch (error) {
      cancellation?.check();
      if (interaction) throw new MachineInstructionsError('AUTH_REQUIRED', interaction);
      if ((error as MachineInstructionsError).code) throw error as MachineInstructionsError;
      throw new MachineInstructionsError('CONNECTION_FAILED', request.action === 'write' ?
        'SSH 保存连接中断，请重新读取确认状态；当前草稿已保留' : 'SSH 读取失败，请检查连接后重试');
    } finally {
      stopCancelling?.(); if (timer !== -1) clearTimeout(timer); this.channels.delete(channel); channel.close();
    }
  }
}
