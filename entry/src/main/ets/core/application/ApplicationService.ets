import { McpService } from '../mcp/McpService';
import { discoverTools } from './ToolDiscovery';
import { ApplicationJobOperations } from './ApplicationJobModels';
import { sessionDeletionPending } from '../workspace/SessionDeletion';
import { validateCapabilityArgs } from './CapabilityValidation';
import { PluginService, PluginOperationResult } from './PluginService';
import { CuratedPluginRuntime } from '../plugins/CuratedPluginRuntime';
import { NetworkProxyPatch, NetworkProxyMode } from '../network/NetworkProxyModels';
import { MachineInstructionsRuntime } from '../instructions/MachineInstructionsRuntime';
import { resolveInstructionsTarget } from '../instructions/MachineInstructionsModels';
import { AgentRuntime } from '../agent/AgentRuntime';
import { AgentAccountRuntime } from '../agent/AgentAccountRuntime';
import { AgentProviderModel } from '../agent/AgentProviderCatalog';
import { ChatMessage } from '../workspace/WorkbenchModels';
import { AgentContentBlock } from '../agent/AgentProtocol';
import { AgentAccountInfo, agentProviderModels, agentAccountModels } from '../agent/AgentAccount';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { supportsLocalProvider } from '../agent/local/LocalModelPolicy';
import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
import { HostProfile } from '../ssh/HostProfile';
import { PersistedWorkbench, TaskSession, ProjectProfile, isGlobalTask, newGlobalTask, newProjectTask } from '../workspace/WorkbenchModels';
import { renameTask, setTasksArchived, setTaskPinned } from '../workspace/WorkbenchManagement';
import { AppAppearance, AppTheme, AppAccent, validAppAppearance } from '../settings/AppAppearance';
import { TerminalPreferences, validTerminalPreferences } from '../settings/TerminalPreferences';
interface FindTarget { kind: string; id: string; name: string; hostId?: string; projectId?: string; directory?: string; status?: string; sessionId?: string; sourceSessionId?: string; }
interface TargetSummary { id: string; name: string; }
interface HostSummary { id: string; name: string; hostname: string; port: number; username: string; }
interface ProjectSummary { id: string; name: string; archivedSessionCount: number; hostId?: string; directory?: string; }
interface SessionSummary { id: string; title: string; scope: string; projectId?: string; hostId?: string; status: string; archived: boolean; deletionStage?: string; pinned: boolean; messageCount: number; }
interface ToolSummary { name?: string; status?: string; output?: string; }
interface MessageSummary { role: string; text: string; status?: string; tools?: ToolSummary[]; }
interface AccountSummary { id: string; provider: string; baseUrl: string; localSupported: boolean; modelCount: number; models?: AgentProviderModel[]; nextOffset?: number; }
export interface ApplicationContext {
  prepareFeedback?: (message: string, taskId: string) => string;
  jobs?: ApplicationJobOperations;
  localFiles?: (name: string, args: AppToolArgs) => Promise<string>;
  snapshot: () => PersistedWorkbench;
  commit: (base: PersistedWorkbench, state: PersistedWorkbench) => Promise<void>;
  ready: () => boolean;
  regenerateTitle?: (sessionId: string) => Promise<string>;
  appearance: () => AppAppearance;
  saveAppearance: (value: AppAppearance) => void;
  terminal: () => TerminalPreferences;
  saveTerminal: (value: TerminalPreferences) => void;
}
/** Both UI and tools use the same domain functions and runtimes, with explicit IDs. */
export class ApplicationService {
  private context: ApplicationContext;
  private archiveInputGuard: (id: string) => void = (): void => {};
  constructor(context: ApplicationContext) { this.context = context; }
  setArchiveInputGuard(guard: (id: string) => void): void { this.archiveInputGuard = guard; }
  private pluginResult(result: PluginOperationResult): string {
    if (!result.applied) throw new Error(result.errorCode + ': ' + result.message);
    return JSON.stringify(result);
  }
  private text(value: string | undefined, label: string, max: number = 100): string {
    if (typeof value !== 'string' || !value.trim() || value.length > max || /[\u0000]/.test(value)) throw new Error(label + '无效');
    return value.trim();
  }
  private task(args: AppToolArgs): TaskSession {
    const id = this.text(args.sessionId, '会话 ID');
    if (sessionDeletionPending(id)) throw new Error('此会话正在删除，请稍后重试');
    const task = this.context.snapshot().tasks.find((value: TaskSession) => value.id === id);
    if (!task) throw new Error('指定会话不存在，请先列出会话');
    if (task.deletion) throw new Error('此会话删除未完成，请继续清理');
    return task;
  }
  private writable(): void { if (!this.context.ready()) throw new Error('工作台尚未就绪'); }
  private idle(task: TaskSession): void {
    const view = isGlobalTask(task) ? LocalAgentRuntime.manager().view(task.id) : AgentRuntime.manager().view(task.id);
    if (task.status === 'running' || view.busy || view.snapshot?.activeRunId) throw new Error('指定会话正在运行，请结束后再修改');
  }
  async archiveSessions(ids: string[], archived: boolean): Promise<void> {
    this.writable();
    const state = this.context.snapshot();
    for (const id of ids) {
      const task = state.tasks.find((value: TaskSession) => value.id === id);
      if (!task) throw new Error('所选会话已不存在，请刷新后重试');
      if (sessionDeletionPending(id, task)) throw new Error('此会话删除未完成，请继续清理');
      if (archived) {
        this.archiveInputGuard(id);
        this.idle(task);
        if (isGlobalTask(task)) LocalAgentRuntime.manager().assertCanForget(task.id);
        else AgentRuntime.manager().assertCanArchive(task.id);
      }
    }
    await this.context.commit(state, setTasksArchived(state, ids, archived));
  }
  private host(task: TaskSession): HostProfile {
    if (isGlobalTask(task)) throw new Error('全局会话不绑定机器，请指定项目会话');
    const state = this.context.snapshot();
    const project = state.projects.find((p: ProjectProfile) => p.id === task.projectId);
    const host = state.hosts.find((h: HostProfile) => h.id === task.hostId);
    if (task.archived || !project || !host || host.removed) throw new Error('指定项目或连接不可用');
    return host;
  }
  async execute(name: string, args: AppToolArgs, sourceId: string, operationId: string = ''): Promise<string> {
    validateCapabilityArgs(name, args);
    this.writable();
    if (name === 'prepare_feedback') {
      if (!this.context.prepareFeedback) throw new Error('反馈服务尚未就绪');
      const taskId = args.sessionId ? this.task(args).id : sourceId;
      return this.context.prepareFeedback(this.text(args.content, '反馈描述', 1800), taskId);
    }
    if (['list_directory', 'read_file', 'write_file', 'edit_file', 'create_directory', 'search_files'].includes(name)) {
      if (!this.context.localFiles) throw new Error('手机工作区尚未就绪');
      return this.context.localFiles(name, args);
    }
    if(name==='discover_tools')return discoverTools(args);
    if (name === 'discover_plugin_tools') return JSON.stringify({ targetId: args.targetId, pluginId: args.pluginId,
      tools: await CuratedPluginRuntime.tools(args.pluginId!, args.targetId!, sourceId) });
    if (name === 'call_plugin_tool') return JSON.stringify(await CuratedPluginRuntime.call(args.pluginId!, args.targetId!, sourceId, args.toolName!, args.argumentsJson!, operationId));
    if (name === 'read_plugin_tool') return JSON.stringify(await CuratedPluginRuntime.read(args.targetId!, sourceId, args.jobId!));
    if(name==='list_mcp_servers')return JSON.stringify(await McpService.manager().list());
    if(name==='configure_mcp_server') {
      await McpService.manager().save({id:args.serverId,name:args.name!,url:args.url!,enabled:args.enabled!,revision:args.expectedRevision});
      return JSON.stringify({saved:true,message:'已保存；新配置从下一次全局任务生效。'});
    }
    if(['remote_exec','delegate_session','send_message','read_job','wait_jobs','cancel_job'].includes(name)){if(!this.context.jobs)throw new Error('任务服务尚未就绪');return this.context.jobs.execute(name,args,sourceId,operationId);}
    const base = this.context.snapshot();
    const state = this.context.snapshot();
    if(name==='find_targets') {
      const kind=args.kind??'all',query=(args.query??'').trim().toLowerCase();
      const matches=(value: string): boolean => !query||value.toLowerCase().includes(query);
      const targets: FindTarget[]=[];
      if(kind==='hosts'||kind==='all')state.hosts.filter((host: HostProfile): boolean=>!host.removed&&(!args.hostId||host.id===args.hostId)&&matches(host.name+' '+host.hostname)).forEach((host: HostProfile): void=>{targets.push({kind:'host',id:host.id,name:host.name});});
      if(kind==='projects'||kind==='all')state.projects.filter((project: ProjectProfile): boolean=>(args.archived!==true)&&(!args.projectId||project.id===args.projectId)&&project.locations.some(l=>!l.retired&&(!args.hostId||l.hostId===args.hostId))&&matches(project.name+' '+(project.locations[0]?.directory??''))).forEach((project: ProjectProfile): void=>{targets.push({kind:'project',id:project.id,name:project.name,hostId:project.locations[0]?.hostId,directory:project.locations[0]?.directory});});
      if(kind==='sessions'||kind==='all')state.tasks.filter((task: TaskSession): boolean=>(args.archived===undefined?!task.archived:(task.archived===true)===args.archived)&&(!args.projectId||task.projectId===args.projectId)&&(!args.hostId||task.hostId===args.hostId)&&matches(task.title)).forEach((task: TaskSession): void=>{targets.push({kind:'session',id:task.id,name:task.title,hostId:task.hostId,projectId:task.projectId,status:task.status});});
      if(kind==='jobs')this.context.jobs?.list().filter(job=>(!args.hostId||job.hostId===args.hostId)&&(!args.projectId||job.projectId===args.projectId)&&matches(job.id+' '+job.kind+' '+job.status)).forEach(job=>{targets.push({kind:'job',id:job.id,name:job.kind,hostId:job.hostId,projectId:job.projectId,sessionId:job.sessionId,sourceSessionId:job.sourceId,status:job.status});});
      const offset=args.offset??0,limit=args.limit??30;
      return JSON.stringify({targets:targets.slice(offset,offset+limit),nextOffset:offset+limit<targets.length?offset+limit:undefined,total:targets.length});
    }
    if (name === 'list_hosts') return JSON.stringify(state.hosts.filter((h: HostProfile) => !h.removed).map((h: HostProfile): HostSummary =>
      ({ id: h.id, name: h.name, hostname: h.hostname, port: h.port, username: h.username })));
    if (name === 'list_projects') return JSON.stringify(state.projects.map((p: ProjectProfile): ProjectSummary =>
      ({ id: p.id, name: p.name, archivedSessionCount: state.tasks.filter((task: TaskSession) => task.projectId === p.id && task.archived).length,
        hostId: p.locations[0]?.hostId, directory: p.locations[0]?.directory })));
    if (name === 'list_sessions') return JSON.stringify(state.tasks.filter((t: TaskSession) => (!args.projectId || t.projectId === args.projectId) &&
      (args.archived === undefined || (t.archived === true) === args.archived) &&
      (args.pinned === undefined || (t.pinned === true) === args.pinned)).slice(0, Math.max(1, Math.min(100, args.limit ?? 50))).map((t: TaskSession): SessionSummary =>
      ({ id: t.id, title: t.title, scope: isGlobalTask(t) ? 'global' : 'project', projectId: t.projectId || undefined,
        hostId: t.hostId || undefined, status: t.status, archived: t.archived === true, deletionStage: t.deletion?.stage, pinned: t.pinned === true, messageCount: t.messages.length })));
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
        const models = agentAccountModels(a).filter((m: AgentProviderModel) => !query || (m.id + ' ' + m.name).toLowerCase().includes(query));
        return { id: a.id, provider: a.provider, baseUrl: a.baseUrl, localSupported: supportsLocalProvider(a.provider), modelCount: models.length,
          models: args.accountId ? models.slice(offset, offset + limit) : undefined,
          nextOffset: args.accountId && offset + limit < models.length ? offset + limit : undefined };
      }));
    }
    if (name === 'list_plugins') {
      const targets: TargetSummary[] = [{ id: 'local', name: '此手机' }];
      state.hosts.filter((host: HostProfile) => !host.removed).forEach((host: HostProfile) => { targets.push({ id: host.id, name: host.name }); });
      if (args.targetId) {
        const available = (await PluginService.list()).filter((plugin) => plugin.targets.some((target) => target.targetId === args.targetId));
        if (available.length === 0) throw new Error('找不到指定配置位置');
        return JSON.stringify(await Promise.all(available.map((plugin) => PluginService.get(plugin.id, args.targetId!))));
      }
      return JSON.stringify({ targets, plugins: await PluginService.list() });
    }
    if (name === 'regenerate_session_title') {
      const task = this.task(args); this.idle(task);
      if (!this.context.regenerateTitle) throw new Error('自动命名尚未就绪');
      return JSON.stringify({ sessionId: task.id, title: await this.context.regenerateTitle(task.id) });
    }
    if (name === 'get_plugin_config') return JSON.stringify(await PluginService.get(args.pluginId!, args.targetId!));
    if (name === 'configure_plugin') {
      const patch: NetworkProxyPatch = { enabled: args.enabled, mode: args.mode as NetworkProxyMode,
        subscriptionUrl: args.subscriptionUrl, subscriptionContent: args.subscriptionContent, reuseLocalSubscription: args.reuseLocalSubscription };
      return this.pluginResult(await PluginService.configure(args.pluginId!, args.targetId!, patch, args.expectedRevision));
    }
    if (name === 'update_plugin_subscription') return this.pluginResult(await PluginService.update(args.pluginId!, args.targetId!, args.expectedRevision));
    if (name === 'select_plugin_node') return this.pluginResult(await PluginService.selectNode(args.pluginId!, args.targetId!, args.node!, args.expectedRevision));
    if (name === 'test_plugin_connection') return this.pluginResult(await PluginService.test(args.pluginId!, args.targetId!));
    if (name === 'read_machine_instructions' || name === 'write_machine_instructions') {
      const target = resolveInstructionsTarget(state.hosts, args.targetId!);
      return JSON.stringify(name === 'read_machine_instructions' ? await MachineInstructionsRuntime.read(target) :
        await MachineInstructionsRuntime.write(target, args.content!, args.expectedRevision!));
    }
    if (name === 'get_settings') return JSON.stringify({ appearance: this.context.appearance(), terminal: this.context.terminal() });
    this.writable();
    if (name === 'create_project') {
      if(!this.context.jobs)throw new Error('目录验证服务尚未就绪');
      const directory=this.text(args.directory,'工作目录',4096);if(!directory.startsWith('/'))throw new Error('请使用绝对路径');
      return this.context.jobs.verifyProject(this.text(args.hostId,'机器 ID'),directory,this.text(args.title,'项目名称',80));
    }
    if (name === 'create_session') {
      let task: TaskSession;
      if (!args.projectId) task = newGlobalTask();
      else {
        const project = state.projects.find((p: ProjectProfile) => p.id === args.projectId);
        const location = project?.locations.find(l => !l.retired);
        const host = state.hosts.find((h: HostProfile) => h.id === location?.hostId && !h.removed);
        if (!project || !location || !host) throw new Error('指定项目不存在或连接已移除');
        task = newProjectTask(project, location, host, '新会话');
      }
      if (args.title) { task.title = this.text(args.title, '会话名称', 80); task.titleSource = 'manual'; }
      state.tasks = [task].concat(state.tasks); await this.context.commit(base, state);
      if (isGlobalTask(task)) LocalAgentRuntime.manager().open(task);
      return JSON.stringify({ sessionId: task.id, scope: isGlobalTask(task) ? 'global' : 'project', draft: true });
    }
    if (name === 'rename_session') {
      const task = this.task(args);
      await this.context.commit(base, renameTask(state, task.id, this.text(args.title, '会话名称', 80))); return '会话已重命名';
    }
    if (name === 'archive_session') {
      const task = this.task(args);
      if (typeof args.archived !== 'boolean') throw new Error('请明确指定是否归档');
      // Recovery only makes history visible; an old running snapshot must not block it.
      await this.archiveSessions([task.id], args.archived); return args.archived ? '会话已归档，历史保留' : '会话已恢复';
    }
    if (name === 'pin_session') {
      const task = this.task(args);
      if (typeof args.pinned !== 'boolean') throw new Error('请明确指定是否置顶');
      await this.context.commit(base, setTaskPinned(state, task.id, args.pinned)); return args.pinned ? '会话已置顶' : '已取消置顶';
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
      const saved = this.context.appearance(); const terminal = this.context.terminal();
      const appearance: AppAppearance = { theme: (args.theme ?? saved.theme) as AppTheme, accent: (args.accent ?? saved.accent) as AppAccent, fontSize: args.fontSize ?? saved.fontSize };
      const nextTerminal: TerminalPreferences = { fontId: terminal.fontId, fontSize: args.terminalFontSize ?? terminal.fontSize };
      if (!validAppAppearance(appearance) || !validTerminalPreferences(nextTerminal)) throw new Error('外观或字号参数无效');
      if (args.terminalFontSize !== undefined) this.context.saveTerminal(nextTerminal);
      try { this.context.saveAppearance(appearance); } catch (error) { this.context.saveTerminal(terminal); throw error as Error; }
      return JSON.stringify({ appearance, terminal: nextTerminal });
    }
    throw new Error('不支持的 App 工具');
  }
}
