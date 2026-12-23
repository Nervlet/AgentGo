import { AppIdentityRuntime } from '../identity/AppIdentityRuntime';
import { modelChoiceAvailable, requireAvailableModel } from './AgentProviderPolicy';
import { AgentModelPreferences } from './AgentModelPreferences';
import { accountForModel, modelForAccount, validModelChoice } from './AgentModelChoice';
import { remoteErrorMessage, remoteAuthoredMessage } from './RemoteAgentMessages';
import { AgentErrorKind, AgentSignInRequiredError, agentErrorKind } from './AgentErrorKind';
import { OAuthAuthorizationError } from './oauth/CodexOAuth';
import { agentSupportsFastMode } from './AgentAccount';
import { localized } from '../../shared/i18n/Localization';
import { validAgentWorkspace } from './AgentWorkspace';
import { NetworkProxyRemote } from '../network/NetworkProxyRemote';
import { AgentTurnChanges, AgentFileChange } from './AgentProtocol';
import { validAgentTurnChanges } from './AgentState';
import { sessionDeletionPending } from '../workspace/SessionDeletion';
import { attachmentPrompt, attachmentTarget, attachmentImageInputs } from '../workspace/TaskAttachment';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostProfile } from '../ssh/HostProfile';
import { TaskSession } from '../workspace/WorkbenchModels';
import { AgentProvider, AgentAccountInfo, AgentAccountValidation, validAgentProvider, agentSupportsValidation, agentProviderModels, agentAccountModels, defaultAgentModel, agentSessionModelId, agentThinkingLevels, agentModelThinkingLevel } from './AgentAccount';
import { AgentCredential, AgentEvent, AgentSnapshot, AgentModel, AgentImageInput, AgentResult, AgentParams, AgentQueuedMessage, AgentQueueMode, AgentUsage, AgentActivity, AgentResource, AgentDetail, AgentNavigation, AgentNavigationEntry } from './AgentProtocol';
import { applyAgentEvent, mergeAgentHistory, validAgentMessage, validAgentQueue, validAgentUsage, validAgentActivity, validAgentHistory, validAgentToolDiff, copyAgentQueue, validAgentResources, validAgentNavigation } from './AgentState';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { nativeSshDataTransport } from '../ssh/SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentAccountRuntime } from './AgentAccountRuntime';
import { SshExecChannel } from '../ssh/SshExecChannel';
import { RemoteBootstrap, RemoteInstallation, REMOTE_INSTALLATION_MISSING_SENTINEL, REMOTE_INSTALLATION_MISSING_EXIT_CODE,
  REMOTE_SERVICE_MISSING_SENTINEL, REMOTE_SERVICE_MISSING_EXIT_CODE } from './RemoteBootstrap';
import { RemoteInstallationCache, remoteInstallationKey } from './RemoteInstallationCache';
import { RemoteRuntimeUpdates, RuntimeUpdateProgress, RuntimeUpdateView } from './RemoteRuntimeUpdates';
import { AgentRpcClient, AgentRemoteError } from './AgentRpcClient';
import { AGENT_API_VERSION, AgentHandshakeError, requireCompatibleAgent } from './AgentHandshake';
import { connectRemoteAgent } from './RemoteAgentConnection';
import { AgentSessionCache, PendingAgentRun, PendingAgentControl } from './AgentSessionCache';
import { SideChatTurn } from './AgentProtocol';
import { LocalBrowserContinuation, LocalBrowserRequest, LocalBrowserResult, LocalBrowserRuntime, localArkWebHost } from '../browser/LocalBrowserRuntime';
export interface AgentView {
  taskId: string; connected: boolean; busy: boolean; status: string; error: string; accountId: string; modelId: string; thinkingLevel: string; fastMode?: boolean;
  /** Host/transport/setup failure only; run failures belong to their transcript turn. */
  connectionError?: string;
  /** How the chat error strip presents `error`; absent values keep the connection treatment. */
  errorKind?: AgentErrorKind;
  snapshot?: AgentSnapshot; acceptedEditEntryId?: string; acceptedPrompt?: string; sshState: SshConnectionState; tools: string[]; capabilities: string[];
  model?: AgentModel;
  queue: AgentQueuedMessage[]; usage?: AgentUsage; activity?: AgentActivity; forkDraft?: string;
  /** Public lifecycle flags; never infer these from translated status/error strings. */
  synchronizing?: boolean; connectionBusy?: boolean; pendingOperation?: boolean; paused?: boolean;
  /** First-time or upgraded runtime installation, which can take minutes and reports its own progress. */
  remoteSetup?: boolean;
  runtimeUpdate?: RuntimeUpdateView;
}
export type AgentViewListener = (view: AgentView) => void;
class RemoteInstallationMissingError extends Error {}
class ManagedAgent {
  taskId: string = '';
  target: string = '';
  automaticTarget: string = '';
  /** One native connection attempt may use several SSH channels. Never persist this override. */
  attemptPassword: string = '';
  automaticFailures: number = 0;
  automaticRetryAt: number = 0;
  automaticPaused: boolean = false;
  reconnectGeneration: number = -1;
  backgroundPaused: boolean = false;
  hostId: string = '';
  sourceTask?: TaskSession;
  connectionHost?: HostProfile;
  generation: number = 0;
  sending: boolean = false;
  acceptedPrompt: string = '';
  acceptedEditEntryId?: string;
  forkDraft?: string;
  connected: boolean = false;
  updating: boolean = false;
  busy: boolean = false;
  statusResource?: Resource = $r('app.string.agent_agent_not_connected_131');
  status: string = '';
  error: string = '';
  errorResource?: Resource;
  errorCode: string = '';
  errorKind: AgentErrorKind = 'connection';
  accountId: string = '';
  modelId: string = '';
  thinkingLevel: string = '';
  fastMode: boolean = false;
  snapshot?: AgentSnapshot;
  sshState: SshConnectionState = { phase: 'idle', message: localized($r('app.string.agent_not_connected_132')), fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  tools: string[] = [];
  capabilities: string[] = [];
  channel?: SshExecChannel;
  rpc?: AgentRpcClient;
  connecting?: Promise<void>;
  cancelConnecting?: () => void;
  resuming?: Promise<void>;
  synchronizing: boolean = false;
  stateUncertain: boolean = false;
  restoring: boolean = false;
  restorationEvents: AgentEvent[] = [];
  restorationBytes: number = 0;
  restorationError: string = '';
  browserRequestId?: string;
  browserContinuation?: LocalBrowserContinuation;
}
export class AgentRuntime {
  private static current?: AgentRuntime;
  private static active: boolean = true;
  private foregroundActive: boolean = AgentRuntime.active;
  private foregroundEpoch: number = 0;
  private context: common.UIAbilityContext;
  private sessions: Map<string, ManagedAgent> = new Map<string, ManagedAgent>();
  private cache: AgentSessionCache;
  private installations: RemoteInstallationCache;
  private listeners: Set<AgentViewListener> = new Set<AgentViewListener>();
  private trust: KnownHostsStore;
  private constructor(context: common.UIAbilityContext) {
    this.context = context; this.cache = new AgentSessionCache(context); this.trust = new KnownHostsStore(context);
    this.installations = new RemoteInstallationCache(context);
    RemoteRuntimeUpdates.configure((progress: RuntimeUpdateProgress) =>
      new NetworkProxyRemote(context, (): void => {}, 'maintenance.idle', 'runtime-update', false, progress));
    RemoteRuntimeUpdates.subscribe((key: string, completed: boolean): void => {
      this.sessions.forEach((session: ManagedAgent) => {
        const host = session.connectionHost;
        if (!host || remoteInstallationKey(host) !== key) return;
        this.publish(session);
        if (completed && !session.connected) this.reconnectTransport(session, session.generation, true);
      });
    });
  }
  static configure(context: common.UIAbilityContext): void {
    AgentAccountRuntime.configure(context);
    if (!AgentRuntime.current) AgentRuntime.current = new AgentRuntime(context);
  }
  static foreground(active: boolean): void {
    AgentRuntime.active = active; AgentRuntime.current?.setForeground(active);
  }
  static revokeBrowserAccess(keepDesktopContinuations: boolean = false): void {
    const runtime = AgentRuntime.current;
    runtime?.sessions.forEach((session: ManagedAgent) => {
      if (!keepDesktopContinuations || session.browserContinuation?.current(session.hostId, session.taskId) !== true) {
        runtime.clearBrowser(session);
      }
    });
  }
  private clearBrowser(session: ManagedAgent): void {
    const tracked = !!session.browserContinuation;
    session.browserRequestId = undefined;
    session.browserContinuation = undefined;
    if (tracked) LocalBrowserRuntime.trackRemoteTurn(session.taskId, false);
  }
  private setForeground(active: boolean): void {
    this.foregroundActive = active;
    if (active) return;
    this.foregroundEpoch += 1;
    this.sessions.forEach((session: ManagedAgent) => {
      this.clearBrowser(session);
      if (!session.connecting || session.connected) return;
      const state = session.sshState;
      // Human trust/credential decisions remain pending; lifecycle interruption is not one.
      if (state.requiresInteraction === true && (state.phase === 'verify' || state.phase === 'auth')) return;
      this.pauseConnection(session);
    });
  }
  private pauseConnection(session: ManagedAgent): void {
    const generation = session.generation; session.generation += 1;
    session.backgroundPaused = true; session.connected = false; session.attemptPassword = '';
    session.cancelConnecting?.(); session.cancelConnecting = undefined;
    session.connecting = undefined; session.resuming = undefined; session.synchronizing = false;
    session.restoring = false; session.restorationEvents = []; session.restorationBytes = 0; session.restorationError = '';
    this.releaseChannel(session); session.busy = false;
    this.setStatus(session, $r('app.string.agent_setup_paused_it_will_continue_when_you_return_to_133')); this.setError(session, '');
    session.sshState = { phase: 'closed', message: session.status, fingerprint: '', previousFingerprint: '',
      keyType: '', generation: session.generation, requiresInteraction: false };
    this.timing(generation, 'background-pause', 0); this.publish(session);
  }
  static manager(): AgentRuntime {
    if (!AgentRuntime.current) throw new Error(localized($r('app.string.agent_agent_is_not_initialized_134'))); return AgentRuntime.current;
  }
  private session(taskId: string): ManagedAgent {
    let session = this.sessions.get(taskId);
    if (!session) {
      session = new ManagedAgent(); session.taskId = taskId;
      try {
        const saved = this.cache.get(taskId);
        session.forkDraft = saved.forkDraft;
        session.accountId = saved.pending?.accountId ?? saved.accountId;
        session.modelId = saved.pending?.model.modelId ?? saved.modelId ?? '';
        session.thinkingLevel = saved.pending ? (saved.pending.model.thinkingLevel ?? '') : (saved.thinkingLevel ?? '');
        session.fastMode = (saved.pending ? saved.pending.model.fastMode : saved.fastMode) === true;
      } catch (error) { this.setError(session, error as Error); }
      this.sessions.set(taskId, session);
    }
    return session;
  }
  view(taskId: string): AgentView {
    const session = this.session(taskId);
    const selected = (session.snapshot?.activeRunId ? session.snapshot?.activeModel : undefined) ?? session.snapshot?.model;
    const allowed = !selected || modelChoiceAvailable(selected);
    const model = allowed ? selected : undefined;
    return { taskId, model, connected: session.connected, busy: session.busy || session.sending,
      status: session.statusResource ? localized(session.statusResource) : session.status,
      error: this.errorMessage(session) || remoteErrorMessage(session.snapshot?.lastError?.code ?? '', session.snapshot?.lastError?.message ?? ''), connectionError: this.errorMessage(session),
      errorKind: session.errorKind, accountId: allowed ? session.accountId : '', modelId: allowed ? model?.modelId ?? session.modelId : '',
      thinkingLevel: model ? agentModelThinkingLevel(model.provider as AgentProvider, model.modelId, model.thinkingLevel) : session.thinkingLevel,
      fastMode: model ? model.fastMode === true : session.fastMode, acceptedEditEntryId: session.acceptedEditEntryId, acceptedPrompt: session.acceptedPrompt || undefined, snapshot: session.snapshot, sshState: session.sshState, tools: session.tools, capabilities: session.capabilities.slice(),
      queue: this.queueView(session), usage: session.snapshot?.usage, activity: session.snapshot?.activity, forkDraft: session.forkDraft,
      synchronizing: !!session.resuming || session.restoring || session.synchronizing || session.stateUncertain,
      connectionBusy: !!session.resuming || session.restoring || session.synchronizing || (!session.connected && session.busy),
      remoteSetup: !session.connected && session.busy && (session.updating || (!session.statusResource && !!session.status)),
      pendingOperation: this.hasPendingOperation(session), paused: session.backgroundPaused,
      runtimeUpdate: session.connectionHost ? RemoteRuntimeUpdates.view(session.connectionHost) : undefined };
  }
  private stalePending(pending: PendingAgentRun): boolean {
    const match = /^run-(\d{1,13})-\d+$/.exec(pending.requestId);
    if (!match) return false;
    const created = Number(match[1]);
    if (!Number.isSafeInteger(created) || created <= 0) return false;
    const createdAt = created < 1e12 ? created * 1000 : created;
    return Date.now() - createdAt > 60_000;
  }
  private hasPendingOperation(session: ManagedAgent): boolean {
    try { const record = this.cache.get(session.taskId); return !!(record.pending || record.control || record.fork); }
    catch (_) { return true; /* An unreadable operation journal is not evidence of an idle session. */ }
  }
  private queueView(session: ManagedAgent): AgentQueuedMessage[] {
    const queue = copyAgentQueue(session.snapshot?.queue);
    try {
      const pending = this.cache.get(session.taskId).control;
      if (pending?.kind === 'queue' && !queue.some((entry: AgentQueuedMessage) => entry.requestId === pending.requestId))
        queue.push({ requestId: pending.requestId, runId: pending.runId ?? '', mode: pending.mode ?? 'followUp',
          prompt: pending.prompt, images: pending.images?.map((image: AgentImageInput): AgentImageInput => ({ path: image.path, mimeType: image.mimeType })), status: session.sending ? 'sending' : 'unknown', error: session.sending ? undefined : localized($r('app.string.agent_send_result_is_unconfirmed_reconnect_to_sync_135')) });
    } catch (_) {}
    return queue;
  }
  subscribe(listener: AgentViewListener): void { this.listeners.add(listener); }
  unsubscribe(listener: AgentViewListener): void { this.listeners.delete(listener); }
  private publish(session: ManagedAgent): void {
    const view = this.view(session.taskId); session.acceptedPrompt = ''; session.acceptedEditEntryId = undefined; this.listeners.forEach((listener: AgentViewListener) => listener(view));
  }
  isEnabled(taskId: string): boolean { try { return this.cache.get(taskId).enabled; } catch (_) { return false; } }
  rememberSyncSession(taskId: string): void {
    const record = this.cache.get(taskId);
    if (!record.enabled) { record.enabled = true; this.cache.put(record); }
  }
  cancelTitle(taskId: string): void {
    const session = this.sessions.get(taskId);
    if (session?.connected && session.rpc && session.capabilities.includes('session.title'))
      session.rpc.request('session.title.cancel', { sessionId: taskId }).catch(() => {});
  }
  cancelPromptSuggestion(taskId: string): void {
    const session = this.sessions.get(taskId);
    if (session?.connected && session.rpc && session.capabilities.includes('session.suggestion'))
      session.rpc.request('session.suggestion.cancel', { sessionId: taskId }).catch(() => {});
  }
  cancelSideChat(taskId: string, requestId: string): void {
    const session = this.sessions.get(taskId);
    session?.rpc?.request('session.side.cancel', { sessionId: taskId, requestId }).catch(() => {});
  }
  async askSideChat(task: TaskSession, requestId: string, prompt: string, sideTurns: SideChatTurn[], current: () => boolean): Promise<string | null> {
    const identity = AppIdentityRuntime.access();
    const session = this.sessions.get(task.id);
    if (!session?.connected || !session.rpc || !session.capabilities.includes('session.side') || sessionDeletionPending(task.id)) return null;
    const rpc = session.rpc;
    const generation = session.generation;
    const choice = session.snapshot?.model;
    const modelId = session.modelId;
    const accountId = session.accountId;
    const accounts = await AgentAccountRuntime.store().list();
    const account = choice ? accountForModel(accounts, choice) : accounts.find((item: AgentAccountInfo) => item.id === accountId);
    if (!account || !current()) return null;
    const credential = await this.connectionCredential(session, account);
    try {
      if (!current() || generation !== session.generation || rpc !== session.rpc || !session.connected) return null;
      identity();
      const model = choice ?? modelForAccount(account, agentSessionModelId(account, modelId));
      const result = await rpc.request('session.side.ask', { sessionId: task.id, requestId, prompt, sideTurns, model, credential }, 40000);
      return current() && rpc === session.rpc && generation === session.generation ? result.sideAnswer ?? null : null;
    } finally { credential.apiKey = ''; }
  }
  async syncTitle(task: TaskSession): Promise<void> {
    const session = this.sessions.get(task.id);
    if (!session?.connected || !session.rpc || !session.capabilities.includes('session.title') || sessionDeletionPending(task.id)) return;
    await session.rpc.request('session.title.set', { sessionId: task.id, title: task.title, titleRevision: task.titleRevision ?? 0 });
  }
  generateTitle(task: TaskSession): Promise<string | null> { return this.generateAuxiliaryText(task); }
  generatePromptSuggestion(task: TaskSession, runId: string, current: () => boolean): Promise<string | null> {
    return this.generateAuxiliaryText(task, runId, current);
  }
  private async generateAuxiliaryText(task: TaskSession, runId?: string, current: () => boolean = (): boolean => true): Promise<string | null> {
    const identity = AppIdentityRuntime.access();
    const session = this.sessions.get(task.id);
    const capability = runId ? 'session.suggestion' : 'session.title';
    if (!session?.connected || !session.rpc || !session.capabilities.includes(capability)) throw new Error(localized($r('app.string.agent_connect_a_remote_agent_that_supports_automatic_naming_first_136')));
    if (session.busy || session.sending || session.snapshot?.activeRunId || sessionDeletionPending(task.id)) throw new Error(localized($r('app.string.agent_wait_for_the_current_response_before_generating_a_title_137')));
    const generation = session.generation; const rpc = session.rpc;
    const accounts = await AgentAccountRuntime.store().list();
    const choice = session.snapshot?.model;
    const account = choice ? accountForModel(accounts, choice) : accounts.find((item: AgentAccountInfo) => item.id === session.accountId);
    if (!account) throw new Error(localized($r('app.string.agent_select_a_model_service_first_138')));
    let credential: AgentCredential | undefined;
    try {
      credential = await this.connectionCredential(session, account);
      if (!current() || session.generation !== generation || session.rpc !== rpc || session.snapshot?.activeRunId) return null;
      identity();
      const result = await rpc.request(capability + '.generate', { sessionId: task.id, runId,
        model: choice ?? modelForAccount(account, agentSessionModelId(account, session.modelId)), credential }, runId ? 12000 : 25000);
      if (!current() || session.generation !== generation || session.rpc !== rpc) return null;
      return (runId ? result.suggestion : result.title) ?? null;
    } finally { if (credential) credential.apiKey = ''; }
  }
  async selectModel(taskId: string, accountId: string, modelId: string, thinkingLevel?: string, fastMode?: boolean): Promise<void> {
    const session = this.session(taskId);
    if (session.busy || session.sending || session.snapshot?.activeRunId) throw new Error(localized($r('app.string.agent_a_task_is_running_wait_for_it_to_finish_139')));
    const generation = session.generation;
    const rpc = session.rpc;
    const modelRevision = session.snapshot?.modelRevision ?? 0;
    const preferred = session.snapshot?.model;
    session.busy = true; this.publish(session);
    try {
      const account = (await AgentAccountRuntime.store().list()).find((item: AgentAccountInfo) => item.id === accountId);
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (!account) throw new Error(localized($r('app.string.agent_this_provider_configuration_was_removed_configure_it_again_or_140')));
      if (!validAgentProvider(account.provider)) throw new Error(localized($r('app.string.agent_this_model_provider_is_not_supported_yet_select_a_141')));
      if (!agentAccountModels(account).some((item) => item.id === modelId)) throw new Error(localized($r('app.string.agent_this_provider_does_not_support_the_selected_model_select_142')));
      if (thinkingLevel !== undefined && !agentThinkingLevels(account.provider, modelId).includes(thinkingLevel))
        throw new Error(localized($r('app.string.agent_this_model_does_not_support_the_selected_reasoning_level_143')));
      const level = agentModelThinkingLevel(account.provider, modelId, thinkingLevel ?? preferred?.thinkingLevel ?? session.thinkingLevel);
      const fast = agentSupportsFastMode(account.provider, modelId) && (fastMode ?? preferred?.fastMode ?? session.fastMode);
      const record = this.cache.get(taskId);
      if (record.control) throw new Error(localized($r('app.string.agent_confirm_or_cancel_pending_operations_before_switching_models_144')));
      if (record.pending) {
        if (!session.connected || !session.rpc) throw new Error(localized($r('app.string.agent_reconnect_to_check_whether_the_last_message_was_accepted_145')));
        const result = await session.rpc.request('run.lookup', { sessionId: taskId, requestId: record.pending.requestId });
        if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
        if (result.accepted === true) { session.acceptedEditEntryId = record.pending.replaceEntryId; session.acceptedPrompt = record.pending.preserveDraft ? '' : record.pending.prompt; }
        else if (result.accepted !== false) throw new Error(localized($r('app.string.agent_the_remote_agent_could_not_confirm_the_last_send_146')));
        record.pending = undefined; this.cache.put(record);
        if (result.accepted === true) await this.synchronize(session);
      }
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (record.enabled && !session.connected) throw new Error(localized($r('app.string.agent_connect_before_model_change')));
      if (session.snapshot?.activeRunId) throw new Error(localized($r('app.string.agent_a_message_is_running_remotely_wait_for_it_to_147')));
      if (session.connected && session.rpc) {
        this.requireCapability(session, 'session.model');
        try {
          const result = await session.rpc.request('session.model.set', { sessionId: taskId,
            modelRevision, model: modelForAccount(account, modelId, level, fast) });
          if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
          if (!result.snapshot) throw new Error(localized($r('app.string.agent_invalid_shared_model')));
          this.acceptSnapshot(session, result.snapshot);
        } catch (error) {
          if ((error as AgentRemoteError).code === 'MODEL_CONFLICT' && session.generation === generation && session.rpc === rpc)
            await this.synchronize(session).catch(() => {});
          throw error as Error;
        }
      } else if (session.snapshot) throw new Error(localized($r('app.string.agent_connect_before_model_change')));
      const updated = this.cache.get(taskId);
      updated.accountId = accountId; updated.modelId = modelId; updated.thinkingLevel = level; updated.fastMode = fast; this.cache.put(updated);
      session.accountId = accountId; session.modelId = modelId; session.thinkingLevel = level; session.fastMode = fast;
    } finally { session.busy = false; this.publish(session); }
  }
  private channel(session: ManagedAgent, onData: (data: string) => void): SshExecChannel {
    const generation = session.generation;
    const channel = new SshExecChannel(nativeSshDataTransport(), this.trust, CredentialRuntime.connections(), (state: SshConnectionState) => {
      if (session.generation !== generation || session.channel !== channel) return;
      if (state.phase === 'auth' && session.sshState.phase === 'authenticating') session.attemptPassword = '';
      session.sshState = state;
      if (session.connected && (state.phase === 'error' || state.phase === 'closed')) {
        session.connected = false; this.setStatus(session, $r('app.string.agent_disconnected_148')); this.setError(session, '', $r('app.string.agent_remote_tasks_continue_after_your_phone_disconnects_reconnect_to_149'));
        session.rpc?.close(); this.reconnectTransport(session, generation);
      }
      this.publish(session);
    }, (data: string) => { if (session.generation === generation && session.channel === channel) onData(data); });
    if (session.attemptPassword) channel.setInitialPassword(session.attemptPassword);
    session.channel = channel; return channel;
  }
  /** A peer may update an idle service. Restore once without replaying a prompt or overriding explicit disconnect. */
  private reconnectTransport(session: ManagedAgent, generation: number, allowInitial: boolean = false): void {
    if (!this.foregroundActive || (!session.snapshot && !allowInitial) || session.reconnectGeneration === generation) return;
    session.reconnectGeneration = generation;
    const epoch = this.foregroundEpoch;
    setTimeout(() => {
      if (!this.foregroundActive || this.foregroundEpoch !== epoch || session.generation !== generation ||
        session.connected || session.connecting || session.resuming || session.busy || session.sending || session.automaticPaused) return;
      const task = session.sourceTask;
      const host = session.connectionHost;
      if (task && host && !sessionDeletionPending(task.id, task)) this.ensureConnected(task, host).catch(() => {});
    }, 500);
  }
  private target(task: TaskSession, host: HostProfile): string {
    return JSON.stringify([host.id, host.hostname, host.port, host.username, task.projectDirectory ?? task.directory]);
  }
  private automaticTarget(task: TaskSession, host: HostProfile): string {
    return JSON.stringify([this.target(task, host), host.authentication, host.credentialId]);
  }
  private prepareAutomaticTarget(session: ManagedAgent, target: string): void {
    if (session.automaticTarget === target) return;
    session.automaticTarget = target; session.automaticFailures = 0;
    session.automaticRetryAt = 0; session.automaticPaused = false;
  }
  private connectionFailed(session: ManagedAgent): void {
    session.automaticFailures += 1;
    session.automaticRetryAt = Date.now() + Math.min(60000, 5000 * Math.pow(2, Math.min(session.automaticFailures - 1, 4)));
  }
  /** Resume is reserved for entering a task or returning to the foreground, not ordinary view updates. */
  ensureConnected(task: TaskSession, host: HostProfile, resume: boolean = false): Promise<void> {
    const session = this.session(task.id); session.sourceTask = task; session.hostId = host.id;
    if (host.removed || (host.localEnvironment !== 'hishell' && !host.credentialId) || !this.foregroundActive ||
      (host.authentication !== 'password' && host.authentication !== 'privateKey')) return Promise.resolve();
    const connectionTarget = this.target(task, host);
    this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
    if (session.resuming && session.target === connectionTarget) return session.resuming;
    if (session.connected && session.target === connectionTarget)
      return resume ? this.resumeConnected(session, task, host) : Promise.resolve();
    // In particular, keep the existing channel while it waits for host trust or authentication.
    if (session.connecting && session.target === connectionTarget) return session.connecting;
    if (!resume && (session.automaticPaused || Date.now() < session.automaticRetryAt)) return Promise.resolve();
    session.automaticPaused = false;
    return this.connect(task, host);
  }
  private resumeConnected(session: ManagedAgent, task: TaskSession, host: HostProfile): Promise<void> {
    const generation = session.generation; const rpc = session.rpc;
    // A suspended socket can still look connected until its first foreground poll.
    // Keep the conversation visible while confirming it, then reconnect only once if it is stale.
    const operation = Promise.resolve().then(async (): Promise<void> => {
      try {
        if (!rpc) throw new Error(localized($r('app.string.agent_agent_connection_is_no_longer_valid_150')));
        const hello = await rpc.request('hello', { protocolVersion: 3, apiVersion: AGENT_API_VERSION }, 5000);
        requireCompatibleAgent(hello);
        if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
        // A healthy socket can still hold a stale tail when the final event was missed.
        // Explicit entry/foreground reads the current snapshot without submitting or resuming a run.
        await this.refreshStatus(session.taskId);
      } catch (error) {
        if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
        session.connected = false;
        await this.connect(task, host);
      }
    });
    session.resuming = operation; this.publish(session);
    operation.finally(() => {
      if (session.resuming === operation) { session.resuming = undefined; this.publish(session); }
    }).catch(() => {});
    return operation;
  }
  /** Saving a configured credential resumes only the task's waiting authentication, including later bootstrap channels. */
  savedHostUpdated(host: HostProfile): void {
    if (host.removed || !host.credentialId ||
      (host.authentication !== 'password' && host.authentication !== 'privateKey')) return;
    this.sessions.forEach((session: ManagedAgent) => {
      const task = session.sourceTask;
      if (session.hostId !== host.id || !task || session.connected) return;
      if (session.sshState.phase !== 'auth' || session.sshState.credentialBusy || !session.channel ||
        !session.connectionHost || session.target !== this.target(task, host)) return;
      session.connectionHost.authentication = host.authentication; session.connectionHost.credentialId = host.credentialId;
      this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
      session.channel.selectCredential(host.credentialId!, host.authentication);
    });
  }
  connect(task: TaskSession, host: HostProfile): Promise<void> {
    if (sessionDeletionPending(task.id, task)) return Promise.reject(new Error(localized($r('app.string.agent_this_session_is_being_deleted_153'))));
    const session = this.session(task.id); session.sourceTask = task; session.hostId = host.id;
    if (host.removed) { this.disconnect(task.id); return Promise.reject(new Error(localized($r('app.string.agent_select_an_available_ssh_connection_154')))); }
    if (!this.foregroundActive) return Promise.reject(new Error(localized($r('app.string.agent_return_to_the_app_to_connect_155'))));
    const target = this.target(task, host);
    this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
    try {
      const record = this.cache.get(task.id);
      const pending = record.pending ?? record.control ?? record.fork;
      if (pending && pending.target !== target) throw new Error(localized($r('app.string.agent_the_pending_request_belongs_to_the_previous_connection_restore_156')));
    } catch (error) {
      this.connectionFailed(session); this.setError(session, error as Error); this.publish(session);
      return Promise.reject(new Error(session.error));
    }
    if (session.target && session.target !== target) {
      this.disconnect(task.id); session.snapshot = undefined; session.tools = [];
      this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
    }
    session.target = target;
    session.automaticPaused = false; session.backgroundPaused = false;
    if (session.connected) return Promise.resolve();
    if (session.connecting) return session.connecting;
    const connectionHost: HostProfile = { id: host.id, name: host.name, hostname: host.hostname,
      port: host.port, username: host.username, authentication: host.authentication, credentialId: host.credentialId,
      localEnvironment: host.localEnvironment };
    session.connectionHost = connectionHost;
    // Install the shared promise before any status publish can re-enter ensureConnected.
    session.generation += 1; const generation = session.generation;
    let cancel: () => void = (): void => {};
    const cancellation = new Promise<void>((_resolve, reject) => { cancel = (): void => reject(new Error(localized($r('app.string.agent_connection_canceled_152')))); });
    session.cancelConnecting = cancel;
    const operation = Promise.race<void>([
      Promise.resolve().then(() => this.connectOnce(session, task, connectionHost, generation)), cancellation
    ]);
    session.connecting = operation;
    operation.finally(() => {
      if (session.connecting === operation) session.connecting = undefined;
      if (session.cancelConnecting === cancel) session.cancelConnecting = undefined;
    }).catch(() => {});
    return operation;
  }
  /** Fixed stage names and elapsed durations only: no hostnames, paths, prompts or credentials. */
  private timing(generation: number, stage: string, elapsed: number): void {
    try { hilog.info(0x0000, 'NervletAgentConnect', 'attempt=%{public}d stage=%{public}s elapsedMs=%{public}d',
      generation, stage, Math.max(0, elapsed)); } catch (_) { /* diagnostics must not affect a connection */ }
  }
  private async attachedRequest(session: ManagedAgent, method: string, params: AgentParams): Promise<AgentResult> {
    const channel = session.channel!; const rpc = session.rpc!;
    // A missing executable can close between native polls. Do not wait 45 seconds for a hello that cannot arrive.
    const ended = channel.done.then((result): AgentResult => {
      if ((result.exitCode === REMOTE_INSTALLATION_MISSING_EXIT_CODE && result.stderr.trim() === REMOTE_INSTALLATION_MISSING_SENTINEL) ||
        (result.exitCode === REMOTE_SERVICE_MISSING_EXIT_CODE && result.stderr.trim() === REMOTE_SERVICE_MISSING_SENTINEL))
        throw new RemoteInstallationMissingError(localized($r('app.string.agent_remote_components_are_missing_preparing_them_again_157')));
      throw new Error(localized($r('app.string.agent_channel_closed_code'), result.exitCode));
    });
    if (session.sshState.phase === 'closed' || session.sshState.phase === 'error') return await ended;
    const result = await Promise.race<AgentResult>([rpc.request(method, params), ended]);
    if (session.channel !== channel || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
    // Native polling delivers stdout before its closed/error state. The reply can resolve first
    // even though EOF is in the same poll; never mark that dead channel as connected.
    if (session.sshState.phase === 'closed' || session.sshState.phase === 'error') return await ended;
    return result;
  }
  private releaseChannel(session: ManagedAgent): void {
    const rpc = session.rpc; const channel = session.channel;
    // Detach ownership before closing: stale close callbacks must not publish into the next channel.
    session.rpc = undefined; session.channel = undefined;
    rpc?.close(); channel?.close();
  }
  private async connectOnce(session: ManagedAgent, task: TaskSession, host: HostProfile, generation: number): Promise<void> {
    if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
    session.busy = true; session.updating = false; this.setError(session, '');
    this.setStatus(session, session.snapshot ? $r('app.string.agent_restoring_agent_connection_159') : $r('app.string.agent_connecting_to_agent_160'));
    this.releaseChannel(session);
    session.restoring = true; session.restorationEvents = []; session.restorationBytes = 0; session.restorationError = '';
    const startedAt = Date.now(); let complete = false; this.publish(session);
    try {
      if (host.removed) throw new Error(localized($r('app.string.agent_select_an_available_ssh_connection_154')));
      const local = this.cache.get(task.id); local.enabled = true; this.cache.put(local);
      const bootstrap = new RemoteBootstrap(this.context, (onData: (data: string) => void): SshExecChannel => {
        if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152'))); return this.channel(session, onData);
      }, (message: string) => { if (session.generation === generation) { session.statusResource = undefined; session.status = message; this.publish(session); } },
      this.installations, (stage: string, elapsed: number) => this.timing(generation, stage, elapsed),
      (): boolean => session.generation !== generation || !this.foregroundActive, task.id);
      const installation = await connectRemoteAgent(bootstrap, host, {
        attach: (candidate: RemoteInstallation): Promise<AgentResult> => this.attach(session, host, candidate, generation),
        request: (method: string, params: AgentParams): Promise<AgentResult> => {
          if (!session.rpc) throw new Error(localized($r('app.string.agent_agent_connection_is_no_longer_valid_150')));
          return session.rpc.request(method, params);
        },
        release: (): void => this.releaseChannel(session),
        missing: (error: Error): boolean => {
          if (!(error instanceof RemoteInstallationMissingError)) return false;
          this.timing(generation, 'cache-miss-remote', Date.now() - startedAt); return true;
        },
        active: (): boolean => session.generation === generation && this.foregroundActive,
        deferUpdate: (compatible: boolean): void => RemoteRuntimeUpdates.request(host, false, !compatible),
        progress: (resource: Resource): void => {
          session.updating = true; this.setError(session, ''); this.setStatus(session, resource); this.publish(session);
        }
      });
      if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (!session.capabilities.includes('sessions.resume'))
        throw new Error(localized($r('app.string.agent_the_remote_agent_lacks_sessions_resume_support_update_the_164')));
      if (!installation.probeOnly) bootstrap.remember(host, installation);
      const params: AgentParams = { sessionId: task.id, cwd: task.directory, projectId: task.projectId, title: task.title };
      const syncStarted = Date.now();
      await this.restoreFork(session, task);
      const result = await this.attachedRequest(session, 'session.resume', params);
      if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (!result.snapshot) throw new Error(localized($r('app.string.agent_remote_session_snapshot_is_missing_161')));
      this.acceptSnapshot(session, result.snapshot, true);
      if (session.restorationError) throw new Error(session.restorationError);
      session.restoring = false;
      const events = session.restorationEvents; session.restorationEvents = []; session.restorationBytes = 0;
      for (const event of events) {
        if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
        this.onEvent(session, event);
      }
      this.timing(generation, 'session-sync', Date.now() - syncStarted);
      if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      const pending = this.cache.get(task.id);
      if (pending.pending) {
        const lookupStarted = Date.now();
        const lookup = await this.attachedRequest(session, 'run.lookup', { sessionId: task.id, requestId: pending.pending.requestId });
        this.timing(generation, 'pending-lookup', Date.now() - lookupStarted);
        if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
        if (lookup.accepted) {
          session.acceptedEditEntryId = pending.pending.replaceEntryId;
          session.acceptedPrompt = pending.pending.preserveDraft ? '' : pending.pending.prompt;
          pending.pending = undefined; this.cache.put(pending);
        } else if (lookup.accepted === false && this.stalePending(pending.pending)) {
          // A rejected outbox older than the retry window must not block every future send.
          pending.pending = undefined; this.cache.put(pending);
        }
      }
      await this.reconcileControl(session);
      if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      session.connected = true; complete = true; this.setStatus(session, this.statusResource(session.snapshot!));
      session.automaticFailures = 0; session.automaticRetryAt = 0;
      this.publish(session);
    } catch (error) {
      if (session.generation === generation) {
        session.connected = false; this.setError(session, error as Error); this.setStatus(session, $r('app.string.agent_agent_is_not_connected_162'));
        this.connectionFailed(session);
        this.releaseChannel(session);
      }
      throw new Error((error as Error).message);
    } finally {
      this.timing(generation, complete ? 'total-ready' : 'total-incomplete', Date.now() - startedAt);
      if (session.generation === generation) {
        session.restoring = false; session.restorationEvents = []; session.restorationBytes = 0;
        session.busy = false; session.updating = false; session.attemptPassword = ''; this.publish(session);
      }
    }
  }
  private async attach(session: ManagedAgent, host: HostProfile, installation: RemoteInstallation, generation: number): Promise<AgentResult> {
    if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
    const channel = this.channel(session, (data: string) => session.rpc?.receive(data));
    this.clearBrowser(session);
    const rpc = new AgentRpcClient(channel, (event: AgentEvent) => {
      if (session.generation === generation && session.channel === channel) this.onEvent(session, event);
    }, (reason: string) => {
      if (session.generation !== generation || session.rpc !== rpc) return;
      const wasConnected = session.connected;
      this.clearBrowser(session);
      session.connected = false; this.setStatus(session, $r('app.string.agent_disconnected_148')); this.setError(session, reason);
      channel.close(); this.publish(session);
      if (wasConnected) this.reconnectTransport(session, generation);
    }, localArkWebHost(host) ? (request: LocalBrowserRequest, pendingReply: () => boolean): Promise<LocalBrowserResult> => {
      const current = (): boolean => pendingReply() && this.foregroundActive && session.rpc === rpc && session.generation === generation &&
        !!session.snapshot?.activeRunId && !session.restoring && request.requestId === session.browserRequestId;
      if (request.sessionId !== session.taskId || !current()) return Promise.reject(new Error('The on-device browser run ended.'));
      return LocalBrowserRuntime.call(host.id, request, current, session.browserContinuation);
    } : undefined);
    session.rpc = rpc;
    const sshStarted = Date.now();
    await channel.open(host, installation.command);
    if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
    await channel.ready;
    if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
    this.timing(generation, 'ssh-ready', Date.now() - sshStarted);
    const helloStarted = Date.now();
    let hello: AgentResult;
    try { hello = await this.attachedRequest(session, 'hello', { protocolVersion: 3, apiVersion: AGENT_API_VERSION }); }
    catch (error) {
      if ((error as AgentRemoteError).code !== 'CLIENT_API_MISMATCH') throw error as Error;
      hello = await this.attachedRequest(session, 'hello', { protocolVersion: 3, inspect: true });
    }
    this.timing(generation, 'agent-hello', Date.now() - helloStarted);
    if (session.generation !== generation) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
    session.capabilities = Array.isArray(hello.capabilities) ?
      hello.capabilities.filter((value: string) => typeof value === 'string' && value.length <= 100).slice(0, 100) : [];
    return hello;
  }
  private validSnapshot(snapshot: AgentSnapshot): boolean {
    if (!snapshot || typeof snapshot.sessionId !== 'string' || typeof snapshot.cwd !== 'string' ||
      typeof snapshot.projectId !== 'string' || typeof snapshot.title !== 'string' ||
      (snapshot.titleRevision !== undefined && (!Number.isSafeInteger(snapshot.titleRevision) || snapshot.titleRevision < 0)) ||
      !['idle', 'running', 'failed', 'interrupted'].includes(snapshot.status) ||
      !Number.isSafeInteger(snapshot.latestSeq) || snapshot.latestSeq < 0 || typeof snapshot.updatedAt !== 'string' ||
      !validModelChoice(snapshot.model) || !validModelChoice(snapshot.activeModel) ||
      (snapshot.modelRevision !== undefined && (!Number.isSafeInteger(snapshot.modelRevision) || snapshot.modelRevision < 0)) ||
      !Array.isArray(snapshot.messages) || !validAgentQueue(snapshot.queue) || !validAgentUsage(snapshot.usage) ||
      !validAgentWorkspace(snapshot.workspace) || !validAgentActivity(snapshot.activity) || !validAgentHistory(snapshot.history)) return false;
    const active = snapshot.status === 'running';
    if (active ? typeof snapshot.activeRunId !== 'string' || !snapshot.activeRunId : snapshot.activeRunId !== null) return false;
    if (snapshot.lastError && (typeof snapshot.lastError.code !== 'string' || typeof snapshot.lastError.message !== 'string')) return false;
    const messages = new Set<string>();
    return snapshot.messages.every((message) => {
      if (!validAgentMessage(message) || messages.has(message.id)) return false;
      messages.add(message.id); return true;
    });
  }
  private acceptSnapshot(session: ManagedAgent, snapshot: AgentSnapshot, replace: boolean = false): void {
    if (!this.validSnapshot(snapshot) || snapshot.sessionId !== session.taskId) throw new Error(localized($r('app.string.agent_invalid_remote_session_data_165')));
    if (!replace && session.snapshot && snapshot.latestSeq < session.snapshot.latestSeq) return;
    session.snapshot = session.snapshot ? mergeAgentHistory(session.snapshot, snapshot, 'refresh') : snapshot;
    session.stateUncertain = false;
    this.setStatus(session, this.statusResource(snapshot)); this.setError(session, '');
  }
  async loadHistory(taskId: string, direction: 'before' | 'after' | 'latest' | 'around', entryId?: string): Promise<void> {
    const session = this.session(taskId);
    if (!session.connected || !session.rpc || !session.snapshot) throw new Error(localized($r('app.string.agent_connect_to_the_session_first_166')));
    if (session.restoring || session.synchronizing) throw new Error(localized($r('app.string.agent_syncing_session_try_again_later_167')));
    const cursor = direction === 'before' ? session.snapshot.history?.before : direction === 'after' ? session.snapshot.history?.after : undefined;
    if (direction === 'around' && (!entryId || !/^[A-Za-z0-9_-]{1,100}$/.test(entryId))) throw new Error(localized($r('app.string.agent_invalid_conversation_position_168')));
    if (direction !== 'latest' && direction !== 'around' && !cursor) return;
    const generation = session.generation;
    const rpc = session.rpc;
    session.restoring = true; session.restorationEvents = []; session.restorationBytes = 0; session.restorationError = '';
    try {
      const params: AgentParams = { sessionId: taskId, before: direction === 'before' ? cursor : undefined,
        after: direction === 'after' ? cursor : undefined, around: direction === 'around' ? entryId : undefined };
      const result = await rpc.request('session.history', params);
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_the_session_connection_changed_try_again_169')));
      if (!result.snapshot || session.restorationError) throw new Error(session.restorationError || localized($r('app.string.agent_invalid_remote_history_page_170')));
      if (!this.validSnapshot(result.snapshot) || result.snapshot.sessionId !== taskId || result.snapshot.latestSeq < session.snapshot!.latestSeq)
        throw new Error(localized($r('app.string.agent_invalid_remote_history_page_reconnect_the_session_171')));
      const merged = mergeAgentHistory(session.snapshot!, result.snapshot, direction);
      session.snapshot = merged; session.stateUncertain = false;
      this.setStatus(session, this.statusResource(merged)); this.setError(session, '');
    } finally {
      if (session.generation === generation && session.rpc === rpc) {
        session.restoring = false;
        const events = session.restorationEvents; session.restorationEvents = []; session.restorationBytes = 0;
        events.forEach((event: AgentEvent) => this.onEvent(session, event));
        this.publish(session);
      }
    }
  }
  async readNavigation(taskId: string): Promise<AgentNavigation> {
    const session = this.session(taskId);
    const rpc = session.rpc;
    const generation = session.generation;
    if (!session.connected || !rpc) throw new Error(localized($r('app.string.agent_connect_to_the_session_first_166')));
    // Native history can grow between directory pages. Restart a changed revision without mixing its entries.
    for (let attempt = 0; attempt < 3; attempt++) {
      const entries: AgentNavigationEntry[] = [];
      const ids = new Set<string>();
      let revision: string = '';
      let total = -1;
      let offset = 0;
      let lastIndex = -1;
      try {
        while (true) {
          const result: AgentResult = await rpc.request('session.navigation', { sessionId: taskId, offset, limit: 400, revision: revision || undefined });
          if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_the_session_connection_changed_try_again_169')));
          const response: AgentNavigation | undefined = result.navigation;
          if (!validAgentNavigation(response, offset) || (revision.length > 0 && (response!.revision !== revision || response!.total !== total)))
            throw new Error(localized($r('app.string.agent_invalid_conversation_index_response_172')));
          const page: AgentNavigation = response as AgentNavigation;
          revision = page.revision; total = page.total;
          for (const entry of page.anchors) {
            if (ids.has(entry.piEntryId) || entry.messageIndex <= lastIndex) throw new Error(localized($r('app.string.agent_invalid_conversation_index_position_173')));
            ids.add(entry.piEntryId); lastIndex = entry.messageIndex; entries.push(entry);
          }
          offset = page.nextOffset;
          if (!page.hasMore) return { revision, total, anchors: entries, nextOffset: offset, hasMore: false };
        }
      } catch (error) {
        const failure = error as Error;
        if (!(failure instanceof AgentRemoteError) || failure.code !== 'HISTORY_CHANGED' || attempt === 2) throw failure;
      }
    }
    throw new Error(localized($r('app.string.agent_the_session_is_changing_try_again_later_174')));
  }
  async readDetail(taskId: string, detailRef: string, field: string, offset: number): Promise<AgentDetail> {
    const session = this.session(taskId);
    const rpc = session.rpc;
    const generation = session.generation;
    if (!session.connected || !rpc) throw new Error(localized($r('app.string.agent_connect_to_the_session_first_166')));
    const result = await rpc.request('session.detail', { sessionId: taskId, detailRef, field, offset });
    if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_the_session_connection_changed_try_again_169')));
    if (!result.detail || result.detail.detailRef !== detailRef || result.detail.field !== field ||
      typeof result.detail.text !== 'string' || !Number.isSafeInteger(result.detail.nextOffset) ||
      result.detail.nextOffset !== offset + result.detail.text.length || typeof result.detail.hasMore !== 'boolean' ||
      (result.detail.hasMore && result.detail.nextOffset === offset) || !validAgentToolDiff(result.detail.diff) ||
      (result.detail.mimeType !== undefined && !/^image\/(png|jpeg|gif|webp)$/.test(result.detail.mimeType))) throw new Error(localized($r('app.string.agent_invalid_content_response_175')));
    return result.detail;
  }
  async readChanges(taskId: string, turnId?: string, path?: string): Promise<AgentTurnChanges> {
    const session = this.session(taskId);
    const rpc = session.rpc;
    const generation = session.generation;
    if (!session.connected || !rpc) throw new Error(localized($r('app.string.agent_connect_to_the_session_first_166')));
    const files: AgentFileChange[] = [];
    let selected = turnId;
    while (true) {
      const result = await rpc.request('session.changes', { sessionId: taskId, turnId: selected, path, offset: files.length, limit: 400 });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_the_session_connection_changed_try_again_169')));
      const changes = result.changes;
      if (!changes || !validAgentTurnChanges(changes) || selected && changes.turnId !== selected ||
        path && changes.state === 'completed' && changes.path !== path) throw new Error(localized($r('app.string.agent_invalid_turn_diff_response_176')));
      if (path || changes.state !== 'completed') return changes;
      selected = changes.turnId;
      if (changes.nextOffset !== files.length + changes.files.length || changes.hasMore !== (changes.nextOffset < changes.fileCount) ||
        changes.hasMore && changes.files.length === 0) throw new Error(localized($r('app.string.agent_invalid_changed_files_page_177')));
      files.push(...changes.files);
      if (!changes.hasMore) return { turnId: changes.turnId, root: changes.root, state: changes.state, fileCount: changes.fileCount,
        files, nextOffset: files.length, hasMore: false };
    }
  }
  private setError(session: ManagedAgent, error: string | Error, resource?: Resource): void {
    session.errorResource = resource ?? (error instanceof AgentHandshakeError ? error.resource : undefined);
    session.errorCode = error instanceof AgentRemoteError ? error.code : '';
    session.error = error instanceof AgentRemoteError ? (error.originalMessage ?? error.message) : typeof error === 'string' ? error : error.message;
    const signIn = typeof error !== 'string' && (error instanceof AgentSignInRequiredError || error instanceof OAuthAuthorizationError);
    session.errorKind = agentErrorKind(session.errorCode, signIn);
  }
  private errorMessage(session: ManagedAgent): string {
    if (session.errorResource) return localized(session.errorResource);
    return session.errorCode ? remoteErrorMessage(session.errorCode, session.error) : remoteAuthoredMessage(session.error);
  }
  private setStatus(session: ManagedAgent, resource: Resource): void {
    session.statusResource = resource;
    session.status = localized(resource);
  }
  private statusResource(snapshot: AgentSnapshot): Resource {
    if (snapshot.status === 'running') return $r('app.string.agent_running_remotely_178');
    if (snapshot.status === 'failed') return $r('app.string.agent_execution_failed_179');
    if (snapshot.status === 'interrupted') return $r('app.string.agent_execution_interrupted_180');
    return $r('app.string.agent_agent_ready_181');
  }
  private onEvent(session: ManagedAgent, event: AgentEvent): void {
    if (event.sessionId !== session.taskId) return;
    // Promise continuations run after receive() has decoded the whole SSH chunk. Buffer live events
    // until its snapshot is installed, including when both arrive in that same chunk.
    if (session.restoring) {
      if (session.restorationError) return;
      session.restorationBytes += JSON.stringify(event).length;
      if (session.restorationEvents.length >= 4096 || session.restorationBytes > 4 * 1024 * 1024) {
        session.restorationError = localized($r('app.string.agent_too_much_incremental_data_during_recovery_reconnect_to_sync_182'));
        session.rpc?.close(session.restorationError); return;
      }
      session.restorationEvents.push(event); return;
    }
    if (!session.snapshot || event.seq <= session.snapshot.latestSeq) return;
    try {
      session.snapshot = applyAgentEvent(session.snapshot, event);
      if (!session.snapshot.activeRunId) this.clearBrowser(session);
      if (event.type === 'run.started' && event.data.requestId) {
        const local = this.cache.get(session.taskId);
        if (local.pending?.requestId === event.data.requestId) {
          session.acceptedEditEntryId = local.pending.replaceEntryId; session.acceptedPrompt = local.pending.preserveDraft ? '' : local.pending.prompt; local.pending = undefined; this.cache.put(local);
        }
      }
      if (event.type === 'session.queue' || event.type === 'message.user' || event.type === 'run.started') {
        const local = this.cache.get(session.taskId);
        const pending = local.control;
        if (pending && ((pending.kind !== 'queue' && event.type === 'run.started' && event.data.requestId === pending.requestId) ||
          (pending.kind === 'queue' && (event.data.requestId === pending.requestId ||
            session.snapshot.queue?.some((entry: AgentQueuedMessage) => entry.requestId === pending.requestId))))) {
          if (pending.kind === 'queue') session.acceptedPrompt = pending.prompt;
          local.control = undefined; this.cache.put(local);
        }
      }
      this.setStatus(session, this.statusResource(session.snapshot));
      this.setError(session, '');
      if (event.type === 'tool.started') session.tools = session.tools.concat([localized($r('app.string.agent_running_tool'), event.data.toolName ?? localized($r('app.string.agent_tool_184')))]).slice(-12);
      if (event.type === 'tool.completed') session.tools = session.tools.concat([localized(event.data.isError ? $r('app.string.agent_tool_failed') : $r('app.string.agent_tool_completed'),
        event.data.toolName ?? localized($r('app.string.agent_tool_184'))) + '\n' + (event.data.text ?? '').slice(-3000)]).slice(-12);
      this.publish(session);
    } catch (_) { this.synchronize(session); }
  }
  /** Read current state without connecting, replaying sends, changing selection or marking replies read. */
  async refreshStatus(taskId: string): Promise<boolean> {
    const session = this.sessions.get(taskId);
    if (!session?.connected || !session.rpc || session.synchronizing || session.restoring) return false;
    const generation = session.generation; const rpc = session.rpc;
    try {
      const result = await rpc.request('session.subscribe', { sessionId: taskId }, 8000);
      if (session.generation !== generation || session.rpc !== rpc || !session.connected || !result.snapshot) return false;
      this.acceptSnapshot(session, result.snapshot); this.publish(session); return true;
    } catch (_) {
      if (session.generation === generation && session.rpc === rpc) { session.stateUncertain = true; this.publish(session); }
      return false;
    }
  }
  private async synchronize(session: ManagedAgent): Promise<void> {
    if (!session.rpc || session.synchronizing) return;
    session.synchronizing = true; session.stateUncertain = true;
    const generation = session.generation; const rpc = session.rpc;
    this.publish(session);
    try {
      if (session.generation !== generation || session.rpc !== rpc) return;
      const result = await rpc.request('session.subscribe', { sessionId: session.taskId });
      if (session.generation === generation && result.snapshot) this.acceptSnapshot(session, result.snapshot);
    } catch (error) { if (session.generation === generation) this.setError(session, error as Error); }
    finally { if (session.generation === generation) { session.synchronizing = false; this.publish(session); } }
  }
  /** Stable request ID allows a coordinator to recover an uncertain send without duplicating the prompt. */
  async delegate(task: TaskSession, host: HostProfile, requestId: string, onSubmit: () => void = (): void => {}): Promise<string> {
    await this.connect(task,host);
    const session=this.session(task.id);
    const lookup=await session.rpc!.request('run.lookup',{sessionId:task.id,requestId});
    if(lookup.accepted&&lookup.runId){onSubmit();return lookup.runId;}
    if(session.snapshot?.activeRunId)throw new AgentRemoteError('RUN_ACTIVE',localized($r('app.string.agent_the_target_session_is_running_wait_for_completion_the_187')));
    await this.send(task,host,true,requestId,onSubmit);
    const accepted=await session.rpc!.request('run.lookup',{sessionId:task.id,requestId});
    if(!accepted.accepted||!accepted.runId)throw new Error(localized($r('app.string.agent_delegation_result_is_unconfirmed_query_it_using_jobid_188')));
    return accepted.runId;
  }
  async continueTask(task: TaskSession, host: HostProfile, mode: 'continue' | 'retry' = 'continue'): Promise<void> {
    await this.connect(task, host); const session = this.session(task.id);
    if (!session.snapshot || !['failed', 'interrupted'].includes(session.snapshot.status)) throw new Error(localized($r('app.string.agent_no_interrupted_task_is_available_to_continue_189')));
    await this.controlRun(task.id, mode);
  }
  async send(task: TaskSession, host: HostProfile, preserveDraft: boolean = false, delegatedRequestId?: string,
    onSubmit?: () => void, replaceEntryId?: string, browserContinuation?: LocalBrowserContinuation): Promise<void> {
    const session = this.session(task.id);
    if (session.busy || session.sending) throw new Error(localized($r('app.string.agent_preparing_connection_please_wait_190')));
    if (preserveDraft) {
      const record = this.cache.get(task.id);
      if (record.pending || record.control || record.fork || session.snapshot?.activeRunId) throw new Error(localized($r('app.string.agent_the_target_session_has_a_running_or_unconfirmed_operation_191')));
    }
    session.sending = true; this.setError(session, ''); this.publish(session);
    let credential: AgentCredential | undefined = undefined; let requestSent = false; let pendingCreated = false; let operationGeneration = session.generation;
    const foregroundEpoch = this.foregroundEpoch;
    try {
      const before = this.cache.get(task.id);
      if (before.control) throw new Error(localized($r('app.string.agent_reconnect_to_confirm_or_cancel_pending_operations_before_sending_192')));
      if (before.fork) throw new Error(localized($r('app.string.agent_restoring_branch_context_reconnect_before_sending_193')));
      const prompt = before.pending ? before.pending.prompt : attachmentPrompt(task.draft, task.attachments, attachmentTarget(host, task.directory));
      const images = before.pending ? before.pending.images : attachmentImageInputs(task.attachments, attachmentTarget(host, task.directory));
      if (!prompt) return;
      if (!before.pending && !(await AgentAccountRuntime.store().list()).some((account: AgentAccountInfo) => validAgentProvider(account.provider)))
        throw new Error(localized($r('app.string.agent_configure_a_model_provider_in_settings_first_194')));
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      const connection = this.connect(task, host); operationGeneration = session.generation;
      await connection;
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      const local = this.cache.get(task.id);
      // Reconnection may have confirmed a previously accepted request without needing credentials.
      if (before.pending && !local.pending) return;
      if (local.pending) {
        const lookup = await session.rpc!.request('run.lookup', { sessionId: task.id, requestId: local.pending.requestId });
        if (lookup.accepted === true) {
          session.acceptedEditEntryId = local.pending.replaceEntryId; session.acceptedPrompt = local.pending.preserveDraft ? '' : local.pending.prompt; local.pending = undefined; this.cache.put(local); return;
        }
        if (lookup.accepted !== false) throw new Error(localized($r('app.string.agent_the_remote_agent_could_not_confirm_the_last_send_146')));
      }
      const identity = AppIdentityRuntime.access();
      const accounts = await AgentAccountRuntime.store().list();
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      const shared = session.snapshot?.model;
      const initial = !session.accountId ? AgentModelPreferences.resolve(accounts) : undefined;
      const choice = shared ?? initial;
      const account = local.pending ? accounts.find((item: AgentAccountInfo) => item.id === local.pending?.accountId) :
        choice ? accountForModel(accounts, choice) : accounts.find((item: AgentAccountInfo) => item.id === session.accountId);
      if (!account) throw new Error(localized($r('app.string.agent_configure_a_model_provider_in_settings_first_194')));
      if (!validAgentProvider(account.provider)) throw new Error(localized($r('app.string.agent_this_model_provider_is_not_supported_yet_select_another_195')));
      const configuredModel: AgentModel = choice ?? modelForAccount(account,
        agentSessionModelId(account, session.modelId), session.thinkingLevel, session.fastMode);
      const model: AgentModel = local.pending?.model ?? configuredModel;
      requireAvailableModel(model);
      if (!local.pending && !agentAccountModels(account).some((item) => item.id === model.modelId))
        throw new Error(localized($r('app.string.agent_the_selected_model_is_not_in_the_supported_catalog_196')));
      if (local.pending && (local.pending.model.provider !== account.provider || local.pending.model.baseUrl !== account.baseUrl ||
        JSON.stringify(local.pending.model.config) !== JSON.stringify(account.config))) throw new Error(localized($r('app.string.agent_the_pending_message_s_model_configuration_changed_restore_the_197')));
      if (images?.length) {
        this.requireCapability(session, 'input.images');
        if (agentProviderModels(model.provider as AgentProvider).find((item) => item.id === model.modelId)?.supportsImages === false)
          throw new Error(localized($r('app.string.agent_this_model_does_not_support_images_select_an_image_198')));
      }
      if (replaceEntryId) this.requireCapability(session, 'session.edit');
      pendingCreated = local.pending === undefined;
      const pending: PendingAgentRun = local.pending ?? { requestId: delegatedRequestId ?? 'run-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        replaceEntryId, preserveDraft: preserveDraft || undefined, prompt, images: images?.length ? images : undefined, accountId: account.id, model, target: this.target(task, host) };
      local.enabled = true; local.accountId = account.id; local.modelId = model.modelId; local.thinkingLevel = model.thinkingLevel; local.fastMode = model.fastMode; local.pending = pending; this.cache.put(local);
      session.accountId = account.id; session.modelId = model.modelId; session.thinkingLevel = model.thinkingLevel ?? ''; session.fastMode = model.fastMode === true;
      credential = await this.connectionCredential(session, account);
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (!session.connected || !session.rpc) throw new Error(localized($r('app.string.agent_disconnected_reconnect_before_sending_again_199')));
      identity();
      const browser = !before.pending && !preserveDraft && !delegatedRequestId && localArkWebHost(host) &&
        session.capabilities.includes('browser.device') && LocalBrowserRuntime.available(host.id, task.id, browserContinuation);
      this.clearBrowser(session);
      session.browserRequestId = browser ? pending.requestId : undefined;
      session.browserContinuation = browser ? browserContinuation : undefined;
      if (session.browserContinuation) LocalBrowserRuntime.trackRemoteTurn(task.id, true);
      onSubmit?.(); requestSent = true;
      const result = await session.rpc.request('run.start', { sessionId: task.id, requestId: pending.requestId,
        replaceEntryId: pending.replaceEntryId, prompt: pending.prompt, images: pending.images, model: pending.model, credential,
        modelRevision: session.snapshot?.modelRevision, localBrowser: browser ? true : undefined });
      if (!result.accepted) throw new Error(localized($r('app.string.agent_the_remote_agent_has_not_accepted_the_message_200')));
      local.pending = undefined; this.cache.put(local);
      session.acceptedEditEntryId = pending.replaceEntryId; session.acceptedPrompt = pending.preserveDraft ? '' : pending.prompt;
    } catch (error) {
      const rejected = requestSent && error instanceof AgentRemoteError &&
        ['MODEL_CONFLICT', 'ACCOUNT_MISMATCH', 'INVALID_ARGUMENT', 'INVALID_MODEL', 'INVALID_CREDENTIAL',
          'CREDENTIAL_EXPIRED', 'SDK_MISSING', 'SESSION_NOT_FOUND',
          'EDIT_CONFLICT', 'RUN_ACTIVE', 'CAPACITY_EXCEEDED', 'WORKSPACE_BUSY', 'STATE_LIMIT', 'UNSUPPORTED', 'INVALID_IMAGE', 'INVALID_IMAGES', 'IMAGE_NOT_SUPPORTED', 'IMAGE_MODEL_UNSUPPORTED'].includes((error as AgentRemoteError).code);
      if ((pendingCreated && !requestSent) || rejected) {
        this.clearBrowser(session);
        // Only definite non-delivery can release the outbox. Transport uncertainty retains its stable ID.
        try {
          const local = this.cache.get(task.id);
          if (local.pending && local.pending.target === this.target(task, host)) {
            local.pending = undefined; this.cache.put(local);
          }
        } catch (_) {}
      }
      if ((error as AgentRemoteError).code === 'MODEL_CONFLICT' && session.generation === operationGeneration && session.connected)
        await this.synchronize(session).catch(() => {});
      const message = (error as Error).message;
      if (session.generation === operationGeneration && foregroundEpoch === this.foregroundEpoch && !session.backgroundPaused)
        this.setError(session, error as Error);
      throw error as Error;
    } finally { if (credential) credential.apiKey = '';  session.sending = false; this.publish(session); }
  }
  private async connectionCredential(session: ManagedAgent, account: AgentAccountInfo): Promise<AgentCredential> {
    if (!session.hostId) throw new Error(localized($r('app.string.agent_remote_machine_is_not_determined_reconnect_201')));
    if (account.authType === 'oauth') this.requireCapability(session, 'credentials.oauth.' + account.provider);
    return AgentAccountRuntime.credentialForConnection(account.id, session.hostId);
  }
  async resources(taskId: string): Promise<AgentResource[]> {
    const session = this.session(taskId); this.requireCapability(session, 'session.resources');
    const rpc = session.rpc; const generation = session.generation;
    const result = await rpc!.request('session.resources', { sessionId: taskId });
    if (session.rpc !== rpc || session.generation !== generation || !session.connected) throw new Error(localized($r('app.string.agent_connection_changed_reload_the_commands_202')));
    if (!validAgentResources(result.resources)) throw new Error(localized($r('app.string.agent_invalid_remote_command_list_update_the_remote_components_203')));
    return result.resources!.map((item: AgentResource): AgentResource => ({ id: item.id, kind: item.kind,
      name: item.name, description: item.description, path: item.path, command: item.command }));
  }

  private requireCapability(session: ManagedAgent, capability: string): void {
    if (!session.connected || !session.rpc) throw new Error(localized($r('app.string.agent_reconnect_to_confirm_remote_task_state_204')));
    if (!session.capabilities.includes(capability)) throw new Error(localized($r('app.string.agent_the_remote_agent_does_not_support_this_capability_yet_205')));
  }
  private async reconcileControl(session: ManagedAgent): Promise<boolean> {
    const pending = this.cache.get(session.taskId).control;
    if (!pending) return false;
    const generation = session.generation; const rpc = session.rpc;
    if (!rpc) throw new Error(localized($r('app.string.agent_reconnect_to_confirm_pending_operations_206')));
    const result = await rpc.request('run.lookup', { sessionId: session.taskId, requestId: pending.requestId });
    if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
    if (result.accepted !== true && result.accepted !== false) throw new Error(localized($r('app.string.agent_the_remote_agent_could_not_confirm_the_pending_operation_207')));
    if (!result.accepted) return false;
    const record = this.cache.get(session.taskId);
    if (record.control?.requestId === pending.requestId) {
      record.control = undefined; this.cache.put(record);
      if (pending.kind === 'queue') session.acceptedPrompt = pending.prompt;
    }
    return true;
  }
  private clearControl(taskId: string, requestId: string): void {
    const record = this.cache.get(taskId);
    if (record.control?.requestId === requestId) { record.control = undefined; this.cache.put(record); }
  }
  private rejectedControl(error: Error): boolean {
    return error instanceof AgentRemoteError && ['MODEL_CONFLICT', 'ACCOUNT_MISMATCH', 'INVALID_ARGUMENT', 'INVALID_MODEL', 'INVALID_CREDENTIAL', 'CREDENTIAL_EXPIRED', 'SDK_MISSING',
      'SESSION_NOT_FOUND', 'RUN_ACTIVE', 'RUN_NOT_ACTIVE', 'RUN_NOT_FOUND', 'RUN_MISMATCH', 'CAPACITY_EXCEEDED',
      'QUEUE_FULL', 'QUEUE_LIMIT', 'RUN_CONFLICT', 'RECOVERY_CONFLICT', 'WORKSPACE_BUSY', 'STATE_LIMIT', 'UNSUPPORTED', 'INVALID_IMAGE', 'INVALID_IMAGES', 'IMAGE_NOT_SUPPORTED', 'IMAGE_MODEL_UNSUPPORTED'].includes((error as AgentRemoteError).code);
  }
  async enqueue(task: TaskSession, host: HostProfile, mode: AgentQueueMode): Promise<void> {
    const session = this.session(task.id);
    this.requireCapability(session, 'runs.queue');
    requireAvailableModel(session.snapshot?.activeModel ?? session.snapshot?.model);
    if (session.target !== this.target(task, host)) throw new Error(localized($r('app.string.agent_connection_changed_reconnect_first_208')));
    if (session.busy || session.sending) throw new Error(localized($r('app.string.agent_processing_the_previous_operation_please_wait_209')));
    if (mode !== 'steer' && mode !== 'followUp') throw new Error(localized($r('app.string.agent_select_steer_or_follow_up_210')));
    session.sending = true; this.setError(session, ''); this.publish(session);
    const generation = session.generation; const rpc = session.rpc!;
    let requestId = ''; let sent = false; let created = false;
    try {
      let record = this.cache.get(task.id);
      if (record.pending || record.fork || (record.control && record.control.kind !== 'queue'))
        throw new Error(localized($r('app.string.agent_confirm_the_previous_pending_operation_first_211')));
      if (record.control && await this.reconcileControl(session)) { await this.synchronize(session); return; }
      record = this.cache.get(task.id);
      const prompt = record.control?.prompt ?? attachmentPrompt(task.draft, task.attachments, attachmentTarget(host, task.directory));
      const images = record.control ? record.control.images : attachmentImageInputs(task.attachments, attachmentTarget(host, task.directory));
      if (images?.length) this.requireCapability(session, 'input.images');
      if (!prompt.trim()) return;
      const identity = AppIdentityRuntime.access();
      const runId = session.snapshot?.activeRunId;
      if (!runId) throw new Error(localized($r('app.string.agent_the_task_has_ended_send_a_message_directly_212')));
      if (record.control && (record.control.target !== session.target || record.control.runId !== runId))
        throw new Error(localized($r('app.string.agent_the_pending_message_belongs_to_a_previous_task_cancel_213')));
      created = !record.control;
      const pending: PendingAgentControl = record.control ?? { requestId: 'queue-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        kind: 'queue', target: session.target, runId, prompt, mode, images: images?.length ? images : undefined };
      requestId = pending.requestId; record.control = pending; this.cache.put(record); this.publish(session);
      if (session.generation !== generation || session.rpc !== rpc || !session.connected) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      identity(); sent = true;
      const result = await rpc.request('run.enqueue', { sessionId: task.id, runId: pending.runId, requestId,
        prompt: pending.prompt, mode: pending.mode, images: pending.images });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (result.accepted !== true) throw new Error(localized($r('app.string.agent_the_remote_agent_could_not_confirm_whether_the_message_214')));
      const stillPending = this.cache.get(task.id).control?.requestId === requestId;
      this.clearControl(task.id, requestId);
      if (stillPending) session.acceptedPrompt = pending.prompt;
      await this.synchronize(session);
    } catch (error) {
      // A sequenced queue event can confirm acceptance before a transport loses the RPC reply.
      if (sent && requestId && session.generation === generation &&
        this.cache.get(task.id).control?.requestId !== requestId) return;
      if (requestId && ((created && !sent) || this.rejectedControl(error as Error))) this.clearControl(task.id, requestId);
      if (session.generation === generation) this.setError(session, error as Error);
      throw new Error((error as Error).message);
    } finally { session.sending = false; this.publish(session); }
  }
  async cancelQueued(taskId: string, requestId: string): Promise<void> {
    const session = this.session(taskId); this.requireCapability(session, 'runs.queue');
    if (session.busy || session.sending) throw new Error(localized($r('app.string.agent_processing_the_previous_operation_please_wait_209')));
    const record = this.cache.get(taskId); const pending = record.control;
    const entry = session.snapshot?.queue?.find((item: AgentQueuedMessage) => item.requestId === requestId);
    if ((!pending || pending.kind !== 'queue' || pending.requestId !== requestId) && (!entry || entry.status !== 'queued'))
      throw new Error(localized($r('app.string.agent_this_message_was_already_processed_refresh_to_view_it_215')));
    const generation = session.generation; const rpc = session.rpc!;
    session.sending = true; this.publish(session);
    try {
      if (pending?.requestId === requestId) {
        const accepted = await this.reconcileControl(session);
        if (!accepted) { this.clearControl(taskId, requestId); return; }
      }
      const result = await rpc.request('run.queueCancel', { sessionId: taskId, runId: entry?.runId ?? pending?.runId, requestId });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (result.requested !== true) throw new Error(localized($r('app.string.agent_the_remote_agent_could_not_confirm_cancellation_reconnect_to_216')));
      await this.synchronize(session);
    } finally { session.sending = false; this.publish(session); }
  }
  async steerQueued(taskId: string, requestId: string): Promise<void> {
    const session = this.session(taskId); this.requireCapability(session, 'runs.queue.steer');
    requireAvailableModel(session.snapshot?.activeModel ?? session.snapshot?.model);
    if (session.busy || session.sending) throw new Error(localized($r('app.string.agent_processing_the_previous_operation_please_wait_209')));
    const entry = session.snapshot?.queue?.find((item: AgentQueuedMessage) => item.requestId === requestId);
    if (!entry || entry.status !== 'queued' || entry.runId !== session.snapshot?.activeRunId)
      throw new Error(localized($r('app.string.agent_this_message_was_already_processed_refresh_to_view_it_215')));
    if (entry.mode === 'steer') return;
    const rpc = session.rpc!; const generation = session.generation;
    session.sending = true; this.publish(session);
    try {
      const result = await rpc.request('run.queueSteer', { sessionId: taskId, runId: entry.runId, requestId });
      if (session.generation !== generation || session.rpc !== rpc || result.steered !== true)
        throw new Error(localized($r('app.string.chat_queue_steer_failed')));
      await this.synchronize(session);
    } finally { session.sending = false; this.publish(session); }
  }
  async dismissQueued(taskId: string, requestId: string): Promise<void> {
    const session = this.session(taskId); this.requireCapability(session, 'runs.queue.dismiss');
    if (session.busy || session.sending) throw new Error(localized($r('app.string.agent_processing_the_previous_operation_please_wait_209')));
    const entry = session.snapshot?.queue?.find((item: AgentQueuedMessage) => item.requestId === requestId);
    if (!entry || !['failed', 'interrupted'].includes(entry.status))
      throw new Error(localized($r('app.string.agent_this_message_was_already_processed_refresh_to_view_it_215')));
    const generation = session.generation;
    const rpc = session.rpc!;
    session.sending = true; this.publish(session);
    try {
      const result = await rpc.request('run.queueDismiss', { sessionId: taskId, runId: entry.runId, requestId });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (result.removed !== true) throw new Error(localized($r('app.string.agent_queue_removal_not_confirmed')));
      await this.synchronize(session);
    } finally { session.sending = false; this.publish(session); }
  }
  async workspaceRequest(taskId: string, method: string, params: AgentParams = {}): Promise<AgentResult> {
    if (!['workspace.inspect', 'workspace.previewGit', 'workspace.initializeGit', 'workspace.configure'].includes(method))
      throw new Error(localized($r('app.string.agent_invalid_workspace_operation_217')));
    const session = this.session(taskId); this.requireCapability(session, 'workspace.worktree');
    const record = this.cache.get(taskId);
    if (method === 'workspace.configure' && (record.pending || record.control || record.fork))
      throw new Error(localized($r('app.string.agent_confirm_the_previous_pending_operation_first_211')));
    if (session.busy || session.sending || session.snapshot?.activeRunId) throw new Error(localized($r('app.string.agent_wait_for_the_current_task_to_finish_218')));
    const generation = session.generation;
    const rpc = session.rpc!;
    session.busy = true; this.publish(session);
    try {
      params.sessionId = taskId;
      const result = await rpc.request(method, params);
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_changed_reconnect_to_confirm_workspace_state_219')));
      if (result.snapshot) this.acceptSnapshot(session, result.snapshot);
      return result;
    } finally { if (session.generation === generation) { session.busy = false; this.publish(session); } }
  }
  async compact(taskId: string): Promise<void> { return this.controlRun(taskId, 'compact'); }
  private async controlRun(taskId: string, kind: 'compact' | 'continue' | 'retry'): Promise<void> {
    const recovery = kind === 'continue' || kind === 'retry';
    const session = this.session(taskId); this.requireCapability(session, recovery ? 'runs.recover' : 'session.compact');
    if (session.busy || session.sending || session.snapshot?.activeRunId) throw new Error(localized($r('app.string.agent_compact_context_after_the_current_task_finishes_220')));
    session.busy = true; this.setError(session, ''); this.publish(session);
    const generation = session.generation; const rpc = session.rpc!;
    let credential: AgentCredential | undefined = undefined; let sent = false; let requestId = ''; let created = false;
    try {
      let record = this.cache.get(taskId);
      if (record.pending || record.fork || (record.control && record.control.kind !== kind))
        throw new Error(localized($r('app.string.agent_confirm_the_previous_pending_operation_first_211')));
      if (record.control && await this.reconcileControl(session)) { await this.synchronize(session); return; }
      record = this.cache.get(taskId);
      if (recovery && !record.control) {
        await this.synchronize(session);
        if (session.generation !== generation || session.rpc !== rpc || !session.connected || session.stateUncertain)
          throw new Error(localized($r('app.string.agent_connection_changed_reconnect_to_confirm_workspace_state_219')));
        if (!session.snapshot || !['failed', 'interrupted'].includes(session.snapshot.status))
          throw new Error(localized($r('app.string.agent_no_interrupted_task_is_available_to_continue_189')));
      }
      const identity = AppIdentityRuntime.access();
      const accounts = await AgentAccountRuntime.store().list();
      const choice = session.snapshot?.model ?? (!session.accountId ? AgentModelPreferences.resolve(accounts) : undefined);
      const account = choice ? accountForModel(accounts, choice) : accounts.find((item: AgentAccountInfo) => item.id === session.accountId);
      if (!account || !validAgentProvider(account.provider)) throw new Error(localized($r('app.string.agent_configure_a_model_provider_first_221')));
      const modelId = choice?.modelId ?? agentSessionModelId(account, session.modelId);
      if (!agentAccountModels(account).some((item) => item.id === modelId))
        throw new Error(localized($r('app.string.agent_the_selected_model_is_unavailable_select_another_model_222')));
      const model: AgentModel = choice ?? modelForAccount(account, modelId, session.thinkingLevel, session.fastMode);
      credential = await this.connectionCredential(session, account);
      if (session.generation !== generation || session.rpc !== rpc || !session.connected) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      created = !record.control;
      const pending: PendingAgentControl = record.control ?? { requestId: kind + '-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        kind, target: session.target, prompt: '', recoverySeq: recovery ? session.snapshot?.latestSeq : undefined };
      requestId = pending.requestId; record.control = pending; this.cache.put(record);
      identity(); sent = true;
      const result = await rpc.request(recovery ? 'run.' + kind : kind === 'compact' ? 'session.compact' : 'workspace.' + kind, { sessionId: taskId, requestId, model, credential, recoverySeq: pending.recoverySeq, modelRevision: session.snapshot?.modelRevision });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (result.accepted !== true) throw new Error(localized($r('app.string.agent_the_remote_agent_could_not_confirm_whether_the_operation_223')));
      this.clearControl(taskId, requestId); await this.synchronize(session);
    } catch (error) {
      // run.started is authoritative even when its acceptance reply was lost.
      if (sent && requestId && session.generation === generation &&
        this.cache.get(taskId).control?.requestId !== requestId) return;
      if (requestId && ((created && !sent) || this.rejectedControl(error as Error))) this.clearControl(taskId, requestId);
      if (session.generation === generation) this.setError(session, error as Error);
      throw new Error((error as Error).message);
    } finally { if (credential) credential.apiKey = '';  if (session.generation === generation) { session.busy = false; this.publish(session); } }
  }
  private async restoreFork(session: ManagedAgent, task: TaskSession): Promise<void> {
    const record = this.cache.get(task.id); const fork = record.fork;
    if (!fork) return;
    if (!session.capabilities.includes('session.fork')) throw new Error(localized($r('app.string.agent_the_remote_agent_does_not_support_branch_recovery_yet_224')));
    const generation = session.generation; const rpc = session.rpc!;
    const result = await rpc.request('session.fork', { sourceSessionId: fork.sourceSessionId, targetSessionId: task.id,
      messageId: fork.messageId, projectId: task.projectId, title: task.title });
    if (session.generation !== generation || session.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
    if (!result.snapshot || typeof result.draft !== 'string') throw new Error(localized($r('app.string.agent_remote_branch_context_is_incomplete_reconnect_to_recover_it_225')));
    this.acceptSnapshot(session, result.snapshot, true);
    record.fork = undefined; record.forkDraft = result.draft; this.cache.put(record); session.forkDraft = result.draft;
  }
  acknowledgeForkDraft(taskId: string): void {
    const record = this.cache.get(taskId);
    if (record.forkDraft !== undefined) { record.forkDraft = undefined; this.cache.put(record); }
    const session = this.session(taskId); session.forkDraft = undefined;
  }
  async fork(sourceTask: TaskSession, host: HostProfile, canonicalMessageId: string, targetTask: TaskSession): Promise<string> {
    const source = this.session(sourceTask.id); this.requireCapability(source, 'session.fork');
    if (sourceTask.id === targetTask.id || sourceTask.workspace || sourceTask.projectId !== targetTask.projectId ||
      sourceTask.directory !== targetTask.directory || source.target !== this.target(sourceTask, host))
      throw new Error(localized($r('app.string.agent_a_session_branch_must_keep_the_current_project_and_227')));
    // The selected Pi entry can be outside the current in-memory history page
    // after restart. The daemon checks it against the committed native branch.
    if (!/^pi-[A-Za-z0-9_-]{1,100}$/.test(canonicalMessageId))
      throw new Error(localized($r('app.string.agent_this_user_message_no_longer_exists_refresh_and_try_228')));
    const target = this.session(targetTask.id); const record = this.cache.get(targetTask.id);
    if (record.enabled && (!record.fork || record.fork.sourceSessionId !== sourceTask.id || record.fork.messageId !== canonicalMessageId))
      throw new Error(localized($r('app.string.agent_the_target_session_already_exists_restore_the_existing_branch_229')));
    record.enabled = true; record.accountId = source.accountId; record.modelId = source.modelId || undefined;
    record.thinkingLevel = source.thinkingLevel || undefined; record.fastMode = source.fastMode;
    record.fork = { sourceSessionId: sourceTask.id, messageId: canonicalMessageId, target: this.target(targetTask, host) };
    this.cache.put(record);
    target.sourceTask = targetTask; target.hostId = host.id; target.target = this.target(targetTask, host);
    target.accountId = source.accountId; target.modelId = source.modelId; target.thinkingLevel = source.thinkingLevel; target.fastMode = source.fastMode;
    const generation = source.generation; const rpc = source.rpc!;
    try {
      const result = await rpc.request('session.fork', { sourceSessionId: sourceTask.id, targetSessionId: targetTask.id,
        messageId: canonicalMessageId, projectId: targetTask.projectId, title: targetTask.title });
      if (source.generation !== generation || source.rpc !== rpc) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
      if (!result.snapshot || typeof result.draft !== 'string') throw new Error(localized($r('app.string.agent_remote_branch_context_is_incomplete_reconnect_to_recover_it_225')));
      this.acceptSnapshot(target, result.snapshot);
      record.fork = undefined; record.forkDraft = result.draft; this.cache.put(record); target.forkDraft = result.draft; this.publish(target);
      return result.draft;
    } catch (error) {
      // A missing, invalid or stale native anchor is a rejection, not a lost
      // acknowledgement. Retain the routing record for unconfirmed outcomes.
      const rejected = ['FORK_MESSAGE_UNAVAILABLE', 'FORK_SOURCE_UNAVAILABLE', 'FORK_HISTORY_INVALID', 'WORKSPACE_FORK',
        'SESSION_NOT_FOUND', 'SESSION_DELETED', 'SESSION_CONFLICT', 'INVALID_ARGUMENT', 'RUN_ACTIVE'];
      if (error instanceof AgentRemoteError && rejected.includes((error as AgentRemoteError).code))
        this.cache.remove(targetTask.id);
      throw error as Error;
    }
  }
  async verify(account: AgentAccountInfo, task: TaskSession | undefined): Promise<AgentAccountValidation> {
    if (!validAgentProvider(account.provider)) throw new Error(localized($r('app.string.agent_this_model_provider_is_not_supported_yet_select_another_230')));
    if (!agentSupportsValidation(account.provider)) throw new Error(localized($r('app.string.agent_this_service_does_not_support_model_list_verification_after_231')));
    if (!task) throw new Error(localized($r('app.string.agent_open_a_project_session_and_connect_its_remote_agent_232')));
    const session = this.session(task.id);
    if (!session.connected || !session.rpc) throw new Error(localized($r('app.string.agent_connect_the_current_project_s_remote_agent_before_verifying_233')));
    let credential: AgentCredential | undefined = undefined;
    try {
      credential = await this.connectionCredential(session, account);
      const model: AgentModel = { provider: account.provider,
        modelId: defaultAgentModel(account.provider), baseUrl: account.baseUrl, config: account.config };
      const result = await session.rpc.request('credentials.check', { model, credential });
      // Settings verify provider access, not a particular model or its inference quota.
      return result.valid === true ? 'verified' : 'failed';
    } finally { if (credential) credential.apiKey = '';  }
  }
  retryRuntimeUpdate(taskId: string): void {
    const host = this.sessions.get(taskId)?.connectionHost;
    if (host) RemoteRuntimeUpdates.request(host, true);
  }
  async stop(taskId: string): Promise<void> {
    const session = this.session(taskId); const runId = session.snapshot?.activeRunId;
    if (!session.connected || !session.rpc || !runId) throw new Error(localized($r('app.string.agent_reconnect_to_confirm_remote_task_state_204')));
    this.clearBrowser(session);
    await session.rpc.request('run.stop', { sessionId: taskId, runId });
  }
  connection(taskId: string): SshExecChannel | undefined { return this.session(taskId).channel; }
  authenticate(taskId: string, kind: string, secret: string, passphrase: string): void {
    const session = this.session(taskId);
    if (session.channel?.authenticate(kind, secret, passphrase) && kind === 'password') session.attemptPassword = secret;
  }
  disconnect(taskId: string): void {
    const session = this.session(taskId); session.generation += 1; session.connected = false;
    this.clearBrowser(session);
    session.automaticPaused = true; session.backgroundPaused = false;
    session.cancelConnecting?.(); session.cancelConnecting = undefined; session.connecting = undefined; session.resuming = undefined; session.synchronizing = false;
    session.restoring = false; session.restorationEvents = []; session.restorationBytes = 0; session.restorationError = '';
    this.releaseChannel(session); session.busy = false; session.updating = false; session.attemptPassword = '';
    this.setStatus(session, $r('app.string.agent_disconnected_234'));
    this.setError(session, '', session.snapshot ? $r('app.string.agent_remote_tasks_continue_running_reconnect_to_sync_results_235') : undefined);
    // A detached channel's stale auth snapshot would keep covering the conversation.
    session.sshState = { phase: 'closed', message: session.status, fingerprint: '', previousFingerprint: '', keyType: '',
      generation: session.generation, requiresInteraction: false };
    this.publish(session);
  }
  async deleteRemoteSession(task: TaskSession, host: HostProfile): Promise<void> {
    const record = this.cache.get(task.id); const session = this.sessions.get(task.id);
    if (session?.busy || session?.sending || session?.snapshot?.activeRunId || record.pending || record.control || record.fork)
      throw new Error(localized($r('app.string.agent_this_session_has_running_or_unconfirmed_operations_restore_it_236')));
    this.disconnect(task.id);
    const remote = new NetworkProxyRemote(this.context, (): void => {}, 'session.delete', 'session-delete');
    try {
      const result = await remote.request(host, 'session.delete', {sessionId: task.id, projectId: task.projectId, cwd: task.directory});
      if (result.deleted !== true || result.sessionId !== task.id) throw new Error(localized($r('app.string.agent_remote_deletion_was_not_confirmed_phone_records_are_preserved_237')));
    } finally { remote.dispose(); }
  }
  assertCanForget(taskId: string): void {
    const record = this.cache.get(taskId);
    if (!record.enabled) return;
    const session = this.session(taskId);
    if (!session.connected || !session.snapshot) throw new Error(localized($r('app.string.agent_restore_and_reconnect_this_session_to_confirm_remote_task_238')));
    if (session.busy || session.sending || session.snapshot.activeRunId || record.pending || record.control || record.fork)
      throw new Error(localized($r('app.string.agent_this_session_has_running_or_unconfirmed_tasks_resolve_them_239')));
  }
  assertCanArchive(taskId: string): void {
    const record = this.cache.get(taskId); const session = this.sessions.get(taskId);
    if (session?.busy || session?.sending || session?.connecting || session?.snapshot?.activeRunId || record.pending || record.control || record.fork)
      throw new Error(localized($r('app.string.agent_this_session_has_running_or_unconfirmed_operations_resolve_them_240')));
  }
  eraseLocalHistory(taskId: string): void {
    this.disconnect(taskId); this.cache.remove(taskId); this.sessions.delete(taskId);
  }
  forget(taskId: string): void {
    this.disconnect(taskId); this.sessions.delete(taskId);
    // The workspace deletion is already durable; an orphan routing record must not undo it.
    try { this.cache.remove(taskId); } catch (_) {}
  }
  detachAll(): void { this.sessions.forEach((session: ManagedAgent) => this.disconnect(session.taskId)); }
}
