import { deviceInfo } from '@kit.BasicServicesKit';
import { desktopArkWebAvailable, workspaceArkWebAvailable } from '../../../core/browser/LocalBrowserRuntime';
import { copySelectionAsPlainText, groupedSelectionCopy, localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { plainEscape } from '../../../shared/model/AppKeyboard';
import { WindowChrome, emptyWindowChrome } from '../../../shared/model/WindowChrome';
import { WindowHeader } from '../../../shared/components/WindowHeader';
import { AgentRuntime } from '../../../core/agent/AgentRuntime';
import { AgentModel } from '../../../core/agent/AgentProtocol';
import { AgentErrorKind } from '../../../core/agent/AgentErrorKind';
import { AgentModelPreferences, DefaultModelPreference } from '../../../core/agent/AgentModelPreferences';
import { accountForModel, modelForAccount, sameModelChoice } from '../../../core/agent/AgentModelChoice';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { AgentActivity, AgentQueuedMessage, AgentUsage, AgentResource, AgentHistory, AgentDetail, AgentNavigation, AgentNavigationEntry } from '../../../core/agent/AgentProtocol';
import { ConversationProjectMenu } from './ConversationProjectMenu';
import { ConversationSessionControl } from './ConversationSessionControl';
import { ConversationQueueBar } from './ConversationQueueBar';
import { ComposerActions } from './ComposerActions';
import { ComposerContextPicker } from './ComposerContextPicker';
import { GitBranchChoices } from '../../workspace/service/WorkspaceService';
import { sideChatCommand } from '../model/SideChat';
import { insertResourceCommand } from '../model/ConversationResources';
import { activityLabel } from '../model/ConversationSessionPresentation';
import { TaskAttachment, LOCAL_ATTACHMENT_TARGET, attachmentTarget } from '../../../core/workspace/TaskAttachment';
import { ComposerAttachments } from './ComposerAttachments';
import { common } from '@kit.AbilityKit';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { ProviderIcon } from '../../../shared/components/ProviderIcon';
import { WorkspaceRuntime, WorkspaceHandle } from '../../workspace/service/WorkspaceRuntime';
import { AgentTurnChanges } from '../../../core/agent/AgentProtocol';
import { WorkspaceView } from '../../workspace/service/WorkspaceController';
import { HostProfile } from '../../../core/ssh/HostProfile';
import {
  ChatMessage, TaskSession, ProjectProfile, ToolKind, workspaceKey, isGlobalTask, taskDisplayTitle
} from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { RuntimeUpdateView } from '../../../core/agent/RemoteRuntimeUpdates';
import { RuntimeUpdateBanner } from './RuntimeUpdateBanner';
import { IconButton } from '../../../shared/components/IconButton';
import { StatusChip } from '../../../shared/components/StatusChip';
import { haptic, HapticKind } from '../../../shared/model/Haptics';
import { agentSupportsFastMode, agentProviderLabel, AgentAccountInfo, AgentProvider, agentProviderModels, agentAccountModels, agentSessionModelId, agentThinkingLevels, agentModelThinkingLevel, agentThinkingLabel } from '../../../core/agent/AgentAccount';
import { AgentProviderModel } from '../../../core/agent/AgentProviderCatalog';
import { AgentConnectionPane } from './AgentConnectionPane';
import { FeedbackTarget } from '../../settings/model/FeedbackTarget';
import { ModelPickerCard } from './ModelPickerCard';
import { ComposerTextArea } from './ComposerTextArea';
import { ComposerCard } from './ComposerCard';
import { ComposerPrimaryAction } from './ComposerPrimaryAction';
import { VoiceInputState } from '../service/VoiceInputController';
import { VoiceInputWaveform } from './VoiceInputWaveform';
import { emptyVoiceLevels, voiceElapsedLabel, voiceInputStatusLabel } from '../model/VoiceInputWaveform';
import { modelDisplayName } from '../model/ModelPickerPresentation';
import { ChatMessageState, ChatContentBlockState, updateChatMessages } from '../model/MarkdownPresentation';
import { ConversationListItem } from './ConversationListItem';
import { ConversationListData, ConversationListRow } from '../model/ConversationListData';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { LengthMetrics, SelectionContainer, SelectionContainerAttribute, SelectionContainerController } from '@kit.ArkUI';
import { conversationDisplayMessages, ConversationDisplayMessage } from '../model/ConversationPresentation';
import { ConversationNavigator } from './ConversationNavigator';
import { ConversationAnchor, ConversationNavigationCache, conversationAnchors, indexedConversationAnchors } from '../model/ConversationNavigation';
import { ChatTextSelection, ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { windowSupportsSplit } from '../../../shared/model/WindowLayout';

interface ConversationReadingPosition { rowId: string; offset: number; }
interface ForkReadingPosition { rowId: string; offset: number; following: boolean; unseen: boolean; }

/** Remote Agent conversation. Layout changes never create or stop a remote run. */
@Component
export struct ConversationPane {
  @StorageProp('appLanguageRevision') @Watch('onLanguageChanged') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @StorageProp('workbenchWindowChrome') private windowChrome: WindowChrome = emptyWindowChrome();
  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @StorageProp('workbenchKeyboardVisible') private keyboardVisible: boolean = false;
  @State private resourceRequest: number = 0;
  @State private composerFocused: boolean = false;
  @State private resolvedDirectory: string = '';
  private voiceStatusLabel(): string { this.appLanguageRevision; return voiceInputStatusLabel(this.voiceInput.status); }

  @Prop
  @Watch('onTaskChanged')
  task: TaskSession;
  @Prop @Watch('syncBranchContext') host: HostProfile | undefined = undefined;
  @StorageProp('defaultAgentModel') private defaultModelPreference: DefaultModelPreference = {};
  @Prop selectedModel: AgentModel | undefined = undefined;
  @Prop modelSelectionError: string = '';
  @Prop promptSuggestion: string = '';
  @Prop identitySendPending: boolean = false;
  @Prop identitySendError: string = '';
  onDraftComposition: (id: string) => void = (): void => {};
  onAcceptPromptSuggestion: (id: string, text: string) => void = (): void => {};
  @Prop agentStatus: string = '';
  @Prop agentError: string = '';
  @Prop hiShellOffline: boolean = false;
  @Prop sshDisconnected: boolean = false;
  @Prop failureCode: string = '';
  @Prop agentErrorKind: AgentErrorKind = 'connection';
  @Prop @Watch('onConnectionChanged') agentConnected: boolean = false;
  @Prop agentBusy: boolean = false;
  @Prop agentConnectionBusy: boolean = false;
  @Prop agentRemoteSetup: boolean = false;
  @Prop runtimeUpdate: RuntimeUpdateView | undefined = undefined;
  onRetryRuntimeUpdate: () => void = (): void => {};
  @Prop agentNeedsInteraction: boolean = false;
  @Prop @Watch('onExecutionStateChanged') agentRunning: boolean = false;
  @Prop @Watch('onExecutionStateChanged') agentStatePending: boolean = false;
  @Prop capabilities: string[] = [];
  @Prop @Watch('onHistoryChanged') history: AgentHistory | undefined = undefined;
  @State private historyLoading: boolean = false;
  @State private historyError: string = '';
  onHistory: (taskId: string, direction: 'before' | 'after' | 'latest' | 'around', entryId?: string) => Promise<void> = async () => {};
  onNavigation: (taskId: string) => Promise<AgentNavigation> = async () => { throw new Error(this.localized($r('app.string.chat_connect_to_the_chat_first'))); };
  onReadDetail: (taskId: string, ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error(this.localized($r('app.string.chat_connect_to_the_chat_first'))); };
  onOpenTurnDiff: (taskId: string, turnId: string, path: string) => void = () => {};
  onReadChanges: (taskId: string, turnId?: string, path?: string) => Promise<AgentTurnChanges> = async () => { throw new Error(this.localized($r('app.string.chat_connect_to_the_chat_first'))); };
  private historyEpoch: number = 0;
  // ArkUI may deliver the parent's updated task one frame after the history RPC promise resolves.
  private historyPresentationPending: boolean = false;
  private historyDirection: 'before' | 'after' | 'latest' | 'around' = 'before';
  private historyEntry: string = '';
  private pendingNavigationEntry: string = '';
  private pendingLatest: boolean = false;
  private edgeDirection: 'before' | 'after' | '' = '';
  private edgeRequest: string = '';
  private edgeTimer: number = -1;
  private async loadHistory(direction: 'before' | 'after' | 'latest' | 'around', entryId?: string): Promise<void> {
    if (this.historyLoading) return;
    const taskId = this.task.id, epoch = ++this.historyEpoch; this.historyLoading = true; this.historyError = '';
    this.historyDirection = direction;
    this.historyEntry = entryId ?? '';
    this.pendingNavigationEntry = direction === 'around' ? entryId ?? '' : '';
    this.pendingLatest = direction === 'latest';
    this.historyPresentationPending = true;
    this.cancelNavigation(); this.cancelScroll();
    // Freeze following before the parent installs a prepended page; native visible-position retention handles insertion.
    this.followLatest = false; this.rememberReadingAnchor(); this.rememberScrollOffset();
    try {
      await this.onHistory(taskId, direction, entryId);
      if (this.task.id === taskId && epoch === this.historyEpoch) {
        this.refreshList();
        if (!this.finishHistoryNavigation()) { this.scheduleScroll(); this.scheduleMeasurements(); }
      }
    } catch (error) {
      if (this.task.id === taskId && epoch === this.historyEpoch) {
        this.historyPresentationPending = false; this.historyError = (error as Error).message;
        this.pendingNavigationEntry = ''; this.pendingLatest = false;
      }
    }
    finally {
      if (epoch === this.historyEpoch) { this.historyLoading = false; this.finishHistoryNavigation(); this.scheduleEdgeHistory(); }
    }
  }
  @Prop queue: AgentQueuedMessage[] = [];
  onDismissQueued: (requestId: string) => Promise<void> = async () => {};
  @Prop usage: AgentUsage | undefined = undefined;
  @Prop activity: AgentActivity | undefined = undefined;
  @State private queueMode: 'steer' | 'followUp' = 'followUp';
  @State @Watch('scheduleReplySeen') private queueModeOpen: boolean = false;
  private globalSession(): boolean { return isGlobalTask(this.task); }
  private inForkPreview(): boolean { return this.task.forkDraft !== undefined; }
  private forkMessageId(): string { return this.task.forkDraft?.messageId ?? ''; }
  private forkSourceLabel(): string { return this.task.forkDraft?.sourceLabel ?? ''; }
  @Prop sourceTitle: string = '';
  @Prop messageActionError: string = '';
  onReturnToSource: (id: string) => void = () => {};
  onCancelFork: () => void = () => {};
  private displayedForkId: string = '';
  private forkReadingPositions: Map<string, ForkReadingPosition> = new Map<string, ForkReadingPosition>();
  onEnqueue: (mode: 'steer' | 'followUp') => void = () => {};
  onCancelQueued: (requestId: string) => void = () => {};
  onSteerQueued: (requestId: string) => Promise<void> = async () => {};
  onCompact: () => void = () => {};
  onFork: (messageId: string) => void = () => {};
  onEdit: (messageId: string) => void = () => {};
  onContinue: () => Promise<void> = async () => {};
  @State private recoveryError: string = '';
  @State private recovering: boolean = false;
  @Prop @Watch('onRecoveryChanged') interrupted: boolean = false;
  @Prop @Watch('onRecoveryChanged') recoveryBlocked: boolean = false;
  @Prop @Watch('onRecoveryChanged') failedRun: boolean = false;
  onFeedback: (target: FeedbackTarget) => void = () => {};
  @Prop feedbackConnectionId: string = '';
  @Prop feedbackSendingId: string = '';
  @Prop feedbackSentIds: string[] = [];
  @Prop accounts: AgentAccountInfo[] = [];
  @Prop selectedAccountId: string = '';
  @Prop selectedModelId: string = '';
  @Prop selectedThinkingLevel: string = '';
  @Prop selectedFastMode: boolean = false;
  @Prop projectsVisible: boolean = false;
  @Prop canChooseContext: boolean = false;
  @Prop contextChanging: boolean = false;
  @Prop contextHosts: HostProfile[] = [];
  @Prop contextProjects: ProjectProfile[] = [];
  onContextProject: (taskId: string, projectId: string) => void = () => {};
  onContextGlobal: (taskId: string) => void = () => {};
  onContextNewProject: (taskId: string, hostId: string) => void = () => {};
  onContextNewHost: () => void = () => {};
  onContextBranches: (taskId: string) => Promise<GitBranchChoices> = async () => ({ currentRef: '', head: '', branches: [] });
  onContextBranch: (taskId: string, ref: string, currentRef: string, head: string) => Promise<void> = async () => {};
  @Prop toolsVisible: boolean = false;
  @Prop showDockToggle: boolean = false;
  @Prop dockOpen: boolean = false;
  onToggleDock: () => void = () => {};
  @Prop sidebarOpen: boolean = false;
  /** Wide layouts dock the sidebar behind an edge handle; narrow ones open it from the header. */
  onManageHost: (host: HostProfile) => void = () => {};
  onManageProject: (id: string) => void = () => {};
  onManageCurrent: () => void = (): void => {};
  onQuoteReply: (taskId: string, text: string, side: boolean) => void = (): void => {};
  onOpenSidebar: () => void = () => {};
  @Prop toolKind: ToolKind = 'terminal';
  @Prop viewportWidth: number = 600;
  @Prop viewportHeight: number = 800;
  @Prop @Watch('onPaneVisibilityChanged') paneVisible: boolean = true;
  @State @Watch('scheduleReplySeen') private projectMenuOpen: boolean = false;
  @State @Watch('scheduleReplySeen') private modelPickerOpen: boolean = false;
  @Prop @Watch('onAuxiliaryContentChanged') executionHistory: string[] = [];
  onConnectAgent: () => void = (): void => {};
  onAccounts: () => void = (): void => {};
  onSelectModel: (accountId: string, modelId: string, thinkingLevel?: string, fastMode?: boolean) => void = (_accountId: string, _modelId: string, _thinkingLevel?: string, _fastMode?: boolean): void => {};
  onStop: () => void = (): void => {};
  onDraft: (value: string, taskId: string) => void = (_value: string, _taskId: string): void => {};
  onSend: (continueBrowser?: boolean) => void = (_continueBrowser?: boolean): void => {};
  onOpenTool: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  @Prop attachmentsBusy: boolean = false;
  onAddAttachments: () => void = (): void => {};
  onAddImages: () => void = (): void => {};
  onResources: () => Promise<AgentResource[]> = async () => [];
  onRestoreQueuedImages: (entry: AgentQueuedMessage) => void = () => {};
  onRemoveAttachment: (id: string) => void = (_id: string): void => {};
  onRetryAttachment: (id: string) => void = (_id: string): void => {};
  onVoice: () => void = (): void => {};
  onVoiceFinish: () => void = (): void => {};
  onVoiceCancel: () => void = (): void => {};
  @Prop voiceInput: VoiceInputState = { taskId: '', busy: false, status: '', seconds: 0, permissionRequired: false,
    levels: emptyVoiceLevels(), levelAvailable: false };
  private voiceActive(): boolean { return this.voiceInput.taskId === this.task.id && this.voiceInput.busy; }
  onToggleTools: () => void = (): void => {};
  onReplySeen: (taskId: string, replyId: string) => void = (): void => {};
  private replySeenTimer: number = -1;
  private replySeenEpoch: number = 0;
  /** The run the user is watching in this pane; its result gets a haptic only while it stays in view. */
  private watchedRunId: string = '';

  private messageScroller: Scroller = new Scroller();
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  private transcriptSelection?: SelectionContainerController;
  private clearTranscriptSelection = (): void => { this.transcriptSelection?.clearTextSelection(); };

  private transcriptSelectionController(): SelectionContainerController {
    if (!this.transcriptSelection) this.transcriptSelection = new SelectionContainerController();
    return this.transcriptSelection;
  }

  private onTranscriptSelection(parts: string[]): void {
    ChatTextSelection.groupChanged(this.clearTranscriptSelection, parts.some((part: string): boolean => part.length > 0));
  }
  private visibleTaskId: string = '';
  private auxiliaryContent: string = '';
  private auxiliaryBaseline: boolean = false;
  private auxiliaryTimer: number = -1;
  private scrollTimer: number = -1;
  private readingPositions: Map<string, ConversationReadingPosition> = new Map<string, ConversationReadingPosition>();
  private listData: ConversationListData = new ConversationListData();
  private listTimer: number = -1;
  private firstVisible: number = 0;
  private lastVisible: number = -1;
  @State private visibleAnchorEnd: number = -1;
  private anchorRows: number[] = [];
  private mountedAnchorIndices: number[] = [];
  private navigationEntries: AgentNavigationEntry[] = [];
  private directoryAnchors: ConversationAnchor[] = [];
  private messagesByEntry: Map<string, ChatMessage> = new Map<string, ChatMessage>();
  private navigationEpoch: number = 0;
  private navigationKey: string = '';
  @State private navigationRevision: string = '';
  @State private navigationReady: boolean = false;
  @State private navigationLoading: boolean = false;
  @State private navigationError: string = '';
  private followByTask: Map<string, boolean> = new Map<string, boolean>();
  private expandedProcesses: Set<string> = new Set<string>();
  private awayProcesses: Set<string> = new Set<string>();
  private expandedFileLists: Set<string> = new Set<string>();
  private fileChangesByTurn: Map<string, AgentTurnChanges> = new Map<string, AgentTurnChanges>();
  private processRunning: Map<string, boolean> = new Map<string, boolean>();
  private autoCollapsedProcess: string = '';
  private pendingProcessCollapses: Set<string> = new Set<string>();
  private leadingProcessIds: Map<string, string> = new Map<string, string>();
  private expandedContentByTask: Map<string, Set<string>> = new Map<string, Set<string>>();
  private readingAnchorId: string = '';
  private readingAnchorOffset: number = 0;
  @State private displayedMessages: ChatMessageState[] = [];
  @State private followLatest: boolean = true;
  @State private hasUnseenOutput: boolean = false;
  @State private executionExpanded: boolean = false;
  private restoringScroll: boolean = false;
  private userScrolling: boolean = false;
  private userScrollAtEnd: boolean = true;
  private scrollSuspended: boolean = false;
  private scrollRestorePending: boolean = false;
  private restoreFrame: FrameUpdate = new FrameUpdate(true);
  private navigationCache: ConversationNavigationCache = new ConversationNavigationCache();
  private measureFrame: FrameUpdate = new FrameUpdate(true);
  private navigationActive: boolean = false;
  private navigationWasFollowing: boolean = false;
  private navigatorVisibleTasks: Set<string> = new Set<string>();
  private conversationTurns: number = 0;
  @State private navigatorLatched: boolean = false;
  @State private anchors: ConversationAnchor[] = [];
  @State private activeAnchor: number = 0;
  @State private inlineSessionPath: boolean = false;
  @State private historyWidth: number = 0;
  @State private historyHeight: number = 0;
  @StorageProp('workbenchForeground') @Watch('onForegroundChanged') private branchForeground: boolean = true;
  @State private gitBranch: string = '';
  private branchHandle?: WorkspaceHandle;
  private branchKey: string = '';
  private detachBranch?: () => void;
  private branchTimer: number = -1;
  private branchTaskStatus: string = '';
  private contentHeight: number = 0;
  private scrollViewportHeight: number = 0;
  @State private composerComposing: boolean = false;

  aboutToAppear(): void {
    this.replySeenEpoch += 1;
    this.onTaskChanged();
    this.syncScrollVisibility();
  }

  aboutToDisappear(): void {
    this.historyEpoch += 1; this.historyLoading = false; this.historyPresentationPending = false;
    this.navigationEpoch += 1;
    if (this.navigationLoading) this.navigationKey = '';
    this.navigationLoading = false; this.cancelEdgeHistory();
    this.replySeenEpoch += 1; this.cancelReplySeen();
    this.rememberContentDisclosure();
    this.clearBranchContext();
    if (this.transcriptSelection) ChatTextSelection.releaseGroup(this.clearTranscriptSelection);
    this.selections.dispose();
    this.cancelMeasurements();
    this.cancelListRefresh();
    this.cancelAuxiliaryUpdate();
    this.suspendScroll();
  }

  /** Relabel existing observed rows without replacing the task, draft, or list identities. */
  private onLanguageChanged(): void {
    if (!this.visibleTaskId || this.visibleTaskId !== this.task.id) return;
    this.rememberReadingAnchor(); this.rememberScrollOffset();
    const visible = conversationDisplayMessages(this.previewMessages(), this.running() && !this.inForkPreview(), this.task.agentRunId, this.showRecoveryRow());
    this.displayedMessages = updateChatMessages(this.displayedMessages, visible);
    this.directoryAnchors = indexedConversationAnchors(this.navigationEntries, []);
    this.refreshAnchors(); this.refreshList();
    this.scheduleScroll(); this.scheduleMeasurements();
  }

  private onTaskChanged(): void {
    const switched = this.visibleTaskId !== this.task.id;
    if (switched || this.running()) this.recoveryError = '';
    if (switched) {
      if (this.transcriptSelection) ChatTextSelection.releaseGroup(this.clearTranscriptSelection);
      // Remember live processes that finish while the user is in another session; returning must not pop them open.
      this.displayedMessages.forEach((message: ChatMessageState) => {
        if (message.kind === 'process' && message.running) this.awayProcesses.add(this.visibleTaskId + ':' + message.id);
      });
      this.historyEpoch += 1; this.historyLoading = false; this.historyError = ''; this.historyPresentationPending = false;
      this.navigationEpoch += 1; this.navigationEntries = []; this.directoryAnchors = []; this.navigationKey = ''; this.navigationRevision = '';
      this.navigationLoading = false; this.navigationReady = false; this.navigationError = '';
      this.pendingNavigationEntry = ''; this.pendingLatest = false; this.edgeDirection = ''; this.edgeRequest = ''; this.cancelEdgeHistory();
      this.replySeenEpoch += 1; this.cancelReplySeen();
      this.rememberContentDisclosure(); this.composerFocused = false; this.rememberScrollOffset(); this.cancelListRefresh();
    }
    const forkId = this.inForkPreview() ? this.forkMessageId() : '';
    const forkChanged = !switched && this.displayedForkId !== forkId;
    if (forkChanged && forkId && !this.displayedForkId) {
      this.rememberReadingAnchor();
      this.forkReadingPositions.set(this.task.id, { rowId: this.readingAnchorId, offset: this.readingAnchorOffset,
        following: this.followLatest, unseen: this.hasUnseenOutput });
    }
    const visible = conversationDisplayMessages(this.previewMessages(), this.running() && !this.inForkPreview(), this.task.agentRunId, this.showRecoveryRow());
    this.retainLeadingProcessIds(visible);
    const contentChanged = switched || this.messagesChanged(visible);
    const tail = visible[visible.length - 1];
    const previousTail = this.displayedMessages[this.displayedMessages.length - 1];
    const tailChanged = !!tail && (!previousTail || previousTail.id !== tail.id || !previousTail.matches(tail));
    if (contentChanged) {
      this.displayedMessages = updateChatMessages(switched ? [] : this.displayedMessages, visible);
      this.restoreContentDisclosure();
      this.displayedMessages.forEach((message: ChatMessageState) => this.syncProcessDisclosure(message));
    }
    if (switched) this.navigationCache.clear();
    if (contentChanged) {
      this.refreshAnchors();
    }
    if (switched) {
      this.composerComposing = false; this.queueMode = 'steer';
      this.projectMenuOpen = false; this.modelPickerOpen = false; this.queueModeOpen = false;
      this.cancelNavigation();
      this.cancelScroll();
      this.cancelMeasurements();
      this.activeAnchor = 0; this.visibleAnchorEnd = -1; this.contentHeight = 0;
      this.firstVisible = 0; this.lastVisible = -1;
      this.readingAnchorId = ''; this.readingAnchorOffset = 0;
      this.userScrolling = false;
      this.executionExpanded = false;
      this.visibleTaskId = this.task.id;
      this.cancelAuxiliaryUpdate(); this.auxiliaryBaseline = false; this.onAuxiliaryContentChanged();
      this.navigatorLatched = this.navigatorVisibleTasks.has(this.task.id);
      this.followLatest = this.followByTask.get(this.task.id) ?? true;
      this.hasUnseenOutput = false;
      this.refreshList();
      const reading = this.readingPositions.get(this.task.id);
      this.readingAnchorId = reading?.rowId ?? ''; this.readingAnchorOffset = reading?.offset ?? 0;
      this.scheduleScroll();
    } else if (contentChanged) {
      this.scheduleListRefresh();
      if (!this.historyPresentationPending || tailChanged) this.onAgentContentChanged();
      this.historyPresentationPending = false;
    } else if (this.branchTaskStatus !== this.task.status) {
      this.refreshList();
    }
    if (forkChanged) {
      this.cancelNavigation(); this.cancelScroll(); this.userScrolling = false; this.refreshList();
      const reading = forkId ? undefined : this.forkReadingPositions.get(this.task.id);
      this.followLatest = reading?.following ?? true; this.hasUnseenOutput = reading?.unseen ?? false;
      this.readingAnchorId = reading?.rowId ?? ''; this.readingAnchorOffset = reading?.offset ?? 0;
      this.scheduleScroll();
    }
    this.displayedForkId = forkId;
    if (switched || this.branchTaskStatus !== this.task.status) {
      this.branchTaskStatus = this.task.status; this.syncBranchContext();
    }
    this.updateNavigatorEligibility();
    this.syncNavigation(); this.finishHistoryNavigation();
    this.scheduleReplySeen();
    this.observeRun(switched);
  }

  /** Session switches, initial loads and history pages never finish a watched run; only its own settlement does. */
  private observeRun(switched: boolean): void {
    const runId = this.task.agentRunId ?? '';
    const watching = this.agentConnected && !this.agentStatePending && this.scrollVisible() && !this.inForkPreview();
    if (!switched && watching && this.watchedRunId && runId !== this.watchedRunId) {
      const outcome = this.runOutcome(this.watchedRunId);
      if (outcome) haptic(outcome);
    }
    this.watchedRunId = watching ? runId : '';
  }

  /** The last reply of a settled run decides: completed, failed (or errored), or a silent user stop. */
  private runOutcome(runId: string): HapticKind | undefined {
    for (let index = this.task.messages.length - 1; index >= 0; index--) {
      const message = this.task.messages[index];
      if (message.role !== 'assistant' || message.runId !== runId) continue;
      if (message.status === 'failed' || message.error) return 'failure';
      return message.status === 'completed' ? 'success' : undefined;
    }
    return undefined;
  }

  private onConnectionChanged(): void {
    // A run that settles while disconnected is only replayed by the next sync, so it is no longer watched.
    if (!this.agentConnected) this.watchedRunId = '';
    this.syncBranchContext();
  }

  private cancelReplySeen(): void {
    if (this.replySeenTimer !== -1) clearTimeout(this.replySeenTimer);
    this.replySeenTimer = -1;
  }
  private scheduleReplySeen(): void {
    if (!this.task.unreadReplyId || !this.scrollVisible() || this.scrollRestorePending || this.replySeenTimer !== -1) return;
    const taskId = this.task.id, replyId = this.task.unreadReplyId, epoch = this.replySeenEpoch;
    this.replySeenTimer = setTimeout((): void => {
      this.replySeenTimer = -1;
      if (epoch !== this.replySeenEpoch || taskId !== this.visibleTaskId || taskId !== this.task.id) return;
      if (replyId !== this.task.unreadReplyId) { this.scheduleReplySeen(); return; }
      if (!this.scrollVisible() || this.scrollRestorePending || this.inForkPreview() ||
        this.projectMenuOpen || this.modelPickerOpen || this.queueModeOpen || this.listTimer !== -1 || this.scrollViewportHeight <= 0) return;
      // A selected conversation, its header, or merely following the tail does not mean its reply was displayed.
      for (let index = this.firstVisible; index <= Math.min(this.lastVisible, this.listData.totalCount() - 1); index++) {
        const row = this.listData.getData(index);
        if (row.messageId === replyId && (row.kind === 'markdown' || row.kind === 'replyActions' ||
          (row.kind === 'content' && row.content?.type === 'image'))) {
          this.onReplySeen(taskId, replyId); return;
        }
      }
    }, 16);
  }

  private retainLeadingProcessIds(messages: ConversationDisplayMessage[]): void {
    // A page can start midway through a turn. Loading its question must not replace the mounted process/details.
    messages.forEach((message: ConversationDisplayMessage): void => {
      if (message.kind !== 'process') return;
      const known = message.items?.find((item) => this.leadingProcessIds.has(this.task.id + ':' + item.id));
      if (known) message.id = this.leadingProcessIds.get(this.task.id + ':' + known.id)!;
    });
    const leading = messages[0], block = leading?.kind === 'process' ? leading.items?.[0] : undefined;
    if (block) this.leadingProcessIds.set(this.task.id + ':' + block.id, leading.id);
  }

  private messagesChanged(messages: ConversationDisplayMessage[]): boolean {
    if (this.displayedMessages.length !== messages.length) return true;
    return messages.some((message: ConversationDisplayMessage, index: number) => {
      const displayed = this.displayedMessages[index];
      return displayed.id !== message.id || !displayed.matches(message);
    });
  }

  private hasStructuredProcess(): boolean {
    return this.displayedMessages.some((message: ChatMessageState) =>
      message.items.some((item) => item.type === 'toolCall'));
  }

  private beforeDisclosure(): void {
    ChatTextSelection.dismiss(); this.cancelScroll();
    this.followLatest = false; this.navigationActive = false;
    this.rememberReadingAnchor(); this.rememberScrollOffset();
  }

  private readingProcess(message: ChatMessageState): boolean {
    if (ChatTextSelection.hasSelection()) return true;
    const current = this.visibleTaskId === this.task.id;
    const following = current ? this.followLatest : this.followByTask.get(this.task.id) ?? true;
    const anchor = current ? this.readingAnchorId : this.readingPositions.get(this.task.id)?.rowId ?? '';
    return !following && (anchor === this.task.id + ':' + message.id + ':process' ||
      message.items.some((block: ChatContentBlockState): boolean => anchor.startsWith(this.task.id + ':' + block.id + ':')));
  }

  private syncProcessDisclosure(message: ChatMessageState): void {
    if (message.kind !== 'process') return;
    const key = this.task.id + ':' + message.id;
    if (!this.inForkPreview()) {
      const wasRunning = this.processRunning.get(key);
      const wasAway = this.awayProcesses.has(key);
      const unsuccessful = message.status === 'failed' || message.status === 'interrupted';
      if (message.running) {
        this.pendingProcessCollapses.delete(key);
        if (this.autoCollapsedProcess === key) this.autoCollapsedProcess = '';
        // The user is watching the live run again; future failures should be able to reveal progress.
        if (wasAway) this.awayProcesses.delete(key);
        // Live runs start folded: keep the process header and latest activity only until the user expands it.
        if (wasRunning !== true) this.expandedProcesses.delete(key);
      } else if (unsuccessful) {
        // Failed and interrupted runs stay folded like successful ones; the header retains the outcome.
        if (wasAway) { this.awayProcesses.delete(key); this.expandedProcesses.delete(key); }
        this.pendingProcessCollapses.delete(key);
        if (this.autoCollapsedProcess === key) this.autoCollapsedProcess = '';
      } else {
        if (wasAway) this.awayProcesses.delete(key);
        if (wasRunning === true) this.pendingProcessCollapses.add(key);
      }
      if (this.pendingProcessCollapses.has(key) && message.status === 'completed' && !this.readingProcess(message)) {
        this.pendingProcessCollapses.delete(key); this.expandedProcesses.delete(key); this.autoCollapsedProcess = key;
        const expanded = this.expandedContentByTask.get(this.task.id);
        message.items.forEach((block: ChatContentBlockState) => { block.expanded = false; expanded?.delete(block.id); });
      }
      this.processRunning.set(key, message.running);
    }
    message.expanded = this.expandedProcesses.has(key);
    message.filesExpanded = this.expandedFileLists.has(key);
    const files = this.fileChangesByTurn.get(this.task.id + ':' + message.turnId);
    if (files && !message.filesLoaded) message.loadFileChanges(files);
  }

  private settleProcessCollapses(): boolean {
    if (this.inForkPreview() || this.pendingProcessCollapses.size === 0) return false;
    const before = this.pendingProcessCollapses.size;
    this.displayedMessages.forEach((message: ChatMessageState) => this.syncProcessDisclosure(message));
    if (this.pendingProcessCollapses.size === before) return false;
    this.refreshList(); this.scheduleMeasurements();
    return true;
  }

  private toggleProcess(message: ChatMessageState): void {
    this.beforeDisclosure();
    message.expanded = !message.expanded;
    const key = this.task.id + ':' + message.id;
    this.pendingProcessCollapses.delete(key);
    if (this.autoCollapsedProcess === key) this.autoCollapsedProcess = '';
    if (message.expanded) this.expandedProcesses.add(key); else this.expandedProcesses.delete(key);
    this.refreshList(); this.scheduleMeasurements();
  }

  private openProcessFile(message: ChatMessageState, path: string): void {
    if (!message.turnId || !this.displayedMessages.includes(message) || !message.changedFiles.some(file => file.path === path)) return;
    this.rememberReadingAnchor(); this.rememberScrollOffset();
    this.onOpenTurnDiff(this.task.id, message.turnId, path);
  }
  private toggleFiles(message: ChatMessageState): void {
    this.beforeDisclosure();
    const key = this.task.id + ':' + message.id;
    if (this.expandedFileLists.has(key)) this.expandedFileLists.delete(key);
    else this.expandedFileLists.add(key);
    message.filesExpanded = this.expandedFileLists.has(key);
    if (message.filesExpanded && !message.filesLoaded) this.loadFileChanges(message);
    this.refreshList(); this.scheduleMeasurements();
  }
  private async loadFileChanges(message: ChatMessageState): Promise<void> {
    if (message.filesLoading || message.filesLoaded || !message.turnId) return;
    const taskId = this.task.id, turnId = message.turnId;
    message.filesLoading = true; message.filesError = ''; this.refreshList();
    try {
      const changes = await this.onReadChanges(taskId, turnId);
      if (changes.state !== 'completed') throw new Error(changes.error || this.localized($r('app.string.chat_this_turn_s_diff_has_not_been_saved')));
      this.fileChangesByTurn.set(taskId + ':' + turnId, changes);
      if (message.turnId === turnId) message.loadFileChanges(changes);
    } catch (error) { if (message.turnId === turnId) message.filesError = (error as Error).message; }
    finally {
      if (message.turnId === turnId) message.filesLoading = false;
      if (this.task.id === taskId && this.displayedMessages.includes(message)) {
        this.beforeDisclosure(); this.refreshList(); this.scheduleMeasurements();
      }
    }
  }

  private rememberContentDisclosure(): void {
    if (!this.visibleTaskId) return;
    const expanded = this.expandedContentByTask.get(this.visibleTaskId) ?? new Set<string>();
    let readingBlock = '';
    this.displayedMessages.forEach((message: ChatMessageState) => {
      if (message.errorExpanded) expanded.add(message.id + ':error'); else expanded.delete(message.id + ':error');
      message.items.concat(message.blocks).forEach((block) => {
        if (block.type !== 'toolCall' && block.type !== 'thinking' && !(block.type === 'text' && block.detailRef)) return;
        if (block.expanded) expanded.add(block.id); else expanded.delete(block.id);
        if (block.expanded && this.readingAnchorId.startsWith(this.visibleTaskId + ':' + block.id + ':')) readingBlock = block.id;
      });
    });
    // Retain recent disclosures, plus the current reading block, without caching entire transcripts.
    if (readingBlock) { expanded.delete(readingBlock); expanded.add(readingBlock); }
    const retained = new Set<string>(Array.from(expanded).slice(-512));
    this.expandedContentByTask.delete(this.visibleTaskId);
    if (retained.size > 0) this.expandedContentByTask.set(this.visibleTaskId, retained);
    while (this.expandedContentByTask.size > 32) {
      this.expandedContentByTask.delete(Array.from(this.expandedContentByTask.keys())[0]);
    }
  }

  private restoreContentDisclosure(): void {
    const expanded = this.expandedContentByTask.get(this.task.id);
    if (!expanded) return;
    const active = new Set<string>();
    this.displayedMessages.forEach((message: ChatMessageState) => {
      active.add(message.id + ':error'); message.errorExpanded = expanded.has(message.id + ':error');
      message.items.concat(message.blocks).forEach((block) => {
        if (block.type !== 'toolCall' && block.type !== 'thinking' && !(block.type === 'text' && block.detailRef)) return;
        active.add(block.id); block.expanded = expanded.has(block.id);
      });
    });
    // Fork preview temporarily hides later blocks; they remain available when preview is cancelled.
    if (!this.inForkPreview()) expanded.forEach((id: string) => { if (!active.has(id)) expanded.delete(id); });
    this.expandedContentByTask.delete(this.task.id);
    if (expanded.size > 0) this.expandedContentByTask.set(this.task.id, expanded);
  }

  private cancelListRefresh(): void { if (this.listTimer !== -1) clearTimeout(this.listTimer); this.listTimer = -1; }
  private scheduleListRefresh(): void {
    if (this.listTimer !== -1) return;
    const taskId = this.visibleTaskId;
    this.listTimer = setTimeout((): void => {
      this.listTimer = -1;
      if (taskId === this.visibleTaskId) { this.refreshList(); this.scheduleMeasurements(); }
    }, 40);
  }
  private refreshList(): void {
    this.cancelListRefresh();
    this.listData.update(this.task.id, this.displayedMessages, this.recoveryMessageId());
    this.messagesByEntry.clear();
    this.task.messages.forEach((message: ChatMessage): void => { if (message.piEntryId) this.messagesByEntry.set(message.piEntryId, message); });
    this.anchorRows = []; this.mountedAnchorIndices = [];
    this.anchors.forEach((anchor: ConversationAnchor, index: number): void => {
      const row = this.anchorRow(anchor);
      if (row >= 0) { this.anchorRows.push(row); this.mountedAnchorIndices.push(index); }
    });
    this.contentHeight = this.listData.estimatedHeight();
    this.finishHistoryNavigation();
    this.scheduleReplySeen();
  }
  private refreshAnchors(): void {
    const visible = conversationDisplayMessages(this.previewMessages(), this.running() && !this.inForkPreview(), this.task.agentRunId, this.showRecoveryRow());
    const loaded = conversationAnchors(visible.filter((message: ConversationDisplayMessage) => message.kind !== 'process'), this.navigationCache);
    this.anchors = this.navigationReady && !this.inForkPreview() ? indexedConversationAnchors(this.navigationEntries, loaded, this.directoryAnchors) : loaded;
    this.conversationTurns = this.anchors.filter((anchor: ConversationAnchor) => anchor.role === 'user').length;
  }
  private anchorRow(anchor: ConversationAnchor): number {
    let row = this.listData.messageIndex(anchor.messageId);
    if (row >= 0 || !anchor.piEntryId) return row;
    const source = this.messagesByEntry.get(anchor.piEntryId);
    if (!source) return -1;
    row = this.listData.messageIndex(source.id);
    if (row >= 0) return row;
    // Introductory replies can be folded into a process summary; keep their native directory target reachable.
    const toolIds = (source.content ?? []).filter((block) => block.type === 'toolCall').map((block) => block.toolCallId ?? '');
    const process = this.displayedMessages.find((message: ChatMessageState) => message.kind === 'process' &&
      message.items.some((item: ChatContentBlockState) => item.id.startsWith(source.id + ':') ||
        item.detailRef.startsWith(anchor.piEntryId + ':') || toolIds.some((id: string) =>
          !!id && item.id === (source.runId ?? source.id) + ':tool:' + id)));
    return process ? this.listData.messageIndex(process.id) : -1;
  }

  private syncNavigation(): void {
    if (!this.agentConnected || !this.scrollVisible() || this.inForkPreview() ||
      (!this.paginatedHistory() && !this.navigationReady)) return;
    const key = this.task.id + ':' + (this.history?.revision ?? this.history?.total ?? 0);
    if (this.navigationKey === key) return;
    this.navigationKey = key; this.navigationLoading = true; this.navigationError = '';
    const taskId = this.task.id, epoch = ++this.navigationEpoch;
    this.onNavigation(taskId).then((index: AgentNavigation): void => {
      if (taskId !== this.task.id || epoch !== this.navigationEpoch) return;
      this.navigationEntries = index.anchors; this.directoryAnchors = indexedConversationAnchors(index.anchors, []);
      this.navigationRevision = index.revision; this.navigationReady = true;
      this.cancelNavigation(); this.refreshAnchors(); this.refreshList(); this.updateActiveAnchor(); this.scheduleMeasurements();
    }).catch((error: Error): void => {
      if (taskId === this.task.id && epoch === this.navigationEpoch) this.navigationError = error.message;
    }).finally((): void => {
      if (epoch === this.navigationEpoch) this.navigationLoading = false;
    });
  }

  private retryNavigation(): void { this.navigationKey = ''; this.syncNavigation(); }
  private contentDisclosureChanged(): void { this.rememberContentDisclosure(); this.refreshList(); this.scheduleMeasurements(); }

  private rememberReadingAnchor(): void {
    if (this.followLatest) { this.readingAnchorId = ''; return; }
    const index = Math.min(this.firstVisible, this.listData.totalCount() - 1);
    if (index < 0) return;
    try {
      const rect = this.messageScroller.getItemRect(index + 1);
      if (rect.height <= 0) return;
      this.readingAnchorId = this.listData.getData(index).id;
      this.readingAnchorOffset = -rect.y;
    } catch (_) {}
  }

  private restoreReadingAnchor(): void {
    if (!this.readingAnchorId || this.followLatest || this.userScrolling || this.navigationActive ||
      !this.scrollVisible() || this.scrollRestorePending) return;
    let index = this.listData.indexOf(this.readingAnchorId);
    if (index < 0) {
      // An evicted disclosure or a shortened diff may remove the saved slice; restore its tool header.
      for (let candidate = 0; candidate < this.listData.totalCount(); candidate++) {
        const row = this.listData.getData(candidate);
        if (row.kind === 'content' && row.content && this.readingAnchorId.startsWith(this.task.id + ':' + row.content.id + ':')) {
          index = candidate; this.readingAnchorId = row.id; this.readingAnchorOffset = 0; break;
        }
      }
    }
    if (index < 0) return;
    this.restoringScroll = true;
    try {
      const rect = this.messageScroller.getItemRect(index + 1);
      if (rect.height > 0) {
        const offset = Math.min(this.readingAnchorOffset, Math.max(0, rect.height - 1));
        const delta = rect.y + offset;
        if (Math.abs(delta) >= 0.5) this.messageScroller.scrollBy(0, delta);
      } else {
        this.messageScroller.scrollToIndex(index + 1, false, ScrollAlign.START,
          { extraOffset: LengthMetrics.vp(this.readingAnchorOffset) });
      }
    } catch (_) {
      this.messageScroller.scrollToIndex(index + 1, false, ScrollAlign.START,
        { extraOffset: LengthMetrics.vp(this.readingAnchorOffset) });
    }
    this.restoringScroll = false;
  }

  private cancelAuxiliaryUpdate(): void {
    if (this.auxiliaryTimer !== -1) clearTimeout(this.auxiliaryTimer);
    this.auxiliaryTimer = -1;
  }

  private onAuxiliaryContentChanged(): void {
    // Parent status updates may carry fresh copies of unchanged arrays. Batch props and compare content.
    if (this.auxiliaryTimer !== -1) return;
    const taskId = this.task.id;
    this.auxiliaryTimer = setTimeout((): void => {
      this.auxiliaryTimer = -1;
      if (taskId !== this.visibleTaskId) return;
      const content = JSON.stringify(this.executionHistory);
      const changed = this.auxiliaryBaseline && this.auxiliaryContent !== content;
      this.auxiliaryContent = content; this.auxiliaryBaseline = true;
      if (changed && !this.hasStructuredProcess()) this.onAgentContentChanged();
    }, 16);
  }

  private onAgentContentChanged(): void {
    if (ChatTextSelection.hasSelection()) {
      this.cancelScroll(); this.followLatest = false; this.rememberReadingAnchor();
      this.hasUnseenOutput = true;
    } else if (this.followLatest) this.scheduleScroll();
    else this.hasUnseenOutput = true;
  }

  private cancelScroll(): void {
    if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer);
    this.scrollTimer = -1;
    this.restoreFrame.cancel(); this.scrollRestorePending = false;
  }

  private scrollVisible(): boolean {
    return this.branchForeground && this.paneVisible && !this.scrollSuspended;
  }

  private suspendScroll(): void {
    if (this.scrollSuspended) return;
    // Scroll-stop is not guaranteed when a gesture is interrupted by backgrounding or hiding.
    // Use the last visible scroll event, not geometry that may already have collapsed to zero.
    this.cancelNavigation();
    if (this.userScrolling) this.followLatest = this.userScrollAtEnd && !this.history?.after;
    this.userScrolling = false;
    this.edgeDirection = ''; this.cancelEdgeHistory();
    this.scrollSuspended = true; this.watchedRunId = '';
    this.cancelReplySeen(); this.cancelScroll(); this.cancelMeasurements(); this.rememberScrollOffset();
  }

  private syncScrollVisibility(): void {
    if (!this.branchForeground || !this.paneVisible) { this.suspendScroll(); return; }
    if (!this.scrollSuspended) return;
    this.scrollSuspended = false;
    this.cancelScroll(); this.cancelMeasurements();
    this.scrollRestorePending = true;
    const taskId = this.visibleTaskId;
    this.restoreFrame.request(this.getUIContext(), (): void => {
      if (taskId !== this.visibleTaskId || !this.scrollVisible()) return;
      this.scrollRestorePending = false;
      // The native list may still report its pre-hide end state; explicitly restore once after layout.
      if (this.followLatest) this.keepLatestInLayout(true); else this.restoreReadingAnchor();
      this.updateNavigatorVisibility(); this.updateActiveAnchor(); this.scheduleReplySeen();
    });
  }

  private onForegroundChanged(): void {
    if (!this.branchForeground) this.projectMenuOpen = false;
    this.syncScrollVisibility(); this.syncBranchContext(); this.syncNavigation();
  }

  private scheduleScroll(): void {
    // Throttle, rather than debounce: a fast token stream must not postpone scrolling indefinitely.
    if (!this.scrollVisible() || this.scrollTimer !== -1) return;
    const taskId = this.visibleTaskId;
    this.scrollTimer = setTimeout((): void => {
      this.scrollTimer = -1;
      if (taskId !== this.visibleTaskId) return;
      if (this.followLatest) this.keepLatestInLayout();
      else this.restoreReadingAnchor();
      this.updateActiveAnchor();
    }, 40);
  }

  private viewportSizeChanged(size: SizeOptions): void {
    const height = Number(size.height);
    if (!Number.isFinite(height) || height <= 0) return;
    this.scrollViewportHeight = height;
    this.scheduleMeasurements();
  }

  private keepLatestInLayout(force: boolean = false): void {
    if (!this.scrollVisible() || this.scrollRestorePending || !this.followLatest || this.navigationActive || this.userScrolling ||
      this.history?.after || this.listData.totalCount() === 0 || (!force && this.messageScroller.isAtEnd())) return;
    // Index addressing does not require measuring every preceding message or trusting an estimated total height.
    this.restoringScroll = true;
    this.messageScroller.scrollToIndex(this.listData.totalCount() + 1, false, ScrollAlign.END);
    this.restoringScroll = false;
  }

  private userWillScroll(source: ScrollSource, offset: number = 0, state: ScrollState = ScrollState.Scroll): void {
    if (!this.scrollVisible() || this.restoringScroll) return;
    if (source === ScrollSource.SCROLLER || source === ScrollSource.SCROLLER_ANIMATION || source === ScrollSource.EDGE_EFFECT) return;
    // Native idle/focus adjustments also use OTHER_USER_INPUT; they do not change reading intent.
    if (source === ScrollSource.OTHER_USER_INPUT && state === ScrollState.Idle) return;
    if (!this.userScrolling) this.userScrollAtEnd = this.messageScroller.isAtEnd();
    this.cancelScroll(); this.userScrolling = true; this.followLatest = false;
    if (offset < 0) this.edgeDirection = 'before'; else if (offset > 0) this.edgeDirection = 'after';
    this.rememberReadingAnchor();
    this.scheduleEdgeHistory();
  }

  private recordUserScroll(): void {
    if (!this.userScrolling || !this.scrollVisible() || this.restoringScroll || this.scrollRestorePending) return;
    this.userScrollAtEnd = this.messageScroller.isAtEnd();
    this.rememberReadingAnchor();
  }

  private scrollStopped(): void {
    if (this.restoringScroll || !this.scrollVisible() || this.scrollRestorePending) return;
    // Programmatic scroll completion can arrive after another token changed the content height.
    // Only user scroll completion changes the user's follow preference.
    if (this.userScrolling) {
      this.checkEdgeHistory(); this.userScrolling = false; this.edgeDirection = ''; this.cancelEdgeHistory();
      this.followLatest = this.messageScroller.isAtEnd() && !this.history?.after && !this.historyLoading;
      if (this.followLatest) this.hasUnseenOutput = false;
      this.rememberReadingAnchor();
      this.rememberScrollOffset();
      if (this.followLatest && this.settleProcessCollapses()) this.scheduleScroll();
    }
    this.scheduleReplySeen();
  }

  private cancelEdgeHistory(): void {
    if (this.edgeTimer !== -1) clearTimeout(this.edgeTimer);
    this.edgeTimer = -1;
  }

  private scheduleEdgeHistory(): void {
    if (!this.userScrolling || !this.edgeDirection || this.edgeTimer !== -1) return;
    this.edgeTimer = setTimeout((): void => { this.edgeTimer = -1; this.checkEdgeHistory(); }, 32);
  }

  private checkEdgeHistory(): void {
    if (!this.userScrolling || !this.edgeDirection || !this.scrollVisible() || !this.agentConnected ||
      this.restoringScroll || this.scrollRestorePending || this.historyLoading || this.historyPresentationPending ||
      this.historyError || this.inForkPreview() || this.pendingNavigationEntry || this.pendingLatest) return;
    const direction = this.edgeDirection, cursor = direction === 'before' ? this.history?.before : this.history?.after;
    const near = direction === 'before' ? this.firstVisible <= 3 : this.lastVisible >= this.listData.totalCount() - 4;
    if (!cursor || !near) return;
    const request = this.task.id + ':' + direction + ':' + cursor;
    if (request === this.edgeRequest) return;
    this.edgeRequest = request; this.loadHistory(direction);
  }

  private finishHistoryNavigation(): boolean {
    if (this.historyLoading) return false;
    if (this.pendingLatest && !this.history?.after) {
      this.pendingLatest = false; this.historyPresentationPending = false; this.jumpToLatest(); return true;
    }
    if (!this.pendingNavigationEntry) return false;
    const anchor = this.anchors.find((item: ConversationAnchor) => item.piEntryId === this.pendingNavigationEntry);
    if (!anchor || this.anchorRow(anchor) < 0) return false;
    this.pendingNavigationEntry = ''; this.historyPresentationPending = false; this.jumpToAnchor(anchor.id); return true;
  }

  private returnToLatest(): void {
    if (this.history?.after && !this.inForkPreview()) {
      this.loadHistory('latest');
      return;
    }
    this.jumpToLatest();
  }

  private jumpToLatest(): void {
    ChatTextSelection.dismiss();
    this.navigationActive = false; this.userScrolling = false; this.cancelScroll();
    this.followLatest = true; this.hasUnseenOutput = false;
    this.readingAnchorId = '';
    this.settleProcessCollapses();
    this.followByTask.set(this.task.id, true); this.scheduleScroll();
  }

  private rememberScrollOffset(): void {
    if (this.visibleTaskId.length > 0 && !this.restoringScroll) {
      if (!this.userScrolling && this.scrollVisible() && !this.scrollRestorePending) this.rememberReadingAnchor();
      if (this.readingAnchorId) this.readingPositions.set(this.visibleTaskId,
        { rowId: this.readingAnchorId, offset: this.readingAnchorOffset });
      this.followByTask.set(this.visibleTaskId, this.followLatest);
    }
  }

  private showNavigator(): boolean {
    return this.navigatorLatched && this.historyHeight >= 160 && (!this.inForkPreview() || this.conversationTurns >= 20);
  }

  private paginatedHistory(): boolean {
    return !this.inForkPreview() && !!(this.history?.before || this.history?.after);
  }

  private updateNavigatorEligibility(): void {
    if (this.inForkPreview()) return;
    if (this.conversationTurns < 20 && !this.paginatedHistory()) {
      this.navigatorLatched = false; this.navigatorVisibleTasks.delete(this.task.id);
    }
  }

  private onHistoryChanged(): void {
    this.onRecoveryChanged();
    this.updateNavigatorEligibility(); this.syncNavigation(); this.finishHistoryNavigation(); this.scheduleMeasurements();
  }

  private updateNavigatorVisibility(): void {
    // A forty-message page may contain fewer than twenty user turns; cursors still identify a long conversation.
    // Latch per conversation: pagination, keyboard and fold resizing must not make the rail flicker.
    if (this.navigatorLatched || (this.conversationTurns < 20 && !this.paginatedHistory()) || this.anchors.length === 0 || this.historyHeight < 240 ||
      !Number.isFinite(this.historyHeight) || !Number.isFinite(this.contentHeight)) return;
    if (this.paginatedHistory() || this.contentHeight > this.historyHeight * 2) {
      this.navigatorVisibleTasks.add(this.visibleTaskId);
      this.navigatorLatched = true;
    }
  }

  private measureRow(taskId: string, rowId: string, height: number): void {
    if (taskId !== this.visibleTaskId) return;
    this.listData.measure(rowId, height);
    this.contentHeight = this.listData.estimatedHeight();
    this.scheduleMeasurements();
  }

  private scheduleMeasurements(): void {
    if (!this.scrollVisible()) return;
    const measuredTask = this.visibleTaskId;
    // Check the end flag and anchor geometry after the resized rows have been laid out.
    this.measureFrame.request(this.getUIContext(), (): void => {
      if (measuredTask === this.visibleTaskId) {
        if (this.followLatest) this.keepLatestInLayout(); else this.restoreReadingAnchor();
        this.updateNavigatorVisibility(); this.updateActiveAnchor();
      }
    });
  }

  private cancelMeasurements(): void { this.measureFrame.cancel(); }

  private visibleRowsChanged(start: number, end: number): void {
    this.firstVisible = Math.max(0, start); this.lastVisible = end;
    this.recordUserScroll();
    this.updateActiveAnchor(); this.scheduleReplySeen(); this.scheduleEdgeHistory();
  }

  private anchorIndexAtRow(row: number): number {
    let low = 0;
    let high = this.anchorRows.length - 1;
    let active = this.mountedAnchorIndices.length > 0 ? Math.max(0, this.mountedAnchorIndices[0] - 1) : -1;
    while (low <= high) {
      const middle = Math.floor((low + high) / 2);
      if (this.anchorRows[middle] <= row) { active = this.mountedAnchorIndices[middle]; low = middle + 1; }
      else high = middle - 1;
    }
    return active;
  }

  private updateActiveAnchor(): void {
    const active = this.anchorIndexAtRow(this.firstVisible);
    if (active >= 0 && this.activeAnchor !== active) this.activeAnchor = active;
    const last = Math.min(this.lastVisible, this.listData.totalCount() - 1);
    const end = active >= 0 && last >= this.firstVisible ? this.anchorIndexAtRow(last) : -1;
    if (this.visibleAnchorEnd !== end) this.visibleAnchorEnd = end;
  }

  private beginNavigation(): void {
    if (this.navigationActive) return;
    this.rememberScrollOffset();
    ChatTextSelection.dismiss(); this.cancelScroll();
    this.navigationWasFollowing = this.followLatest;
    this.navigationActive = true; this.userScrolling = false; this.followLatest = false;
  }

  private cancelNavigation(): void {
    if (!this.navigationActive) return;
    this.navigationActive = false; this.followLatest = this.navigationWasFollowing;
    if (this.followLatest) { this.hasUnseenOutput = false; this.scheduleScroll(); }
  }

  private jumpToAnchor(id: string): void {
    if (this.historyLoading) return;
    const anchor = this.anchors.find((item: ConversationAnchor) => item.id === id);
    const index = anchor ? this.anchorRow(anchor) : -1;
    if (index < 0) {
      if (anchor?.piEntryId && this.agentConnected && !this.inForkPreview()) this.loadHistory('around', anchor.piEntryId);
      else this.cancelNavigation();
      return;
    }
    ChatTextSelection.dismiss(); this.cancelScroll();
    this.navigationActive = false; this.userScrolling = false; this.followLatest = false;
    this.restoringScroll = true;
    this.readingAnchorId = this.listData.getData(index).id; this.readingAnchorOffset = 0;
    this.lastVisible = -1;
    this.messageScroller.scrollToIndex(index + 1, false, ScrollAlign.START);
    this.restoringScroll = false;
    this.firstVisible = index; this.updateActiveAnchor();
    this.followByTask.set(this.visibleTaskId, false);
    this.readingPositions.set(this.visibleTaskId, { rowId: this.readingAnchorId, offset: 0 });
  }

  private previewMessages(): ChatMessage[] {
    if (!this.inForkPreview() || !this.forkMessageId()) return this.task.messages;
    const index = this.task.messages.findIndex((message: ChatMessage) => message.id === this.forkMessageId());
    return index < 0 ? this.task.messages : this.task.messages.slice(0, index + 1);
  }
  private running(): boolean { return !this.agentStatePending && this.agentRunning; }
  private onExecutionStateChanged(): void {
    if (this.visibleTaskId === this.task.id) this.onTaskChanged();
  }
  private activeFastMode(): boolean {
    return this.selectedModel?.fastMode ?? (this.selectedAccountId ? this.selectedFastMode : this.defaultModelPreference.model?.fastMode === true);
  }
  private isDefaultModel(): boolean {
    const account = this.activeAccount();
    return !!account && sameModelChoice(this.defaultModelPreference.model,
      modelForAccount(account, this.activeModelId(), this.activeThinkingLevel(), this.activeFastMode()));
  }
  private activeAccount(): AgentAccountInfo | undefined {
    const choice = this.selectedModel ?? (!this.selectedAccountId ? AgentModelPreferences.resolve(this.accounts) : undefined);
    return choice ? accountForModel(this.accounts, choice) : this.accounts.find((account: AgentAccountInfo) => account.id === this.selectedAccountId);
  }
  private activeAccountName(): string {
    const account = this.activeAccount();
    return this.selectedModel ? agentProviderLabel(this.selectedModel.provider as AgentProvider) :
      account ? agentProviderLabel(account.provider) : '';
  }
  private activeModelId(): string {
    if (this.selectedModel) return this.selectedModel.modelId;
    const account = this.activeAccount();
    return account ? (this.selectedAccountId ? agentSessionModelId(account, this.selectedModelId) :
      AgentModelPreferences.resolve(this.accounts)?.modelId ?? '') : '';
  }
  private activeModelName(): string {
    if (this.selectedModel) return agentProviderModels(this.selectedModel.provider as AgentProvider)
      .find((model: AgentProviderModel) => model.id === this.selectedModel?.modelId)?.name ?? this.selectedModel.modelId;
    const account = this.activeAccount();
    if (!account) return '';
    return agentAccountModels(account).find((model: AgentProviderModel) => model.id === this.activeModelId())?.name ?? this.localized($r('app.string.chat_choose_another_model'));
  }
  private thinkingOptions(): string[] {
    if (this.selectedModel) return agentThinkingLevels(this.selectedModel.provider as AgentProvider, this.selectedModel.modelId);
    const account = this.activeAccount();
    return account ? agentThinkingLevels(account.provider, this.activeModelId()) : [];
  }
  private activeThinkingLevel(): string {
    if (this.selectedModel) return agentModelThinkingLevel(this.selectedModel.provider as AgentProvider,
      this.selectedModel.modelId, this.selectedModel.thinkingLevel);
    const account = this.activeAccount();
    return account ? agentModelThinkingLevel(account.provider, this.activeModelId(),
      this.selectedAccountId ? this.selectedThinkingLevel : this.defaultModelPreference.model?.thinkingLevel) : 'off';
  }
  private composerModelLabel(): string {
    const model = this.activeModelName();
    return model && this.thinkingOptions().length > 1 ? model + ' · ' + agentThinkingLabel(this.activeThinkingLevel()) : model;
  }
  private chooseThinkingLevel(level: string): void {
    const account = this.activeAccount();
    if (account && !this.running() && !this.agentBusy && this.thinkingOptions().includes(level))
      this.onSelectModel(account.id, this.activeModelId(), level);
  }
  private isModelSelected(accountId: string, modelId: string): boolean {
    return this.activeAccount()?.id === accountId && this.activeModelId() === modelId;
  }
  private modelAvailable(): boolean {
    const account = this.activeAccount();
    return account !== undefined && agentAccountModels(account).some((model: AgentProviderModel) => this.isModelSelected(account.id, model.id));
  }
  private canSend(): boolean {
    return !this.voiceActive() && this.agentConnected && !this.agentBusy && !this.contextChanging && (!this.running() || (!this.inForkPreview() && this.capabilities.includes('runs.queue'))) &&
      !this.identitySendPending && this.activity?.type !== 'compacting' && !this.composerComposing && this.modelAvailable() &&
      !(this.task.attachments ?? []).some((file: TaskAttachment) => file.status !== 'ready' || file.target !== this.attachmentTargetForTask()) &&
      (this.task.draft.trim().length > 0 || (this.task.attachments?.length ?? 0) > 0);
  }
  private hasComposerContent(): boolean {
    return this.task.draft.trim().length > 0 || (this.task.attachments?.length ?? 0) > 0;
  }
  private primaryContinue(): boolean { return this.showContinue() && !this.hasComposerContent(); }
  private primaryCanSend(): boolean { return this.isSideCommand() ? !this.voiceActive() && !this.composerComposing :
    this.primaryContinue() ? this.canContinue() : this.canSend(); }
  private isSideCommand(): boolean { return sideChatCommand(this.task.draft) !== undefined; }
  private primarySend(): void {
    if (this.primaryContinue()) { this.continueExecution(); return; }
    this.send();
  }
  private canSendWithBrowserContinuation(): boolean {
    return !this.running() && !this.inForkPreview() && !this.isSideCommand() && this.canSend() &&
      workspaceArkWebAvailable(this.globalSession(), this.host) && (this.globalSession() || this.capabilities.includes('browser.device'));
  }

  private send(continueBrowser: boolean = false): void {
    if (continueBrowser && !this.canSendWithBrowserContinuation()) return;
    if (this.isSideCommand()) {
      if (!this.voiceActive() && !this.composerComposing) this.onSend();
      return;
    }
    if (!this.canSend()) return;
    haptic('tap');
    this.jumpToLatest();
    if (this.running()) this.onEnqueue('followUp');
    else if (continueBrowser) this.onSend(true);
    else this.onSend();
  }
  private restoreQueuedEntry(entry: AgentQueuedMessage): void {
    if (entry.images?.length) { this.onRestoreQueuedImages(entry); return; }
    this.restoreQueued(entry.prompt);
  }
  private useCommand(command: string): void {
    if (this.inForkPreview() && this.agentBusy) return;
    this.onDraft(insertResourceCommand(this.task.draft, command), this.task.id);
  }
  private restoreQueued(prompt: string): void {
    const draft = this.task.draft.trim();
    this.onDraft(draft ? this.task.draft + '\n\n' + prompt : prompt, this.task.id);
  }
  // Keep the project composer stable while SSH restores capabilities and usage.
  private showSessionControl(): boolean { return !this.globalSession() || this.capabilities.includes('session.usage'); }
  private latestUserId(): string {
    if (this.history?.after) return '';
    for (let index = this.task.messages.length - 1; index >= 0; index--) if (this.task.messages[index].role === 'user') return this.task.messages[index].id;
    return '';
  }
  private canEdit(message: ChatMessageState): boolean {
    return !!message.piEntryId && message.id === this.latestUserId() && !this.inForkPreview() && this.agentConnected &&
      !this.agentBusy && !this.contextChanging && !this.running() && this.capabilities.includes('session.edit');
  }
  private showRecoveryRow(): boolean {
    return !this.agentStatePending && (this.interrupted || this.failedRun) && !this.running() && !this.inForkPreview() && !this.history?.after;
  }
  private showContinue(): boolean {
    return !this.recoveryBlocked && this.showRecoveryRow();
  }
  private recoveryMessageId(): string {
    return this.showRecoveryRow() ? this.displayedMessages[this.displayedMessages.length - 1]?.id ?? '' : '';
  }
  private onRecoveryChanged(): void {
    if (this.visibleTaskId === this.task.id) { this.onTaskChanged(); this.refreshList(); this.scheduleMeasurements(); }
  }
  private canContinue(): boolean {
    return this.agentConnected && !this.agentBusy && !this.recovering && !this.contextChanging && this.showContinue() && this.capabilities.includes('runs.recover');
  }
  private async continueExecution(): Promise<void> {
    if (!this.canContinue()) return;
    const taskId = this.task.id;
    this.recovering = true; this.recoveryError = '';
    haptic('tap'); this.jumpToLatest();
    try { await this.onContinue(); }
    catch (error) { if (this.task.id === taskId) this.recoveryError = (error as Error).message; }
    finally { this.recovering = false; }
  }
  private canFork(message: ChatMessageState): boolean {
    return !this.globalSession() && !this.task.workspace && message.role === 'user' && !!message.piEntryId && !this.inForkPreview() &&
      this.agentConnected && !this.contextChanging && this.capabilities.includes('session.fork');
  }
  private placeholder(): string {
    if (this.task.forkDraft?.editing) return this.localized($r('app.string.chat_edit_the_last_message_and_resend_136'));
    if (this.inForkPreview()) return this.localized($r('app.string.chat_edit_this_question_and_send_to_create_a_fork'));
    if (this.running()) return this.queueMode === 'steer' ? this.localized($r('app.string.chat_add_guidance_to_handle_after_this_response')) : this.localized($r('app.string.chat_queue_the_next_step_after_the_current_task'));
    return this.globalSession() ? this.localized($r('app.string.chat_manage_chats_adjust_settings_or_assign_project_tasks')) : this.localized($r('app.string.chat_describe_a_task_or_paste_code'));
  }

  private onPaneVisibilityChanged(): void {
    if (!this.paneVisible) { this.projectMenuOpen = false; this.modelPickerOpen = false; this.queueModeOpen = false; this.cancelReplySeen(); }
    this.syncScrollVisibility(); this.syncBranchContext(); this.syncNavigation();
    if (this.paneVisible) this.scheduleReplySeen();
  }
  private modelPickerWidth(): number {
    return windowSupportsSplit(this.viewportWidth) ? Math.min(380, this.viewportWidth - 24) : Math.max(120, this.viewportWidth - 16);
  }
  private measuredLabel(text: string, size: number): number {
    const context = this.getUIContext();
    return context.px2vp(Number(context.getMeasureUtils().measureTextSize({ textContent: text, fontSize: size + 'fp' }).width) || 0);
  }
  private composerWidth(): number {
    return Math.max(0, this.historyWidth - 2 * ComponentMetrics.spaceMd);
  }

  private modelPillAvailableWidth(): number {
    return Math.max(44, this.composerWidth() - this.composerReservedWidth());
  }
  private modelPillLabelWidth(): number {
    // 8vp padding, 12vp chevron, a 20vp provider mark and 4vp gaps.
    return this.measuredLabel(modelDisplayName(this.activeModelName()) || this.localized($r('app.string.chat_choose_model')), 13) + (this.activeAccount() ? 48 : 24);
  }
  private showModelName(): boolean {
    return this.modelPillAvailableWidth() >= Math.ceil((this.activeAccount() ? 48 : 24) + this.measuredLabel('…', 13));
  }
  private showThinking(): boolean {
    // The model name gets priority; show effort only when both labels fit in full.
    return this.thinkingOptions().length > 1 && this.activeThinkingLevel() !== 'off' &&
      Math.ceil(this.modelPillLabelWidth() + this.measuredLabel(this.localized($r('app.string.chat_thinking_level'), agentThinkingLabel(this.activeThinkingLevel())), 12) + 4) <= this.modelPillAvailableWidth();
  }
  private modelPillWidth(): number {
    const contentWidth = this.modelPillLabelWidth() +
      (this.showThinking() ? this.measuredLabel(this.localized($r('app.string.chat_thinking_level'), agentThinkingLabel(this.activeThinkingLevel())), 12) + 4 : 0);
    return Math.max(44, Math.min(Math.ceil(contentWidth), this.modelPillAvailableWidth()));
  }

  private queueControls(): boolean { return this.running() && !this.inForkPreview() && this.capabilities.includes('runs.queue'); }
  private showResendLabel(): boolean {
    return !!this.task.forkDraft?.editing && !this.isSideCommand() && this.historyWidth >= 400;
  }
  private showSideChatAction(): boolean {
    return this.historyWidth >= 420 && !(this.toolsVisible && this.toolKind === 'side-chat');
  }
  private composerReservedWidth(): number {
    const extra = this.showResendLabel() ? Math.ceil(this.measuredLabel(this.localized($r('app.string.chat_resend_edit')), 12)) : 0;
    // Keep attachment, voice and send space stable as the draft changes.
    const actions = 3 + (this.showSessionControl() ? 1 : 0) + (this.showSideChatAction() ? 1 : 0) + (this.queueControls() ? 1 : 0);
    return actions * ComponentMetrics.touchSize + ComponentMetrics.spaceXs + extra;
  }
  private selectQueueMode(mode: 'steer' | 'followUp'): void { this.queueMode = mode; this.queueModeOpen = false; }
  private stopRun(): void { haptic('tap'); this.queueModeOpen = false; this.onStop(); }
  private showConnectionFeedback(): boolean {
    if (!this.activeAccountName() || this.agentNeedsInteraction) return true;
    // Quick reconnects stay in the machine pill; a runtime upload shows its progress.
    if (this.agentConnectionBusy) return this.agentRemoteSetup;
    return !this.agentConnected || !!this.connectionError();
  }

  private connectionError(): string {
    // A run can report the same failure via RPC and its final transcript row.
    if (this.agentConnected && this.agentErrorKind === 'run' && this.showRecoveryRow() &&
      this.displayedMessages[this.displayedMessages.length - 1]?.error === this.agentError) return '';
    return this.agentError;
  }
  private runStatusText(): string { this.appLanguageRevision; return activityLabel(this.activity) || this.agentStatus || this.localized($r('app.string.chat_disconnected')); }
  @Builder private queueModeMenu() {
    Column({ space: 2 }) {
      if (this.queueControls()) {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 10 }) {
            WorkbenchIcon({ name: 'return', iconSize: 18 })
            Text($r('app.string.chat_steer_this_turn')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
            if (this.queueMode === 'steer') WorkbenchIcon({ name: 'check', iconSize: 16, color: this.accent })
          }.width('100%').padding(10)
        }.id('queue-mode-steer').width('100%').constraintSize({ minHeight: 48 }).padding(0)
          .backgroundColor(this.queueMode === 'steer' ? $r('app.color.selected_background') : Color.Transparent).borderRadius(9)
          .onClick(() => this.selectQueueMode('steer'))
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 10 }) {
            WorkbenchIcon({ name: 'history', iconSize: 18 })
            Text($r('app.string.chat_queue_next_turn')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
            if (this.queueMode === 'followUp') WorkbenchIcon({ name: 'check', iconSize: 16, color: this.accent })
          }.width('100%').padding(10)
        }.id('queue-mode-follow-up').width('100%').constraintSize({ minHeight: 48 }).padding(0)
          .backgroundColor(this.queueMode === 'followUp' ? $r('app.color.selected_background') : Color.Transparent).borderRadius(9)
          .onClick(() => this.selectQueueMode('followUp'))
        Divider().strokeWidth(0.5).color($r('app.color.divider_color')).margin({ left: 8, right: 8, top: 3, bottom: 3 })
      }
      if (this.running()) {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 10 }) {
            WorkbenchIcon({ name: 'stop', iconSize: 18, color: $r('app.color.text_primary') })
            Text(this.globalSession() ? $r('app.string.chat_stop_phone_agent') : $r('app.string.chat_stop_current_remote_task')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
          }.width('100%').padding(10)
        }.id('queue-mode-stop').width('100%').constraintSize({ minHeight: 48 }).padding(0).backgroundColor(Color.Transparent).borderRadius(9)
          .onClick(() => this.stopRun())
      }
    }.width(Math.max(180, Math.min(270, this.historyWidth - 16))).padding(5).borderRadius(ComponentMetrics.popupRadius)
      .backgroundColor($r('app.color.panel_background')).border({ width: 1, color: $r('app.color.divider_color') })
  }

  @Builder private modelPicker() {
    ModelPickerCard({ accounts: this.accounts, accountId: this.activeAccount()?.id ?? '',
      modelId: this.activeModelId(), modelName: this.activeModelName(), thinkingLevel: this.activeThinkingLevel(),
      levels: this.thinkingOptions(), fastMode: this.activeFastMode(),
      fastModeAvailable: agentSupportsFastMode(this.activeAccount()?.provider ?? '', this.activeModelId()), selectionEnabled: !this.running() && !this.agentBusy, availableHeight: this.viewportHeight,
      availableWidth: this.modelPickerWidth(), visible: this.modelPickerOpen,
      onSelectModel: (accountId: string, modelId: string) => this.onSelectModel(accountId, modelId),
      onSelectThinking: (level: string) => this.chooseThinkingLevel(level),
      onSelectFastMode: (enabled: boolean) => {
        const account = this.activeAccount();
        if (account && !this.running() && !this.agentBusy) this.onSelectModel(account.id, this.activeModelId(), this.activeThinkingLevel(), enabled);
      },
      errorMessage: this.modelSelectionError,
      isDefault: this.isDefaultModel(),
      onSetDefault: () => {
        const account = this.activeAccount();
        if (account) AgentModelPreferences.fromAccount(account, this.activeModelId(), this.activeThinkingLevel(), this.activeFastMode());
      },
      onAccounts: () => { this.modelPickerOpen = false; this.onAccounts(); },
      onClose: () => { this.modelPickerOpen = false; } })
  }

  private sessionTitle(): string { this.appLanguageRevision; return taskDisplayTitle(this.task); }
  private sessionMachine(): string {
    // The parent may fall back to the first configured host while a session is switching.
    if (this.globalSession() || !this.host || this.host.id !== this.task.hostId) return '';
    return this.host.name.trim();
  }

  private sessionProject(): string {
    return this.globalSession() ? this.localized($r('app.string.chat_global_chat')) : (this.task.project ?? '').trim();
  }

  private sessionPath(): string {
    return [this.sessionMachine(), this.sessionProject(), this.sessionTitle()].filter((part: string) => !!part).join(' / ');
  }

  @Builder private sessionParents() {
    if (this.sessionMachine()) {
      if (this.inlineSessionPath) {
        WorkbenchIcon({ name: 'server', iconSize: ComponentMetrics.iconInline, color: $r('app.color.workbench_muted') })
      }
      Text(this.sessionMachine()).id('chat-session-machine')
        .fontSize(this.inlineSessionPath ? ComponentMetrics.typeBody : ComponentMetrics.typeCaption)
        .fontColor($r('app.color.workbench_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: this.inlineSessionPath ? '22%' : this.sessionProject() ? '45%' : '100%' }).flexShrink(1)
      if (this.sessionProject()) {
        Text('/').fontSize(this.inlineSessionPath ? ComponentMetrics.typeBody : ComponentMetrics.typeCaption)
          .fontColor($r('app.color.workbench_muted'))
      }
    }
    if (this.sessionProject()) {
      if (this.inlineSessionPath) {
        WorkbenchIcon({ name: this.globalSession() ? 'globe' : 'folder', iconSize: ComponentMetrics.iconInline,
          color: $r('app.color.workbench_muted') })
      }
      Text(this.sessionProject()).id('chat-session-project')
        .fontSize(this.inlineSessionPath ? ComponentMetrics.typeBody : ComponentMetrics.typeCaption)
        .fontColor($r('app.color.workbench_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: this.inlineSessionPath ? '25%' : this.sessionMachine() ? '45%' : '100%' }).flexShrink(1)
    }
  }

  private headerRunningText(): string {
    const running = this.localized($r('app.string.chat_running'));
    const detail = this.runStatusText();
    return !detail || detail === running ? running : running + ' · ' + detail;
  }
  private headerContextPercent(): number {
    const usage = this.usage?.contextUsage;
    if (!usage) return 0;
    if (usage.percent !== null && usage.percent !== undefined) return Math.round(usage.percent);
    return usage.tokens !== null && usage.tokens !== undefined && usage.contextWindow > 0
      ? Math.round(usage.tokens / usage.contextWindow * 100) : 0;
  }
  private headerContextVisible(): boolean {
    return this.agentConnected && !this.agentStatePending && !this.running() && !this.failedRun && !this.interrupted &&
      this.capabilities.includes('session.compact') && this.headerContextPercent() >= 80;
  }

  // Each state chip sits in a transparent Button: a 44 vp target that speaks the chip's action.
  @Builder private headerStatus() {
    if (this.running()) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        StatusChip({ label: this.headerRunningText(), tone: 'positive' })
      }.constraintSize({ minHeight: ComponentMetrics.touchSize, maxWidth: 180 }).padding(0).backgroundColor(Color.Transparent)
        .accessibilityGroup(true).accessibilityText(this.headerRunningText())
        .onClick(() => this.jumpToLatest())
    } else if (!this.agentStatePending && (this.failedRun || this.interrupted)) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        StatusChip({ label: this.failedRun ? this.localized($r('app.string.chat_execution_failed')) : this.localized($r('app.string.chat_stopped')),
          tone: this.failedRun ? 'error' : 'warning' })
      }.constraintSize({ minHeight: ComponentMetrics.touchSize, maxWidth: 180 }).padding(0).backgroundColor(Color.Transparent)
        .accessibilityGroup(true)
        .accessibilityText(this.failedRun ? this.localized($r('app.string.chat_execution_failed')) : this.localized($r('app.string.chat_stopped')))
        .onClick(() => this.jumpToLatest())
    } else if (this.headerContextVisible()) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        StatusChip({ label: this.localized($r('app.string.chat_context')) + ' ' + this.headerContextPercent().toString() + '%', tone: 'warning' })
      }.constraintSize({ minHeight: ComponentMetrics.touchSize, maxWidth: 180 }).padding(0).backgroundColor(Color.Transparent)
        .accessibilityGroup(true).accessibilityText(this.localized($r('app.string.chat_compact_context')))
        .onClick(() => this.onCompact())
    }
  }

  private handleEscape(event: KeyEvent): boolean {
    if (!plainEscape(event) || this.composerComposing) return false;
    if (!this.projectMenuOpen && !this.modelPickerOpen && !this.queueModeOpen) return false;
    if (event.type === KeyType.Down) { this.projectMenuOpen = false; this.modelPickerOpen = false; this.queueModeOpen = false; }
    return true;
  }

  private projectMenuAvailable(): boolean {
    return !!this.task.projectId && !!this.sessionMachine() && !this.host?.removed && !!this.sessionProject();
  }

  private toggleProjectMenu(): void {
    ChatTextSelection.dismiss();
    this.modelPickerOpen = false;
    this.queueModeOpen = false;
    this.projectMenuOpen = !this.projectMenuOpen && this.projectMenuAvailable();
  }

  @Builder private projectMenu() {
    ConversationProjectMenu({
      machine: this.sessionMachine(), project: this.sessionProject(), branch: this.gitBranch, availableHeight: this.viewportHeight,
      onManageHost: () => {
        this.projectMenuOpen = false;
        if (this.host && this.projectMenuAvailable()) this.onManageHost(this.host);
      },
      onManageProject: () => {
        this.projectMenuOpen = false;
        if (this.projectMenuAvailable()) this.onManageProject(this.task.projectId);
      },
      onOpenTool: (kind: ToolKind) => {
        this.projectMenuOpen = false;
        if (this.projectMenuAvailable()) this.onOpenTool(kind);
      }
    }).onKeyPreIme((event: KeyEvent): boolean => this.handleEscape(event))
  }

  private showProjectAction(): boolean {
    return this.historyWidth >= 280 && this.projectMenuAvailable();
  }

  private panelActionCount(): number {
    return (this.showProjectAction() ? 1 : 0) + (this.showDockToggle ? 1 : 0) + (this.toolsVisible ? 0 : 1);
  }

  @Builder private panelActions() {
    Row() {
      if (this.showProjectAction()) {
        IconButton({ buttonId: 'chat-project-tools', icon: 'project-info', iconSize: ComponentMetrics.workbenchIcon, subtleHover: true,
          groupSize: this.panelActionCount(), groupIndex: 0, color: $r('app.color.workbench_secondary'),
          selected: this.projectMenuOpen, label: this.localized($r('app.string.wb_project_tools')), onAction: () => this.toggleProjectMenu() })
          .onDisAppear(() => { this.projectMenuOpen = false; })
          .bindPopup(this.projectMenuOpen, { builder: this.projectMenu, placement: Placement.BottomRight,
            width: Math.min(304, this.historyWidth - 2 * ComponentMetrics.spaceSm), popupColor: Color.Transparent, enableArrow: false,
            radius: ComponentMetrics.popupRadius, targetSpace: ComponentMetrics.spaceSm, autoCancel: true, focusable: true,
            onStateChange: (event) => { if (!event.isVisible) this.projectMenuOpen = false; } })
      }
      if (this.showDockToggle) {
        IconButton({ buttonId: 'chat-terminal-dock', icon: 'panel-bottom', iconSize: ComponentMetrics.workbenchIcon, subtleHover: true,
          groupSize: this.panelActionCount(), groupIndex: this.showProjectAction() ? 1 : 0, color: $r('app.color.workbench_secondary'),
          selected: this.dockOpen, onAction: this.onToggleDock,
          label: this.localized(this.dockOpen ? $r('app.string.wb_dock_hide') : $r('app.string.wb_dock_show')) })
      }
      if (!this.toolsVisible) {
        IconButton({ buttonId: 'chat-open-tools', icon: 'panel-right', iconSize: ComponentMetrics.workbenchIcon, subtleHover: true,
          groupSize: this.panelActionCount(), groupIndex: this.panelActionCount() - 1, color: $r('app.color.workbench_secondary'),
          label: this.localized($r('app.string.chat_expand_tools')),
          onAction: () => { ChatTextSelection.dismiss(); this.modelPickerOpen = false; this.queueModeOpen = false; this.onToggleTools(); } })
      }
    }
  }

  @Builder private chatHeader() {
    WindowHeader() {
      Row({ space: ComponentMetrics.spaceXs }) {
        if (!this.sidebarOpen) {
          IconButton({ buttonId: 'chat-open-sidebar', icon: 'panel-left', iconSize: ComponentMetrics.workbenchIcon, subtleHover: true,
            label: this.localized($r('app.string.chat_expand_projects')),
            onAction: () => this.onOpenSidebar() })
        }
        Button({ type: ButtonType.Normal }) {
          Row({ space: ComponentMetrics.spaceSm }) {
            if (this.inlineSessionPath && (this.sessionMachine() || this.sessionProject())) {
              this.sessionParents()
              Text('/').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.workbench_muted'))
            }
            Column() {
              if (!this.inlineSessionPath && (this.sessionMachine() || this.sessionProject())) {
                Row({ space: ComponentMetrics.spaceXs }) { this.sessionParents() }.width('100%')
              }
              Text(this.sessionTitle()).id('chat-session-name').fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          }.width('100%')
        }.id('chat-session-title').layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
          .padding(ComponentMetrics.spaceXs).borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
          // Use the space left after window controls, tool buttons and the running status.
          .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.inlineSessionPath = Number(size.width) >= 380; })
          .accessibilityText(this.sessionPath() + ', ' + this.localized($r('app.string.chat_manage_chat')))
          .onClick(() => { ChatTextSelection.dismiss(); this.modelPickerOpen = false; this.onManageCurrent(); })
        if (this.historyWidth >= 440 && (this.agentConnected || this.inForkPreview())) this.headerStatus()
        if (this.panelActionCount() > 0) this.panelActions()
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.workbenchHeaderHeight })
        .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm })
    }
  }

  @Builder private executionRecords(groupedSelection: boolean) {
    Column({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 9 }) {
          Stack() { WorkbenchIcon({ name: 'history', iconSize: 15, color: $r('app.color.text_secondary') }) }
            .width(24).height(24).borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.component_inset'))
          Text(this.localized($r('app.string.chat_execution_count'), this.executionHistory.length)).fontSize(ComponentMetrics.typeCaption)
            .fontColor($r('app.color.text_secondary')).layoutWeight(1).maxLines(1)
          WorkbenchIcon({ name: this.executionExpanded ? 'chevron-down' : 'chevron-right', iconSize: 14, color: $r('app.color.text_muted') })
        }.width('100%')
      }.id('agent-execution-records').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ left: 9, right: 9 })
        .backgroundColor($r('app.color.component_surface')).borderRadius(ComponentMetrics.controlRadius)
        .border({ width: 0.5, color: $r('app.color.component_border') })
        .accessibilityText(this.executionExpanded ? this.localized($r('app.string.chat_collapse_execution_history')) : this.localized($r('app.string.chat_expand_execution_history')))
        .onClick(() => { ChatTextSelection.dismiss(); this.executionExpanded = !this.executionExpanded; })
      if (this.executionExpanded) {
        Column({ space: 6 }) {
          ForEach(this.executionHistory, (record: string, index: number) => {
            Text(record, { controller: this.selections.controller('record-' + index + ':' + record) }).fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').lineHeight(ComponentMetrics.lineCaption).width('100%')
              .fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.LocalDevice)
              .attributeModifier(groupedSelection ? groupedSelectionCopy : localSelectionCopy)
              .onTextSelectionChange((start: number, end: number) => this.selections.changed('record-' + index + ':' + record, start, end))
              .onDisAppear(() => this.selections.release('record-' + index + ':' + record))
          }, (record: string, index: number) => index + ':' + record)
        }.width('100%').padding(10).alignItems(HorizontalAlign.Start)
          .borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.component_inset'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private emptyConversation(): boolean {
    return this.displayedMessages.length === 0 && this.executionHistory.length === 0 && !this.running();
  }

  private composerActionsEnabled(): boolean {
    return !this.voiceActive() && !this.attachmentsBusy && !this.host?.removed && !(this.inForkPreview() && this.agentBusy);
  }

  private showWelcome(): boolean {
    return this.emptyConversation() && !this.inForkPreview() && !this.historyLoading && !this.historyError &&
      !this.historyPresentationPending && !this.agentNeedsInteraction && this.historyHeight >= 88;
  }

  private showWelcomeActions(): boolean {
    return !this.keyboardVisible && this.historyHeight >= (this.historyWidth < 400 ? 276 : 190) &&
      !this.showConnectionFeedback() && !this.runtimeUpdate;
  }

  @Builder private welcomeActions() {
    FormAction({ actionId: 'welcome-file', icon: 'paperclip', quiet: true, compact: true,
      label: this.localized($r('app.string.chat_upload_file')), available: this.composerActionsEnabled(), onAction: () => this.onAddAttachments() })
    FormAction({ actionId: 'welcome-image', icon: 'image', quiet: true, compact: true,
      label: this.localized($r('app.string.wb_welcome_image')), available: this.composerActionsEnabled(), onAction: () => this.onAddImages() })
    if (!this.globalSession()) {
      FormAction({ actionId: 'welcome-resources', icon: 'command', quiet: true, compact: true,
        label: this.localized($r('app.string.wb_welcome_skills')), available: this.composerActionsEnabled(),
        onAction: () => { this.resourceRequest++; } })
    }
  }

  @Builder private welcome() {
    Column({ space: ComponentMetrics.spaceMd }) {
      if (this.historyHeight >= 150) {
        WorkbenchIcon({ name: 'agentgo-mark', iconSize: ComponentMetrics.touchSize, strokeWidth: 1.4, color: this.accent })
      }
      Text($r('app.string.wb_welcome')).id('conversation-welcome-title')
        .fontSize(this.historyWidth >= 560 ? ComponentMetrics.welcomeTitle : ComponentMetrics.pageTitle)
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .textAlign(TextAlign.Center).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.showWelcomeActions()) {
        if (this.historyWidth < 400) {
          Column() { this.welcomeActions() }.alignItems(HorizontalAlign.Start)
        } else {
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) { this.welcomeActions() }.width('100%')
        }
      }
    }.id('conversation-welcome').width('100%').constraintSize({ maxWidth: 600 })
      .padding({ left: ComponentMetrics.spaceLg, right: ComponentMetrics.spaceLg })
      .alignItems(HorizontalAlign.Center)
  }

  private clearBranchContext(): void {
    if (this.branchTimer !== -1) clearInterval(this.branchTimer);
    this.branchTimer = -1; this.detachBranch?.(); this.detachBranch = undefined;
    this.branchHandle = undefined; this.branchKey = ''; this.gitBranch = ''; this.resolvedDirectory = '';
  }

  private syncBranchContext(): void {
    this.syncNavigation();
    if (this.globalSession() || !this.branchForeground || !this.paneVisible || !this.host || this.host.removed || this.task.hostId !== this.host.id) {
      this.clearBranchContext(); return;
    }
    const key = WorkspaceRuntime.hostKey(this.host) + '\0' + workspaceKey(this.task.hostId, this.task.directory);
    if (key !== this.branchKey) {
      this.clearBranchContext();
      try {
        const handle = WorkspaceRuntime.open(this.getUIContext().getHostContext() as common.UIAbilityContext,
          this.host, workspaceKey(this.task.hostId, this.task.directory), this.task.directory);
        this.branchHandle = handle; this.branchKey = key;
        this.detachBranch = handle.controller.subscribe((view: WorkspaceView) => {
          if (this.branchKey === key) { this.gitBranch = view.branch; this.resolvedDirectory = view.rootPath; }
        });
      } catch (_) { return; }
    }
    this.refreshBranch();
    if (this.branchTimer === -1) this.branchTimer = setInterval(() => this.refreshBranch(), 15000);
  }

  private refreshBranch(): void {
    const handle = this.branchHandle;
    if (!handle || !this.branchForeground || !this.paneVisible) return;
    const phase = handle.connection.state.phase;
    // Optional context must not create a second manual authentication flow.
    if (phase !== 'ready' && (!this.agentConnected || (this.host?.localEnvironment !== 'hishell' && !this.host?.credentialId) ||
      !['idle', 'closed', 'error'].includes(phase))) return;
    handle.controller.refreshBranch();
  }

  private displayDirectory(): string {
    return this.resolvedDirectory || (this.task.directory.startsWith('/') ? this.task.directory : this.localized($r('app.string.chat_directory_available_after_connecting')));
  }

  @Builder private composerContext() {
    ComposerContextPicker({ taskId: this.task.id, hostId: this.task.hostId, hostName: this.host?.name ?? '',
      projectId: this.task.projectId, projectName: this.task.project, directory: this.displayDirectory(),
      worktree: !!this.task.workspace, connectionBusy: this.agentConnectionBusy && !this.agentNeedsInteraction,
      onWorktree: async (taskId: string, enabled: boolean): Promise<void> => {
        if (!this.agentConnected) throw new Error(this.localized($r('app.string.chat_connect_to_configure')));
        if (this.inForkPreview() || this.task.archived) throw new Error(this.localized($r('app.string.chat_worktree_unavailable')));
        if (this.branchHandle?.controller.hasFileEdits()) throw new Error(this.localized($r('app.string.workspace_the_file_has_unsaved_changes_or_an_edit')));
        await AgentRuntime.manager().workspaceRequest(taskId, 'workspace.configure', { workspaceMode: enabled ? 'worktree' : 'current' });
      },
      globalSession: this.globalSession(), branch: this.gitBranch, hosts: this.contextHosts, projects: this.contextProjects,
      selectionEnabled: this.canChooseContext && !this.voiceActive(), changing: this.contextChanging, visible: this.paneVisible && this.branchForeground,
      availableWidth: this.composerWidth(), availableHeight: this.viewportHeight,
      onBeforeOpen: () => { ChatTextSelection.dismiss(); this.modelPickerOpen = false; this.queueModeOpen = false; },
      onProject: this.onContextProject, onGlobal: this.onContextGlobal, onNewProject: this.onContextNewProject,
      onNewHost: this.onContextNewHost,
      onBranches: this.onContextBranches, onBranch: this.onContextBranch })
  }

  private attachmentTargetForTask(): string {
    return this.globalSession() ? LOCAL_ATTACHMENT_TARGET : (this.host ? attachmentTarget(this.host, this.task.directory) : '');
  }

  @Builder private composerAttachments() {
    ComposerAttachments({ files: this.task.attachments ?? [], target: this.attachmentTargetForTask(),
      onRemove: this.onRemoveAttachment, onRetry: this.onRetryAttachment })
  }

  @Builder private voiceInputStatus() {
    Column() {
      if (this.voiceActive()) {
        Row({ space: ComponentMetrics.spaceSm }) {
          IconButton({ buttonId: 'voice-input-cancel', icon: 'close', iconSize: ComponentMetrics.iconInline,
            label: this.localized($r('app.string.chat_cancel_voice_input_and_restore_the_previous_draft')), onAction: () => this.onVoiceCancel() })
          Row({ space: ComponentMetrics.spaceSm }) {
            if (this.voiceInput.status === 'listening') {
              if (this.voiceInput.levelAvailable) VoiceInputWaveform({ levels: this.voiceInput.levels, color: this.accent }).layoutWeight(1)
              else Row() { WorkbenchIcon({ name: 'mic', iconSize: 20, color: this.accent }) }.layoutWeight(1).justifyContent(FlexAlign.Center)
              Text(voiceElapsedLabel(this.voiceInput.seconds)).id('voice-input-elapsed').fontSize(ComponentMetrics.typeCaption)
                .fontColor($r('app.color.text_secondary')).maxLines(1).flexShrink(0)
                .accessibilityText(this.localized($r('app.string.chat_listening_seconds'), this.voiceInput.seconds))
            } else {
              LoadingProgress().width(20).height(20).color(this.accent)
              Text(this.voiceStatusLabel()).id('voice-input-status').fontSize(ComponentMetrics.typeCaption)
                .fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }
          }.layoutWeight(1).alignItems(VerticalAlign.Center)
          Button({ type: ButtonType.Circle, stateEffect: false }) {
            Stack() {
              Circle().width(36).height(36).fill(this.accent).opacity(0.12)
              WorkbenchIcon({ name: 'check', iconSize: 18, color: this.accent })
            }.width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize)
          }.id('voice-input-finish').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0)
            .backgroundColor(Color.Transparent).enabled(this.voiceInput.status === 'listening')
            .accessibilityText(this.localized($r('app.string.chat_finish_recording_and_keep_text'))).onClick(() => this.onVoiceFinish())
        }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      } else {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text(this.voiceStatusLabel()).id('voice-input-error').fontSize(ComponentMetrics.typeCaption)
            .fontColor($r('app.color.error_color')).layoutWeight(1)
          FormAction({ actionId: 'voice-input-retry', quiet: true,
            label: this.voiceInput.permissionRequired ? this.localized($r('app.string.chat_authorize')) : this.localized($r('app.string.chat_retry')),
            onAction: () => this.onVoice() }).flexShrink(0)
          IconButton({ buttonId: 'voice-input-dismiss', icon: 'close', iconSize: ComponentMetrics.iconInline,
            label: this.localized($r('app.string.chat_close_voice_input_notice')), onAction: () => this.onVoiceCancel() })
        }.width('100%')
      }
    }.id('composer-voice-status').width('100%')
  }

  @Builder private voiceInputOverlay() {
    if (this.voiceInput.taskId === this.task.id && this.voiceInput.status) {
      Column() {
        this.voiceInputStatus()
      }.id('voice-input-floating').width(Math.max(0, Math.min(this.voiceActive() ? 256 : 320, this.historyWidth - 24)))
        .padding(this.voiceActive() ? ComponentMetrics.spaceXs : ComponentMetrics.spaceSm)
        .borderRadius(this.voiceActive() ? ComponentMetrics.touchSize / 2 + ComponentMetrics.spaceXs : ComponentMetrics.surfaceRadius)
        .backgroundColor($r('app.color.component_surface'))
        .border({ width: 0.75, color: $r('app.color.component_border') })
        .shadow({ radius: 12, color: $r('app.color.component_shadow'), offsetY: 3 })
        .translate({ y: '-100%' }).offset({ y: -ComponentMetrics.spaceSm })
    }
  }

  @Builder private messageContext() {
    Column() {
      Row({ space: ComponentMetrics.spaceSm }) {
        WorkbenchIcon({ name: this.task.forkDraft?.editing ? 'edit' : 'fork', iconSize: ComponentMetrics.iconInline })
        Text(this.task.forkDraft?.editing ? this.localized($r('app.string.chat_edit_last_message')) :
          this.sourceTitle ? this.localized($r('app.string.chat_fork_origin'), this.sourceTitle) :
          this.forkSourceLabel() || this.localized($r('app.string.chat_fork_draft')))
          .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        if (this.inForkPreview()) {
          FormAction({ actionId: 'composer-cancel-fork', compact: true, quiet: true, available: !this.agentBusy,
            label: this.localized(this.task.forkDraft?.editing ? $r('app.string.chat_cancel_rewrite') : $r('app.string.chat_cancel_fork_and_restore_draft')),
            accessibilityLabel: this.localized(this.task.forkDraft?.editing ?
              $r('app.string.chat_cancel_editing_and_restore_draft') : $r('app.string.chat_cancel_fork_and_restore_draft')),
            onAction: () => this.onCancelFork() })
        } else {
          FormAction({ actionId: 'composer-return-to-source', compact: true, quiet: true, icon: 'return',
            label: this.localized($r('app.string.chat_return_to_origin')), onAction: () => this.onReturnToSource(this.task.id) })
        }
      }.width('100%')
      if (this.task.forkDraft?.editing) {
        Text($r('app.string.chat_resending_replaces_this_turn_s_reply_actions_already_performed_ar'))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_muted'))
          .width('100%').margin({ bottom: ComponentMetrics.spaceSm })
      }
    }.id('composer-fork-source').width('100%').padding({ left: ComponentMetrics.spaceSm })
  }

  @Builder
  private composer() {
    Column({ space: 0 }) {
      if (!this.inForkPreview()) {
        ForEach([this.task.id], (taskId: string) => {
          ConversationQueueBar({ taskId, queue: this.queue, connected: this.agentConnected, busy: this.agentBusy,
            dismissSupported: this.capabilities.includes('runs.queue.dismiss'),
            steerSupported: this.agentRunning && this.capabilities.includes('runs.queue.steer'),
            onDismiss: async (requestId: string): Promise<void> => { if (taskId === this.task.id) await this.onDismissQueued(requestId); },
            availableWidth: this.historyWidth, availableHeight: this.viewportHeight,
            onCancel: (requestId: string) => { if (taskId === this.task.id) this.onCancelQueued(requestId); },
            onSteer: async (requestId: string): Promise<void> => { if (taskId === this.task.id) await this.onSteerQueued(requestId); },
            onRestore: (entry: AgentQueuedMessage) => { if (taskId === this.task.id) this.restoreQueuedEntry(entry); },
            onFocusComposer: () => { if (taskId === this.task.id) focusControl.requestFocus('session-draft-input'); } })
        }, (taskId: string) => taskId)
      }
      if (this.identitySendPending || this.identitySendError) {
        FormFeedback({ message: this.identitySendPending ? this.localized($r('app.string.identity_restoring')) : this.identitySendError,
          error: !this.identitySendPending, neutral: this.identitySendPending })
          .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
      }
      if (this.messageActionError && this.messageActionError !== this.connectionError()) {
        FormFeedback({ message: this.messageActionError, error: true }).padding(ComponentMetrics.spaceSm)
      }
      if (this.inForkPreview() || this.sourceTitle) this.messageContext()
      this.composerContext()
      ComposerCard({ focused: this.composerFocused }) {
        if ((this.task.attachments?.length ?? 0) > 0) this.composerAttachments()
        ForEach([this.task.id], (taskId: string) => {
          ComposerTextArea({ taskId, value: this.task.draft, placeholder: this.voiceActive() ? this.localized($r('app.string.chat_speak_now_transcribed_text_will_appear_here')) : this.placeholder(),
            readOnly: this.voiceActive(), suggestion: this.promptSuggestion,
            onAcceptSuggestion: this.onAcceptPromptSuggestion,
            onSubmit: (id: string): void => { if (id === this.task.id) this.send(); },
            onDraft: (id: string, value: string) => this.onDraft(value, id),
            onFocusChanged: (id: string, focused: boolean) => { if (id === this.task.id) this.composerFocused = focused; },
            onComposing: (id: string, composing: boolean) => {
              if (id !== this.task.id) return;
              this.composerComposing = composing;
              if (composing) this.onDraftComposition(id);
            } })
            .padding(this.historyWidth >= 420 && this.viewportHeight >= 560 ?
              { top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceLg, left: ComponentMetrics.spaceXs, right: ComponentMetrics.spaceXs } : 0)
            .enabled(!(this.inForkPreview() && this.agentBusy))
        }, (taskId: string) => taskId)
        Row({ space: 0 }) {
          ForEach([this.task.id], (taskId: string) => {
            ComposerActions({ taskId, showResources: !this.globalSession(), actionsEnabled: this.composerActionsEnabled(),
              resourceRequest: this.resourceRequest,
              availableWidth: this.historyWidth, availableHeight: this.viewportHeight,
              onBeforeOpen: () => { ChatTextSelection.dismiss(); this.modelPickerOpen = false; this.queueModeOpen = false; },
              onAddFiles: () => this.onAddAttachments(), onAddImages: () => this.onAddImages(),
              sendWithBrowserContinuation: this.canSendWithBrowserContinuation(), desktopBrowserContinuation: desktopArkWebAvailable(),
              onSendWithBrowserContinuation: (): void => { if (taskId === this.task.id) this.send(true); },
              onResources: () => this.onResources(), onCommand: (command: string) => this.useCommand(command) })
          }, (taskId: string) => taskId)
          if (this.showSessionControl()) {
            ForEach([this.task.id], (taskId: string) => {
              ConversationSessionControl({ taskId, usage: this.inForkPreview() ? undefined : this.usage, activity: this.activity,
                supported: this.capabilities.includes('session.usage'), connected: this.agentConnected, busy: this.agentBusy, running: this.running(),
                canCompact: !this.voiceActive() && !this.inForkPreview() && this.capabilities.includes('session.compact'), availableWidth: this.historyWidth, availableHeight: this.viewportHeight,
                onCompact: () => this.onCompact() }).enabled(!this.voiceActive())
            }, (taskId: string) => taskId)
          }
          Row() {
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Row({ space: 4 }) {
                if (this.activeAccount()) ProviderIcon({ provider: this.activeAccount()?.provider ?? '', iconSize: 16, compact: true }).flexShrink(0)
                if (this.showModelName()) {
                  Text(modelDisplayName(this.activeModelName()) || this.localized($r('app.string.chat_choose_model'))).fontSize(13).fontColor($r('app.color.text_primary'))
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                }
                if (this.showThinking()) {
                  Text(this.localized($r('app.string.chat_thinking_level'), agentThinkingLabel(this.activeThinkingLevel()))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).maxLines(1)
                }
                WorkbenchIcon({ name: 'chevron-down', iconSize: 12, color: $r('app.color.text_muted') })
              }.width('100%').constraintSize({ minHeight: 30 }).padding({ left: 4, right: 4 })
                .borderRadius(ComponentMetrics.controlRadius)
            }.id('composer-account').constraintSize({ minHeight: ComponentMetrics.touchSize }).width(this.modelPillWidth()).padding(0).backgroundColor(Color.Transparent)
              .borderRadius(ComponentMetrics.controlRadius).enabled(!this.voiceActive())
              .accessibilityText(this.localized($r('app.string.chat_choose_model_label'), this.activeAccountName() ? this.activeAccountName() + ', ' + this.composerModelLabel() : this.localized($r('app.string.chat_not_configured'))))
              .onClick(() => { ChatTextSelection.dismiss(); this.queueModeOpen = false; this.modelPickerOpen = !this.modelPickerOpen; })
              .onDisAppear(() => { this.modelPickerOpen = false; })
              .bindPopup(this.modelPickerOpen, { builder: this.modelPicker, placement: Placement.Top,
                width: this.modelPickerWidth(), popupColor: Color.Transparent, enableArrow: false,
                radius: ComponentMetrics.popupRadius, targetSpace: 8, autoCancel: true, focusable: true,
                onStateChange: (event) => { if (!event.isVisible) this.modelPickerOpen = false; } })
          }.layoutWeight(1).justifyContent(FlexAlign.End)
          if (this.showSideChatAction()) {
            IconButton({ buttonId: 'composer-side-chat', icon: 'messages', iconSize: ComponentMetrics.workbenchIcon, subtleHover: true,
              label: this.localized($r('app.string.side_chat_title')),
              onAction: () => this.onOpenTool('side-chat') })
          }
          if (this.running() && !this.hasComposerContent()) {
            ComposerPrimaryAction({ buttonId: 'agent-stop', icon: 'stop', available: this.agentConnected && !this.agentBusy,
              label: this.localized(this.globalSession() ? $r('app.string.chat_stop_phone_agent') : $r('app.string.chat_stop_current_remote_task')),
              onAction: () => this.stopRun() })
          } else if (this.voiceActive() || !this.hasComposerContent()) {
            IconButton({ buttonId: 'composer-voice', icon: 'mic', iconSize: ComponentMetrics.workbenchIcon, subtleHover: true,
              color: this.voiceActive() ? this.accent : $r('app.color.workbench_secondary'),
              available: !(this.inForkPreview() && this.agentBusy),
              label: this.voiceActive() ? this.localized($r('app.string.chat_finish_voice_input')) : this.localized($r('app.string.chat_voice_input')),
              onAction: () => { if (this.voiceActive()) this.onVoiceFinish(); else this.onVoice(); } })
          }
          if (this.showResendLabel()) {
            FormAction({ actionId: 'agent-send', compact: true, emphasized: true, icon: 'send', available: this.primaryCanSend(),
              label: this.primaryActionLabel(), onAction: () => this.primarySend() })
          } else if (!(this.running() && !this.hasComposerContent())) {
            ComposerPrimaryAction({ buttonId: 'agent-send', icon: this.primaryContinue() ? 'play' : 'send', available: this.primaryCanSend(),
              label: this.primaryActionLabel(), onAction: () => this.primarySend(),
              onLongPress: () => { if (!this.isSideCommand() && this.running() && this.agentConnected) this.stopRun(); } })
          }
        }.width('100%').padding({ left: 2, right: 2, bottom: ComponentMetrics.spaceXs })
      }
    }.width('100%').padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceXs })
      .backgroundColor($r('app.color.workbench_background'))
      .clip(false).overlay(this.voiceInputOverlay, { align: Alignment.Top })
  }

  private primaryActionLabel(): string {
    if (this.isSideCommand()) return this.localized($r('app.string.side_chat_send'));
    if (this.primaryContinue()) return this.localized($r('app.string.chat_continue_the_unfinished_task'));
    if (this.running()) return this.localized($r('app.string.chat_add_to_queue'));
    if (this.task.forkDraft?.editing) return this.localized($r('app.string.chat_resend_edit'));
    if (this.inForkPreview()) return this.localized($r('app.string.chat_create_fork_and_send'));
    return this.localized(this.globalSession() ? $r('app.string.chat_send_to_global_assistant') : $r('app.string.chat_send_to_remote_agent'));
  }

  @Builder private historyEdge(direction: 'before' | 'after') {
    if (!this.inForkPreview() && ((direction === 'before' ? this.history?.before : this.history?.after) ||
      (this.historyError && this.historyDirection === direction))) {
      Row({ space: 6 }) {
        if (this.historyLoading && this.historyDirection === direction) LoadingProgress().width(16).height(16)
        if (this.agentConnected && !this.historyLoading && !this.historyError) {
          FormAction({ actionId: 'conversation-load-' + direction, quiet: true,
            label: this.localized(direction === 'before' ? $r('app.string.chat_load_earlier_messages') : $r('app.string.chat_load_later_messages')),
            onAction: () => { this.loadHistory(direction); } }).layoutWeight(1)
        } else {
        Text(this.historyError && this.historyDirection === direction ? this.historyError :
          !this.agentConnected ? this.localized($r('app.string.chat_connect_to_load_more')) : this.historyLoading && this.historyDirection === direction ? this.localized($r('app.string.chat_loading')) :
          direction === 'before' ? this.localized($r('app.string.chat_pull_down_further_for_earlier_messages')) : this.localized($r('app.string.chat_swipe_up_further_for_later_messages')))
          .fontSize(ComponentMetrics.typeCaption).fontColor(this.historyError && this.historyDirection === direction ?
            $r('app.color.error_color') : $r('app.color.text_muted')).layoutWeight(1)
        }
        if (this.historyError && this.historyDirection === direction) {
          FormAction({ label: this.localized($r('app.string.chat_retry')), quiet: true, available: !this.historyLoading && this.agentConnected,
            onAction: () => { this.loadHistory(direction); } }).flexShrink(0)
        }
      }.width('100%').constraintSize({ minHeight: 28 }).padding({ left: 8, right: 8 })
    }
  }

  @Builder private transcriptList(groupedSelection: boolean) {
    List({ scroller: this.messageScroller }) {
      ListItem() {
        Column({ space: 0 }) {
          this.historyEdge('before')
          if (!this.inForkPreview() && this.executionHistory.length > 0 && !this.hasStructuredProcess()) {
            Column() { this.executionRecords(groupedSelection) }.width('100%').padding({ bottom: 8 })
          }
        }.width('100%')
      }.id('conversation-history-earlier').width('100%')
      LazyForEach(this.listData, (row: ConversationListRow) => {
        ListItem() {
          ConversationListItem({ row: row, taskId: this.task.id, groupedSelection: groupedSelection,
            feedbackSendingId: this.feedbackSendingId, feedbackSentIds: this.feedbackSentIds,
            recovery: row.message.id === this.recoveryMessageId(), recoveryEnabled: this.canContinue(),
            failureCode: row.kind === 'error' && row.message.id === this.recoveryMessageId() ? this.failureCode : '',
            onAccounts: this.onAccounts,
            onContinue: () => { this.continueExecution(); },
            onFeedback: this.onFeedback,
            onReadDetail: (ref: string, field: string, offset: number) => this.onReadDetail(this.task.id, ref, field, offset),
            editVisible: row.message.role === 'user' && row.message.id === this.latestUserId(),
            editEnabled: this.canEdit(row.message), onEdit: () => this.onEdit(row.message.id),
            forkVisible: !this.globalSession() && !this.task.workspace, forkEnabled: this.canFork(row.message),
            onFork: () => this.onFork(row.message.id), onBeforeResize: () => this.beforeDisclosure(),
            onToggleProcess: () => this.toggleProcess(row.message), onToggleFiles: () => this.toggleFiles(row.message),
            onLoadFiles: () => this.loadFileChanges(row.message),
            onQuoteReply: (text: string, side: boolean) => {
              if (this.displayedMessages.includes(row.message)) this.onQuoteReply(this.task.id, text, side);
            },
            onOpenProcessFile: (path: string) => this.openProcessFile(row.message, path), onContentChanged: () => this.contentDisclosureChanged() })
        }.id('conversation-row-' + row.id).width('100%')
          .onSizeChange((_old: SizeOptions, size: SizeOptions) => this.measureRow(this.task.id, row.id, Number(size.height)))
      }, (row: ConversationListRow) => row.id)
      ListItem() {
      Column() {
        this.historyEdge('after')
        if (this.historyError && (this.historyDirection === 'around' || this.historyDirection === 'latest')) {
          Row({ space: ComponentMetrics.spaceSm }) {
            FormFeedback({ message: this.historyError, error: true }).layoutWeight(1)
            FormAction({ label: this.localized($r('app.string.chat_retry')), quiet: true, available: !this.historyLoading && this.agentConnected,
              onAction: () => { this.loadHistory(this.historyDirection, this.historyEntry); } }).flexShrink(0)
          }.width('100%').padding({ left: 8, right: 8 })
        }
        if (this.navigationError && !this.inForkPreview()) {
          Row({ space: ComponentMetrics.spaceSm }) {
            Text(this.navigationReady ? this.localized($r('app.string.chat_could_not_refresh_navigation')) : this.localized($r('app.string.chat_could_not_load_navigation_showing_loaded_messages'))).fontSize(ComponentMetrics.typeCaption)
              .fontColor($r('app.color.text_muted')).layoutWeight(1)
            FormAction({ label: this.localized($r('app.string.chat_retry_navigation')), quiet: true, available: !this.navigationLoading && this.agentConnected,
              onAction: () => this.retryNavigation() }).flexShrink(0)
          }.width('100%').padding({ left: 8, right: 8 })
        }
        if (this.history?.after && !this.inForkPreview()) {
          Row() {
            FormAction({ label: this.localized($r('app.string.chat_jump_to_latest')), quiet: true, icon: 'chevron-down',
              available: !this.historyLoading && this.agentConnected, onAction: () => { this.loadHistory('latest'); } })
          }.width('100%').justifyContent(FlexAlign.Center)
        }
        if (!this.inForkPreview() && this.agentConnected && this.running() && (activityLabel(this.activity) || !this.displayedMessages.some((message: ChatMessageState) => message.kind === 'process' && message.running))) {
          Row({ space: 6 }) {
            LoadingProgress().width(16).height(16)
            Text(this.runStatusText()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          }.constraintSize({ minHeight: 28 }).width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ bottom: 4 })
      }.id('conversation-list-footer').width('100%')
        .onSizeChange(() => this.scheduleMeasurements())
    }
    .id('conversation-list').cachedCount(3).maintainVisibleContentPosition(true)
    .padding({ left: ComponentMetrics.spaceLg, right: this.showNavigator() ? 0 : ComponentMetrics.spaceLg, top: ComponentMetrics.spaceSm })
    .height('100%')
    .layoutWeight(1)
    .onSizeChange((_old: SizeOptions, size: SizeOptions) => this.viewportSizeChanged(size))
    .scrollBar(this.showNavigator() ? BarState.Off : BarState.Auto)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .onWillScroll((offset: number, state: ScrollState, source: ScrollSource) => this.userWillScroll(source, offset, state))
    .onScrollIndex((start: number, end: number) => this.visibleRowsChanged(start - 1, end - 1))
    .onReachStart(() => this.scheduleEdgeHistory()).onReachEnd(() => this.scheduleEdgeHistory())
    .onDidScroll((): void => {
      this.recordUserScroll();
      this.scheduleMeasurements(); this.scheduleEdgeHistory();
    })
    .onScrollStop((): void => this.scrollStopped())
  }

  build() {
    Column({ space: 0 }) {
      this.chatHeader()
      if (this.runtimeUpdate) RuntimeUpdateBanner({ update: this.runtimeUpdate!, onRetry: this.onRetryRuntimeUpdate,
        canStop: this.agentConnected && this.running() && !this.agentBusy && this.hasComposerContent(),
        onStop: (): void => this.stopRun() })
      Stack({ alignContent: Alignment.TopStart }) {
      Row({ space: 0 }) {
        if (deviceInfo.sdkApiVersion >= 26) {
          SelectionContainer({ controller: this.transcriptSelectionController() }) {
            Column() { this.transcriptList(true) }.width('100%').height('100%')
          }
          // Only explicitly selectable text participates; controls and labels keep their own interactions.
          .copyOption(CopyOptions.None)
          .onTextSelectionChange((parts: string[]) => this.onTranscriptSelection(parts))
          .onWillCopy(copySelectionAsPlainText)
          .height('100%').layoutWeight(1)
        } else {
          this.transcriptList(false)
        }
        if (this.showNavigator()) {
          ConversationNavigator({ anchors: this.anchors, activeIndex: this.activeAnchor, visibleEndIndex: this.visibleAnchorEnd,
            availableWidth: this.historyWidth, unseen: this.hasUnseenOutput && !this.followLatest,
            complete: this.navigationReady || !this.paginatedHistory() || this.inForkPreview(),
            loading: this.navigationLoading && !this.navigationReady, busy: this.historyLoading,
            contextKey: this.task.id + ':' + this.historyWidth + ':' + this.projectsVisible + ':' + this.toolsVisible + ':' + this.navigationRevision,
            onBegin: () => this.beginNavigation(), onCancel: () => this.cancelNavigation(),
            onJump: (id: string) => this.jumpToAnchor(id), onLatest: () => this.returnToLatest() })
            .zIndex(2)
        }
      }.width('100%').height('100%').clip(false).alignItems(VerticalAlign.Top)
        .onAreaChange((_old: Area, area: Area) => {
          this.historyWidth = Number(area.width); this.historyHeight = Number(area.height);
          this.scheduleMeasurements();
        })
      if (this.showWelcome()) {
        Column() { this.welcome() }.width('100%').height('100%').clip(true)
          .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      }
      }.width('100%').layoutWeight(1)
      if (this.hasUnseenOutput && !this.followLatest && !this.showNavigator()) {
        FormAction({ actionId: 'agent-latest', label: this.localized($r('app.string.chat_jump_to_latest')), icon: 'chevron-down',
          onAction: () => this.returnToLatest() })
      }
      if (this.showConnectionFeedback()) {
        Column() {
          AgentConnectionPane({ status: this.agentStatus, error: this.connectionError(), errorKind: this.agentErrorKind,
            hiShellOffline: this.hiShellOffline,
            connected: this.agentConnected, sshDisconnected: this.sshDisconnected, hasDraft: this.hasComposerContent(),
            busy: this.agentConnectionBusy, feedbackId: this.feedbackConnectionId, feedbackSendingId: this.feedbackSendingId,
            feedbackSentIds: this.feedbackSentIds, accountName: this.activeAccountName(), onFeedback: this.onFeedback,
            onConnect: () => this.onConnectAgent(), onAccounts: () => this.onAccounts() })
        }.width('100%').padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceSm })
      }
      if (this.recoveryError && this.recoveryError !== this.connectionError()) {
        FormFeedback({ message: this.recoveryError, error: true })
          .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm })
      }
      this.composer()
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.workbench_background'))
    .onKeyPreIme((event: KeyEvent): boolean => this.handleEscape(event))
  }
}
