import { common } from '@kit.AbilityKit';
import { SshExecChannel, SshExecResult } from '../ssh/SshExecChannel';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { nativeSshDataTransport } from '../ssh/SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { ProjectInstructionsTarget, ProjectInstructionsDocument, ProjectInstructionsError, validateInstructionsTarget,
  validateInstructionsRevision, instructionsContentBytes, copyInstructionsDocument } from './ProjectInstructionsModels';
import { instructionsCommand, parseInstructionsReply } from './ProjectInstructionsProtocol';

type InstructionsListener = (target: ProjectInstructionsTarget, document: ProjectInstructionsDocument) => void;
interface InstructionsRequest { action: string; directory: string; content?: string; expectedRevision?: string; }

/** Shared by the settings editor and App tools; neither path bypasses SSH trust or revision checks. */
export class ProjectInstructionsRuntime {
  private static instance?: ProjectInstructionsRuntime;
  private trust: KnownHostsStore;
  private queues: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private channels: Set<SshExecChannel> = new Set<SshExecChannel>();
  private listeners: Set<InstructionsListener> = new Set<InstructionsListener>();
  private closed: boolean = false;
  private constructor(context: common.UIAbilityContext) {
    CredentialRuntime.configure(context); this.trust = new KnownHostsStore(context);
  }
  static configure(context: common.UIAbilityContext): void {
    if (!ProjectInstructionsRuntime.instance) ProjectInstructionsRuntime.instance = new ProjectInstructionsRuntime(context);
  }
  private static current(): ProjectInstructionsRuntime {
    if (!ProjectInstructionsRuntime.instance || ProjectInstructionsRuntime.instance.closed)
      throw new ProjectInstructionsError('NOT_READY', '项目指令服务未初始化');
    return ProjectInstructionsRuntime.instance;
  }
  static subscribe(listener: InstructionsListener): () => void {
    const current = ProjectInstructionsRuntime.current(); current.listeners.add(listener);
    return (): void => { current.listeners.delete(listener); };
  }
  static read(target: ProjectInstructionsTarget): Promise<ProjectInstructionsDocument> {
    const current = ProjectInstructionsRuntime.current(); const snapshot = validateInstructionsTarget(target);
    return current.serial(snapshot, (): Promise<ProjectInstructionsDocument> => current.execute(snapshot, { action: 'read', directory: snapshot.directory }));
  }
  static write(target: ProjectInstructionsTarget, content: string, expectedRevision: string): Promise<ProjectInstructionsDocument> {
    const current = ProjectInstructionsRuntime.current(); const snapshot = validateInstructionsTarget(target);
    instructionsContentBytes(content); validateInstructionsRevision(expectedRevision);
    return current.serial(snapshot, (): Promise<ProjectInstructionsDocument> => current.execute(snapshot,
      { action: 'write', directory: snapshot.directory, content, expectedRevision }));
  }
  static dispose(): void {
    const current = ProjectInstructionsRuntime.instance; ProjectInstructionsRuntime.instance = undefined;
    if (!current) return;
    current.closed = true; current.listeners.clear(); current.channels.forEach((channel: SshExecChannel) => channel.close()); current.channels.clear();
  }
  private serial(target: ProjectInstructionsTarget, operation: () => Promise<ProjectInstructionsDocument>): Promise<ProjectInstructionsDocument> {
    const key = JSON.stringify([target.host.hostname, target.host.port, target.host.username, target.directory]);
    const previous = this.queues.get(key) ?? Promise.resolve();
    const result = previous.then(async (): Promise<ProjectInstructionsDocument> => {
      if (this.closed) throw new ProjectInstructionsError('CLOSED', '项目指令读取已取消，请重试');
      const document = await operation();
      if (!this.closed) this.listeners.forEach((listener: InstructionsListener): void => {
        try { listener(validateInstructionsTarget(target), copyInstructionsDocument(document)); } catch (_) {}
      });
      return copyInstructionsDocument(document);
    });
    const tail = result.then((): void => {}, (): void => {}); this.queues.set(key, tail);
    tail.then((): void => { if (this.queues.get(key) === tail) this.queues.delete(key); });
    return result;
  }
  private async execute(target: ProjectInstructionsTarget, request: InstructionsRequest): Promise<ProjectInstructionsDocument> {
    if (!target.host.credentialId) throw new ProjectInstructionsError('AUTH_REQUIRED', '请先在 SSH 连接中为此机器保存登录凭据');
    let interaction = ''; let timer = -1;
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
        await channel.open(target.host, instructionsCommand()); await channel.ready;
        if (this.closed) throw new ProjectInstructionsError('CLOSED', '项目指令读取已取消，请重试');
        const transfer = (async (): Promise<SshExecResult> => {
          await channel.send(JSON.stringify(request)); await channel.finishInput(); return await channel.done;
        })();
        // A missing interpreter can exit before accepting stdin; keep its exit code.
        return await Promise.race<SshExecResult>([channel.done, transfer]);
      })();
      const result = await Promise.race<SshExecResult>([operation, new Promise<SshExecResult>((_resolve, reject) => {
        timer = setTimeout((): void => {
          reject(new ProjectInstructionsError('TIMEOUT', request.action === 'write' ?
            '保存响应超时，请重新读取确认是否已保存；当前草稿已保留' : '读取超时，请检查 SSH 连接后重试'));
          channel.close();
        }, 45000);
      })]);
      if (result.exitCode === 127 || /python3.*(not found|command not found|No such file)/i.test(result.stderr))
        throw new ProjectInstructionsError('PYTHON_REQUIRED', '远端未找到 Python 3；请在该机器安装 Python 3 后重试');
      if (result.exitCode !== 0) throw new ProjectInstructionsError('REMOTE_FAILED', '远端文件操作未完成，请检查 SSH 连接和文件权限后重试');
      return parseInstructionsReply(result.stdout);
    } catch (error) {
      if (interaction) throw new ProjectInstructionsError('AUTH_REQUIRED', interaction);
      if ((error as ProjectInstructionsError).code) throw error as ProjectInstructionsError;
      throw new ProjectInstructionsError('CONNECTION_FAILED', request.action === 'write' ?
        'SSH 保存连接中断，请重新读取确认状态；当前草稿已保留' : 'SSH 读取失败，请检查连接后重试');
    } finally {
      if (timer !== -1) clearTimeout(timer); this.channels.delete(channel); channel.close();
    }
  }
}
