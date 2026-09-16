import { AgentRuntime } from '../../../core/agent/AgentRuntime';
import { AgentAccountRuntime } from '../../../core/agent/AgentAccountRuntime';
import { AgentProviderModel } from '../../../core/agent/AgentProviderCatalog';
import { ChatMessage } from '../../../core/workspace/WorkbenchModels';
import { AgentContentBlock } from '../../../core/agent/AgentProtocol';
import { AgentAccountInfo, agentProviderModels } from '../../../core/agent/AgentAccount';
import { LocalAgentRuntime } from '../../../core/agent/local/LocalAgentRuntime';
import { supportsLocalProvider } from '../../../core/agent/local/LocalModelPolicy';
import { AppToolArgs } from '../../../core/agent/local/LocalAgentProtocol';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { PersistedWorkbench, TaskSession, ProjectProfile, isGlobalTask, newGlobalTask, newProject, bindProjectLocation, newProjectTask } from '../../../core/workspace/WorkbenchModels';
import { copyTaskSession, renameTask, setTaskArchived } from '../../../core/workspace/WorkbenchManagement';
import { AppAppearance, AppTheme, AppAccent, validAppAppearance } from '../../settings/model/AppAppearance';
import { AppAppearanceRuntime } from '../../settings/service/AppAppearanceRuntime';
import { TerminalPreferences, validTerminalPreferences } from '../../terminal/model/TerminalPreferences';
interface HostSummary { id: string; name: string; hostname: string; port: number; username: string; }
interface ProjectSummary { id: string; name: string; archived: boolean; hostId?: string; directory?: string; }
interface SessionSummary { id: string; title: string; scope: string; projectId?: string; hostId?: string; status: string; archived: boolean; messageCount: number; }
interface ToolSummary { name?: string; status?: string; output?: string; }
interface MessageSummary { role: string; text: string; status?: string; tools?: ToolSummary[]; }
interface AccountSummary { id: string; provider: string; baseUrl: string; localSupported: boolean; modelCount: number; models?: AgentProviderModel[]; nextOffset?: number; }
export interface AppToolContext {
  snapshot: () => PersistedWorkbench;
  commit: (state: PersistedWorkbench) => Promise<void>;
  canMutate: () => boolean;
  terminal: () => TerminalPreferences;
  saveTerminal: (value: TerminalPreferences) => void;
}
/** Both UI and tools use the same domain functions and runtimes, with explicit IDs. */
export class AppToolService {
  private context: AppToolContext;
  constructor(context: AppToolContext) { this.context = context; }
  private text(value: string | undefined, label: string, max: number = 100): string {
    if (typeof value !== 'string' || !value.trim() || value.length > max || /[\u0000]/.test(value)) throw new Error(label + '无效');
    return value.trim();
  }
  private task(args: AppToolArgs): TaskSession {
    const id = this.text(args.sessionId, '会话 ID');
    const task = this.context.snapshot().tasks.find((value: TaskSession) => value.id === id);
    if (!task) throw new Error('指定会话不存在，请先列出会话');
    return task;
  }
  private writable(): void { if (!this.context.canMutate()) throw new Error('App 中有正在编辑或保存的表单，请完成后重试'); }
  private idle(task: TaskSession): void {
    const view = isGlobalTask(task) ? LocalAgentRuntime.manager().view(task.id) : AgentRuntime.manager().view(task.id);
    if (task.status === 'running' || view.busy || view.snapshot?.activeRunId) throw new Error('指定会话正在运行，请结束后再修改');
  }
  private host(task: TaskSession): HostProfile {
    if (isGlobalTask(task)) throw new Error('全局会话不绑定机器，请指定项目会话');
    const state = this.context.snapshot();
    const project = state.projects.find((p: ProjectProfile) => p.id === task.projectId);
    const host = state.hosts.find((h: HostProfile) => h.id === task.hostId);
    if (task.archived || !project || project.archived || !host || host.removed) throw new Error('指定项目或连接不可用');
    return host;
  }
  async execute(name: string, args: AppToolArgs, sourceId: string): Promise<string> {
    const state = this.context.snapshot();
    if (name === 'list_hosts') return JSON.stringify(state.hosts.filter((h: HostProfile) => !h.removed).map((h: HostProfile): HostSummary =>
      ({ id: h.id, name: h.name, hostname: h.hostname, port: h.port, username: h.username })));
    if (name === 'list_projects') return JSON.stringify(state.projects.map((p: ProjectProfile): ProjectSummary =>
      ({ id: p.id, name: p.name, archived: p.archived === true, hostId: p.locations[0]?.hostId, directory: p.locations[0]?.directory })));
    if (name === 'list_sessions') return JSON.stringify(state.tasks.filter((t: TaskSession) => (!args.projectId || t.projectId === args.projectId) &&
      (args.archived === undefined || (t.archived === true) === args.archived)).slice(0, Math.max(1, Math.min(100, args.limit ?? 50))).map((t: TaskSession): SessionSummary =>
      ({ id: t.id, title: t.title, scope: isGlobalTask(t) ? 'global' : 'project', projectId: t.projectId || undefined,
        hostId: t.hostId || undefined, status: t.status, archived: t.archived === true, messageCount: t.messages.length })));
    if (name === 'read_session') {
      const task = this.task(args); const view = isGlobalTask(task) ? LocalAgentRuntime.manager().open(task) : AgentRuntime.manager().view(task.id);
      return JSON.stringify({ sessionId: task.id, title: task.title, status: view.snapshot?.status ?? task.status, connected: view.connected,
        source: '已同步到手机的记录', updatedAt: view.snapshot?.updatedAt ?? '',
        messages: task.messages.slice(-Math.max(1, Math.min(50, args.limit ?? 12))).map((m: ChatMessage): MessageSummary => ({ role: m.role, text: m.text.slice(-8000), status: m.status,
          tools: m.content?.filter(b => b.type === 'toolCall').map((b: AgentContentBlock): ToolSummary => ({ name: b.toolName, status: b.status, output: b.output?.slice(-2000) })) })) });
    }
    if (name === 'list_models') {
      const offset = Math.max(0, Math.min(10000, args.offset ?? 0)); const limit = Math.max(1, Math.min(100, args.limit ?? 30));
      const query = (args.query ?? '').toLowerCase();
      return JSON.stringify((await AgentAccountRuntime.store().list()).filter((a: AgentAccountInfo) => !args.accountId || a.id === args.accountId).map((a: AgentAccountInfo): AccountSummary => {
        const models = agentProviderModels(a.provider).filter((m: AgentProviderModel) => !query || (m.id + ' ' + m.name).toLowerCase().includes(query));
        return { id: a.id, provider: a.provider, baseUrl: a.baseUrl, localSupported: supportsLocalProvider(a.provider), modelCount: models.length,
          models: args.accountId ? models.slice(offset, offset + limit) : undefined,
          nextOffset: args.accountId && offset + limit < models.length ? offset + limit : undefined };
      }));
    }
    if (name === 'get_settings') return JSON.stringify({ appearance: AppAppearanceRuntime.preferences(), terminal: this.context.terminal() });
    this.writable();
    if (name === 'create_project') {
      const hostId = this.text(args.hostId, '机器 ID');
      const host = state.hosts.find((h: HostProfile) => h.id === hostId && !h.removed);
      if (!host) throw new Error('机器不存在，请先配置 SSH 连接');
      const directory = this.text(args.directory, '工作目录', 4096);
      if (!directory.startsWith('/')) throw new Error('请使用绝对路径');
      const project = bindProjectLocation(newProject(this.text(args.title, '项目名称', 80)), host, directory);
      state.projects = state.projects.concat([project]); await this.context.commit(state);
      return JSON.stringify({ projectId: project.id, name: project.name, hostId, directory, directoryVerified: false });
    }
    if (name === 'create_session') {
      let task: TaskSession;
      if (!args.projectId) task = newGlobalTask();
      else {
        const project = state.projects.find((p: ProjectProfile) => p.id === args.projectId && !p.archived);
        const location = project?.locations.find(l => !l.retired);
        const host = state.hosts.find((h: HostProfile) => h.id === location?.hostId && !h.removed);
        if (!project || !location || !host) throw new Error('指定项目不存在或连接已移除');
        task = newProjectTask(project, location, host, '新会话');
      }
      if (args.title) task.title = this.text(args.title, '会话名称', 80);
      state.tasks = [task].concat(state.tasks); await this.context.commit(state);
      if (isGlobalTask(task)) LocalAgentRuntime.manager().open(task);
      return JSON.stringify({ sessionId: task.id, scope: isGlobalTask(task) ? 'global' : 'project', draft: true });
    }
    if (name === 'rename_session') {
      const task = this.task(args);
      await this.context.commit(renameTask(state, task.id, this.text(args.title, '会话名称', 80))); return '会话已重命名';
    }
    if (name === 'archive_session') {
      const task = this.task(args); this.idle(task);
      if (typeof args.archived !== 'boolean') throw new Error('请明确指定是否归档');
      await this.context.commit(setTaskArchived(state, task.id, args.archived)); return args.archived ? '会话已归档，历史保留' : '会话已恢复';
    }
    if (name === 'send_message') {
      const task = this.task(args); this.idle(task); const host = this.host(task);
      const copy = copyTaskSession(task); copy.draft = this.text(args.prompt, '任务内容', 128000); copy.attachments = []; copy.forkDraft = undefined;
      if (task.forkDraft || (task.forkOrigin && !task.forkOrigin.contextReady)) throw new Error('目标会话有未完成的分叉，请先处理');
      await AgentRuntime.manager().send(copy, host, true);
      return JSON.stringify({ sessionId: task.id, accepted: true, message: '任务已发送，使用 read_session 查询进度' });
    }
    if (name === 'stop_session') {
      const task = this.task(args);
      if (task.id === sourceId) throw new Error('停止当前全局会话请使用输入框的停止按钮');
      if (isGlobalTask(task)) LocalAgentRuntime.manager().stop(task.id); else await AgentRuntime.manager().stop(task.id);
      return '已请求停止';
    }
    if (name === 'set_session_model') {
      const task = this.task(args); this.idle(task);
      const accountId = this.text(args.accountId, '模型服务 ID'); const modelId = this.text(args.modelId, '模型 ID', 200);
      if (isGlobalTask(task)) { LocalAgentRuntime.manager().open(task); await LocalAgentRuntime.manager().selectModel(task.id, accountId, modelId, args.thinkingLevel); }
      else await AgentRuntime.manager().selectModel(task.id, accountId, modelId, args.thinkingLevel);
      return '指定会话的模型已更新';
    }
    if (name === 'update_settings') {
      const saved = AppAppearanceRuntime.preferences(); const terminal = this.context.terminal();
      const appearance: AppAppearance = { theme: (args.theme ?? saved.theme) as AppTheme, accent: (args.accent ?? saved.accent) as AppAccent, fontSize: args.fontSize ?? saved.fontSize };
      const nextTerminal: TerminalPreferences = { fontId: terminal.fontId, fontSize: args.terminalFontSize ?? terminal.fontSize };
      if (!validAppAppearance(appearance) || !validTerminalPreferences(nextTerminal)) throw new Error('外观或字号参数无效');
      if (args.terminalFontSize !== undefined) this.context.saveTerminal(nextTerminal);
      try { AppAppearanceRuntime.save(appearance); } catch (error) { this.context.saveTerminal(terminal); throw error as Error; }
      return JSON.stringify({ appearance, terminal: nextTerminal });
    }
    throw new Error('不支持的 App 工具');
  }
}
