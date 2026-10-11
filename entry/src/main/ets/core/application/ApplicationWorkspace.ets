import { PortForwardRuntime } from '../forwarding/PortForwardRuntime';
import { PortForwardRule, PortForwardView, ForwardDirection } from '../forwarding/PortForwarding';
import { TerminalRuntime } from '../workspace/TerminalRuntime';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { HostProfile } from '../ssh/HostProfile';
import { AgentRuntime } from '../agent/AgentRuntime';
import { PersistedWorkbench, ProjectWorkspace, TaskSession, ToolSession, ToolKind, isGlobalTask, isTaskDraft,
  newWorkspace, workspaceKey, addTool, removeTool, activateTool, activeWorkspaceTool, TERMINAL_GROUP_ID } from '../workspace/WorkbenchModels';
import { sessionDeletionPending } from '../workspace/SessionDeletion';
import { GitBranchChoices, WorkspaceContext } from '../workspace/WorkspaceBranches';

export interface ApplicationWorkspaceArgs {
  sessionId?: string; terminalId?: string; input?: string; offset?: number; limit?: number;
  ruleId?: string; name?: string; hostId?: string; direction?: string; bindAddress?: string;
  listenPort?: number; targetHost?: string; targetPort?: number; expectedRevision?: string;
  ref?: string; currentRef?: string; head?: string;
  path?: string; editable?: boolean; revision?: string; text?: string; standardSaveAccepted?: boolean;
  scope?: string; previousPath?: string; commitHash?: string; parentHash?: string;
}
export interface ApplicationWorkspaceContext {
  snapshot: () => PersistedWorkbench;
  commit: (base: PersistedWorkbench, state: PersistedWorkbench) => Promise<void>;
  ready: () => boolean;
  workspace: (task: TaskSession, host: HostProfile | undefined) => ApplicationWorkspaceHandle;
  files: (location: TaskSession | ProjectWorkspace, host: HostProfile | undefined) => ApplicationWorkspaceFilesPort;
  beforeInput: (sessionId: string) => void;
  releaseTerminal: (terminalId: string) => void;
}
export interface ApplicationWorkspaceController {
  branches: () => Promise<GitBranchChoices>;
  switchBranch: (ref: string, currentRef: string, head: string) => Promise<void>;
}
export interface ApplicationWorkspaceHandle { controller: ApplicationWorkspaceController; }
/** Composition adapts existing remote services; the application never implements SFTP or Git twice. */
export interface ApplicationWorkspaceFilesPort {
  context: () => Promise<WorkspaceContext>;
  list: (path: string, limit: number) => Promise<string>;
  read: (path: string, editable: boolean) => Promise<string>;
  write: (path: string, revision: string, text: string) => Promise<string>;
  status: () => Promise<string>;
  history: (limit: number, ref: string, offset: number) => Promise<string>;
  diff: (path: string, scope: string, previousPath: string, commitHash: string, parentHash: string) => Promise<string>;
  commitFiles: (commitHash: string, parentHash: string) => Promise<string>;
  hasFileEdits: () => boolean;
  connectionState: (editable: boolean) => SshConnectionState;
  subscribe: (editable: boolean, listener: (state: SshConnectionState) => void) => () => void;
  cancelEdit: () => void;
}
interface TerminalLocation { workspace: ProjectWorkspace; terminal: ToolSession; }
interface TerminalSummary {
  terminalId: string; workspaceId: string; hostId: string; directory: string; label: string;
  state: SshConnectionState; requiresInteraction: boolean;
}
interface ForwardResult { rule: PortForwardRule; revision: string; state: SshConnectionState; requiresInteraction: boolean; }
interface WorkspaceHistorySnapshot { snapshot?: string; }
export class ApplicationWorkspaceInteractionError extends Error {
  sessionId: string;
  phase: string;
  constructor(sessionId: string, phase: string) {
    super('请在原生工作区完成 SSH 信任或认证，然后重试此操作');
    this.sessionId = sessionId; this.phase = phase;
  }
}

/** Owns application workspace actions while terminal rendering and native authentication stay in UI. */
export class ApplicationWorkspace {
  private context: ApplicationWorkspaceContext;
  private changingWorkspaces: Set<string> = new Set();
  private workspaceScopes: Map<string, string> = new Map();
  constructor(context: ApplicationWorkspaceContext) { this.context = context; }
  isContextChanging(hostId: string, directory: string): boolean {
    const key = this.workspaceScopes.get(workspaceKey(hostId, directory));
    return key !== undefined && this.changingWorkspaces.has(key);
  }
  assertInputAvailable(task: TaskSession): void | Promise<void> {
    if (this.changingWorkspaces.size) return this.scope(task).then((key: string): void => {
      if (this.changingWorkspaces.has(key)) throw new Error('此工作区正在切换分支或保存文件，请稍后继续');
    });
  }
  private async scope(task: TaskSession | ProjectWorkspace,
    port: ApplicationWorkspaceFilesPort = this.context.files(task, this.workspaceHost(task.hostId))): Promise<string> {
    if (!task.hostId) {
      const key = workspaceKey('', '/workspace'); this.workspaceScopes.set(key, key); return key;
    }
    const value = await this.readFiles(task.id, port, false, () => port.context());
    const key = workspaceKey(task.hostId, value.repositoryRoot || value.directory);
    this.workspaceScopes.set(workspaceKey(task.hostId, task.directory), key); return key;
  }
  private async lock(task: TaskSession, port: ApplicationWorkspaceFilesPort): Promise<string> {
    const key = await this.scope(task, port);
    if (this.changingWorkspaces.has(key)) throw new Error('此工作区正在切换分支或保存文件，请稍后');
    this.changingWorkspaces.add(key);
    try {
      for (const item of this.context.snapshot().tasks.filter((item: TaskSession) => item.hostId === task.hostId)) {
        const view = isGlobalTask(item) ? LocalAgentRuntime.manager().view(item.id) : AgentRuntime.manager().view(item.id);
        if ((item.status === 'running' || view.busy || view.pendingOperation || view.snapshot?.activeRunId) &&
          (item.id === task.id || await this.scope(item) === key)) throw new Error('此工作区有会话正在执行，请结束后再修改');
      }
      return key;
    } catch (error) { this.changingWorkspaces.delete(key); throw error as Error; }
  }
  private ready(): void { if (!this.context.ready()) throw new Error('工作台尚未就绪'); }
  private task(id: string | undefined): TaskSession {
    this.ready();
    if (!id) throw new Error('请指定会话 ID');
    const task = this.context.snapshot().tasks.find((item: TaskSession) => item.id === id);
    if (!task) throw new Error('指定会话不存在');
    if (sessionDeletionPending(id, task)) throw new Error('此会话删除未完成，请继续清理');
    return task;
  }
  private workspaceHost(id: string, active: boolean = true): HostProfile | undefined { return id ? this.host(id, active) : undefined; }
  private host(id: string, active: boolean = true): HostProfile {
    const host = this.context.snapshot().hosts.find((item: HostProfile) => item.id === id && (!active || !item.removed));
    if (!host) throw new Error('SSH 机器不可用');
    return host;
  }
  private terminal(id: string | undefined): TerminalLocation {
    this.ready(); if (!id) throw new Error('请指定终端 ID');
    for (const workspace of this.context.snapshot().workspaces) {
      const terminal = workspace.tabs.find((item: ToolSession) => item.id === id && item.kind === 'terminal');
      if (terminal) return { workspace, terminal };
    }
    throw new Error('终端不存在，请先列出终端');
  }
  private terminalResult(location: TerminalLocation): TerminalSummary {
    const state = TerminalRuntime.manager(this.workspaceHost(location.workspace.hostId, false)).state(location.terminal.id);
    return { terminalId: location.terminal.id, workspaceId: location.workspace.id, hostId: location.workspace.hostId,
      directory: location.workspace.directory, label: location.terminal.label, state,
      requiresInteraction: !!state.requiresInteraction || state.phase === 'verify' || state.phase === 'auth' };
  }
  private forwardResult(value: PortForwardView): ForwardResult {
    return { rule: value.rule, revision: JSON.stringify(value.rule), state: value.state,
      requiresInteraction: !!value.state.requiresInteraction || value.state.phase === 'verify' || value.state.phase === 'auth' };
  }
  private forward(id: string | undefined, revision?: string): PortForwardView {
    if (!id) throw new Error('请指定端口映射 ID');
    const value = PortForwardRuntime.manager().list().find((item: PortForwardView) => item.rule.id === id);
    if (!value) throw new Error('端口映射不存在');
    if (revision !== undefined && revision !== JSON.stringify(value.rule)) throw new Error('端口映射已变化，请重新读取配置');
    return value;
  }
  async openTool(sessionId: string, kind: ToolKind, createNew: boolean = false): Promise<ProjectWorkspace> {
    const task = this.task(sessionId); if (!task.hostId && kind === 'ports') throw new Error('本机工作区暂不支持端口映射'); if (task.archived) throw new Error('请先恢复归档会话'); this.workspaceHost(task.hostId);
    const base = this.context.snapshot();
    const id = workspaceKey(task.hostId, task.directory);
    const current = base.workspaces.find((item: ProjectWorkspace) => item.id === id) ?? newWorkspace(task.hostId, task.directory);
    let next: ProjectWorkspace;
    const existing = current.tabs.find((item: ToolSession) => item.kind === kind);
    if (existing && !createNew) next = activateTool(current, kind === 'terminal' ? TERMINAL_GROUP_ID : existing.id);
    else next = addTool(current, kind);
    next.toolsVisible = true;
    const state = this.context.snapshot(); state.workspaces = state.workspaces.filter((item: ProjectWorkspace) => item.id !== id).concat([next]);
    await this.context.commit(base, state);
    return next;
  }
  async openTerminal(sessionId: string, createNew: boolean = true): Promise<TerminalSummary> {
    const workspace = await this.openTool(sessionId, 'terminal', createNew);
    const terminal = activeWorkspaceTool(workspace);
    if (!terminal || terminal.kind !== 'terminal') throw new Error('终端未创建');
    TerminalRuntime.connect(terminal.id, this.workspaceHost(workspace.hostId), workspace.directory).catch((): void => {});
    return this.terminalResult({ workspace, terminal });
  }
  async closeTerminal(terminalId: string): Promise<void> {
    this.terminal(terminalId); await this.closeTool(terminalId);
  }
  async closeTool(toolId: string): Promise<void> {
    this.ready(); const base = this.context.snapshot(), next = this.context.snapshot();
    const workspace = base.workspaces.find((item: ProjectWorkspace) => item.tabs.some((tab: ToolSession) => tab.id === toolId));
    if (!workspace) throw new Error('工作区标签已不存在');
    const terminal = workspace.tabs.find((tab: ToolSession) => tab.id === toolId)?.kind === 'terminal';
    next.workspaces = next.workspaces.map((item: ProjectWorkspace) => item.id === workspace.id ? removeTool(item, toolId) : item);
    if (terminal && !workspace.hostId) await TerminalRuntime.manager().close(toolId);
    await this.context.commit(base, next);
    if (terminal) { if (workspace.hostId) await TerminalRuntime.manager(this.workspaceHost(workspace.hostId, false)).close(toolId); this.context.releaseTerminal(toolId); }
  }
  async writeTerminal(terminalId: string, input: string): Promise<boolean> {
    const location = this.terminal(terminalId); this.workspaceHost(location.workspace.hostId);
    if (typeof input !== 'string' || !input || input.length > 64000) throw new Error('终端输入无效');
    if (this.changingWorkspaces.size && this.changingWorkspaces.has(await this.scope(location.workspace)))
      throw new Error('此工作区正在切换分支或保存文件，请稍后输入');
    return TerminalRuntime.manager(this.workspaceHost(location.workspace.hostId)).write(terminalId, input);
  }
  async saveForward(rule: PortForwardRule, expectedRevision?: string): Promise<ForwardResult> {
    this.ready(); this.host(rule.hostId);
    const current = PortForwardRuntime.manager().list().find((item: PortForwardView) => item.rule.id === rule.id);
    if (current && expectedRevision !== undefined) this.forward(rule.id, expectedRevision);
    if (!current && expectedRevision !== undefined) throw new Error('端口映射已移除，请重新读取配置');
    PortForwardRuntime.manager().save(rule);
    return this.forwardResult(this.forward(rule.id));
  }
  removeForward(id: string, expectedRevision?: string): void { this.ready(); this.forward(id, expectedRevision); PortForwardRuntime.manager().remove(id); }
  async startForward(id: string): Promise<ForwardResult> {
    this.ready(); const value = this.forward(id); this.host(value.rule.hostId);
    await PortForwardRuntime.manager().start(id); return this.forwardResult(this.forward(id));
  }
  stopForward(id: string): ForwardResult {
    this.ready(); this.forward(id); PortForwardRuntime.manager().stop(id); return this.forwardResult(this.forward(id));
  }
  async branches(sessionId: string): Promise<GitBranchChoices> {
    const task = this.task(sessionId), host = this.workspaceHost(task.hostId);
    if (task.archived) throw new Error('请先恢复归档会话');
    return this.context.workspace(task, host).controller.branches();
  }
  async switchBranch(sessionId: string, ref: string, currentRef: string, head: string): Promise<void> {
    const task = this.task(sessionId), host = this.workspaceHost(task.hostId);
    this.context.beforeInput(sessionId);
    if (task.workspace || task.archived || !isTaskDraft(task) || task.forkDraft || task.attachments?.some((item) => item.status === 'uploading'))
      throw new Error('当前会话暂时不能切换分支');
    const handle = this.context.workspace(task, host);
    const key = await this.lock(task, this.files(sessionId));
    try { await handle.controller.switchBranch(ref, currentRef, head); }
    finally { this.changingWorkspaces.delete(key); }
  }
  private files(sessionId: string): ApplicationWorkspaceFilesPort {
    const task = this.task(sessionId), host = this.workspaceHost(task.hostId);
    if (task.archived) throw new Error('请先恢复归档会话');
    return this.context.files(task, host);
  }
  private filePath(path: string, empty: boolean = false): void {
    if (typeof path !== 'string' || !empty && !path || path.startsWith('/') || path.includes('\0') ||
      path.split('/').some((part: string) => part === '..') || path.length > 4096) throw new Error('无效的相对文件路径');
  }
  private commitHash(hash: string, empty: boolean = false): void {
    if ((!empty || hash) && !/^[0-9a-f]{40,64}$/.test(hash)) throw new Error('无效的提交 ID');
  }
  private async readFiles<T>(sessionId: string, port: ApplicationWorkspaceFilesPort, editable: boolean,
    operation: () => Promise<T>, writing: boolean = false): Promise<T> {
    const requiresInteraction = (state: SshConnectionState): boolean => !!state.requiresInteraction || state.phase === 'verify' || state.phase === 'auth';
    const current = port.connectionState(editable);
    if (requiresInteraction(current)) throw new ApplicationWorkspaceInteractionError(sessionId, current.phase);
    let rejectInteraction: (error: ApplicationWorkspaceInteractionError) => void = (_error: ApplicationWorkspaceInteractionError): void => {};
    const interaction = new Promise<T>((_resolve, reject) => { rejectInteraction = reject; });
    let started = false, cancelled = false;
    const unsubscribe = port.subscribe(editable, (state: SshConnectionState): void => {
      if (!requiresInteraction(state)) return;
      rejectInteraction(new ApplicationWorkspaceInteractionError(sessionId, state.phase));
      if (writing && started && !cancelled) { cancelled = true; port.cancelEdit(); }
    });
    try { started = true; return await Promise.race<T>([operation(), interaction]); }
    finally { unsubscribe(); }
  }
  async listFiles(sessionId: string, path: string = '', limit: number = 500): Promise<string> {
    this.filePath(path, true); if (!Number.isInteger(limit) || limit < 1 || limit > 10000) throw new Error('目录数量限制无效');
    const port = this.files(sessionId); return this.readFiles(sessionId, port, false, () => port.list(path, limit));
  }
  async readFile(sessionId: string, path: string, editable: boolean = false): Promise<string> {
    this.filePath(path); const port = this.files(sessionId); return this.readFiles(sessionId, port, editable, () => port.read(path, editable));
  }
  async writeFile(sessionId: string, path: string, revision: string, text: string, standardSaveAccepted: boolean = false): Promise<string> {
    this.filePath(path);
    if (!/^[0-9a-f]{64}$/.test(revision)) throw new Error('文件版本无效，请使用 editable=true 重新读取完整文本');
    if (typeof text !== 'string') throw new Error('请输入完整文件内容');
    const task = this.task(sessionId); this.context.beforeInput(sessionId);
    this.workspaceHost(task.hostId);
    if (task.archived || task.forkDraft || task.forkOrigin && !task.forkOrigin.contextReady) throw new Error('请先恢复会话并完成或取消分支草稿');
    if (task.hostId && !standardSaveAccepted) return JSON.stringify({ sessionId, path, applied: false, requiresInteraction: true, phase: 'standardFileSave',
      message: '请明确接受普通文件保存限制：内容、权限和属主保留；ACL、扩展属性不保留，硬链接不同步。确认后以 standardSaveAccepted=true 重试。' });
    const port = this.files(sessionId);
    const key = await this.lock(task, port);
    try {
      if (port.hasFileEdits()) throw new Error('原生编辑页仍有未保存改动或编辑操作，请先保存或放弃');
      return await this.readFiles(sessionId, port, true, () => port.write(path, revision, text), true);
    } finally { this.changingWorkspaces.delete(key); }
  }
  async gitStatus(sessionId: string): Promise<string> {
    const port = this.files(sessionId); return this.readFiles(sessionId, port, false, () => port.status());
  }
  async gitHistory(sessionId: string, limit: number = 80, ref: string = '', offset: number = 0, expectedRevision?: string): Promise<string> {
    if (!Number.isInteger(limit) || limit < 1 || limit > 400 || !Number.isInteger(offset) || offset < 0) throw new Error('Git 历史范围无效');
    if (ref && !ref.startsWith('refs/heads/') && !ref.startsWith('refs/remotes/')) throw new Error('无效的分支');
    const port = this.files(sessionId), result = await this.readFiles(sessionId, port, false, () => port.history(limit, ref, offset));
    if (expectedRevision !== undefined && (JSON.parse(result) as WorkspaceHistorySnapshot).snapshot !== expectedRevision)
      throw new Error('Git 历史已变化，请从第一页重新读取');
    return result;
  }
  async gitDiff(sessionId: string, path: string, scope: string = 'working', previousPath: string = '', commitHash: string = '', parentHash: string = ''): Promise<string> {
    this.filePath(path); if (previousPath) this.filePath(previousPath);
    if (!['working', 'staged', 'untracked', 'commit'].includes(scope)) throw new Error('Git 改动范围无效');
    if (scope === 'commit') { this.commitHash(commitHash); this.commitHash(parentHash, true); }
    else if (commitHash || parentHash) throw new Error('提交 ID 仅用于 commit 改动');
    const port = this.files(sessionId); return this.readFiles(sessionId, port, false, () => port.diff(path, scope, previousPath, commitHash, parentHash));
  }
  async commitFiles(sessionId: string, commitHash: string, parentHash: string = ''): Promise<string> {
    this.commitHash(commitHash); this.commitHash(parentHash, true);
    const port = this.files(sessionId); return this.readFiles(sessionId, port, false, () => port.commitFiles(commitHash, parentHash));
  }
  async execute(name: string, args: ApplicationWorkspaceArgs): Promise<string> {
    try { return await this.dispatch(name, args); }
    catch (error) {
      if (error instanceof ApplicationWorkspaceInteractionError) return JSON.stringify({ sessionId: error.sessionId,
        applied: false, requiresInteraction: true, phase: error.phase, message: error.message });
      throw error as Error;
    }
  }
  private async dispatch(name: string, args: ApplicationWorkspaceArgs): Promise<string> {
    this.ready();
    if (name === 'list_workspace_files') return this.listFiles(args.sessionId!, args.path ?? '', args.limit ?? 500);
    if (name === 'read_workspace_file') return this.readFile(args.sessionId!, args.path!, args.editable ?? false);
    if (name === 'write_workspace_file') return this.writeFile(args.sessionId!, args.path!, args.revision!, args.text!, args.standardSaveAccepted ?? false);
    if (name === 'read_workspace_git_status') return this.gitStatus(args.sessionId!);
    if (name === 'read_workspace_git_history') return this.gitHistory(args.sessionId!, args.limit ?? 80, args.ref ?? '', args.offset ?? 0, args.expectedRevision);
    if (name === 'read_workspace_git_diff') return this.gitDiff(args.sessionId!, args.path!, args.scope ?? 'working', args.previousPath ?? '', args.commitHash ?? '', args.parentHash ?? '');
    if (name === 'read_workspace_commit_files') return this.commitFiles(args.sessionId!, args.commitHash!, args.parentHash ?? '');
    if (name === 'list_terminals') {
      const task = args.sessionId ? this.task(args.sessionId) : undefined;
      const values: TerminalSummary[] = [];
      this.context.snapshot().workspaces.filter((item: ProjectWorkspace) => !task || item.id === workspaceKey(task.hostId, task.directory))
        .forEach((workspace: ProjectWorkspace) => workspace.tabs.filter((item: ToolSession) => item.kind === 'terminal')
          .forEach((terminal: ToolSession) => values.push(this.terminalResult({ workspace, terminal }))));
      return JSON.stringify(values);
    }
    if (name === 'open_terminal') return JSON.stringify(await this.openTerminal(args.sessionId!));
    if (name === 'close_terminal') { await this.closeTerminal(args.terminalId!); return JSON.stringify({ terminalId: args.terminalId, closed: true }); }
    if (['read_terminal', 'write_terminal', 'reconnect_terminal', 'disconnect_terminal'].includes(name)) {
      const location = this.terminal(args.terminalId);
      if (name === 'read_terminal') {
        const output = TerminalRuntime.read(location.terminal.id, this.workspaceHost(location.workspace.hostId, false)), offset = args.offset ?? 0, limit = args.limit ?? 16000;
        return JSON.stringify({ terminal: this.terminalResult(location), output: output.slice(offset, offset + limit),
          nextOffset: offset + limit < output.length ? offset + limit : undefined, total: output.length });
      }
      if (name === 'write_terminal') {
        if (!await this.writeTerminal(location.terminal.id, args.input!)) throw new Error('终端尚未就绪，请在工作区启动或恢复连接');
      } else if (name === 'reconnect_terminal') await TerminalRuntime.connect(location.terminal.id, this.workspaceHost(location.workspace.hostId), location.workspace.directory);
      else TerminalRuntime.manager(this.workspaceHost(location.workspace.hostId)).disconnect(location.terminal.id);
      return JSON.stringify(this.terminalResult(location));
    }
    if (name === 'list_port_forwards') return JSON.stringify(PortForwardRuntime.manager().list().map((value: PortForwardView) => this.forwardResult(value)));
    if (name === 'save_port_forward') {
      const rule: PortForwardRule = { id: args.ruleId ?? 'forward-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        name: args.name!, hostId: args.hostId!, direction: args.direction as ForwardDirection, bindAddress: args.bindAddress ?? '127.0.0.1',
        listenPort: args.listenPort!, targetHost: args.targetHost!, targetPort: args.targetPort! };
      return JSON.stringify(await this.saveForward(rule, args.expectedRevision));
    }
    if (name === 'remove_port_forward') { this.removeForward(args.ruleId!, args.expectedRevision); return JSON.stringify({ ruleId: args.ruleId, removed: true }); }
    if (name === 'start_port_forward') return JSON.stringify(await this.startForward(args.ruleId!));
    if (name === 'stop_port_forward') return JSON.stringify(this.stopForward(args.ruleId!));
    if (name === 'list_session_branches') return JSON.stringify(await this.branches(args.sessionId!));
    await this.switchBranch(args.sessionId!, args.ref!, args.currentRef!, args.head!);
    return JSON.stringify({ sessionId: args.sessionId, switched: true, ref: args.ref });
  }
}
