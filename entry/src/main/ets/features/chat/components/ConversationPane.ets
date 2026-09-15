import { TaskAttachment, attachmentSize, attachmentTarget } from '../../../core/workspace/TaskAttachment';
import { common } from '@kit.AbilityKit';
import { RemoteWorkspaceRuntime, RemoteWorkspaceHandle } from '../../workspace/service/RemoteWorkspaceRuntime';
import { WorkspaceView } from '../../workspace/service/RemoteWorkspaceController';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ChatMessage, TaskSession, ToolKind, workspaceKey } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { agentProviderLabel, AgentAccountInfo, agentProviderModels, agentSessionModelId, agentThinkingLevels, agentModelThinkingLevel, agentThinkingLabel } from '../../../core/agent/AgentAccount';
import { AgentProviderModel } from '../../../core/agent/AgentProviderCatalog';
import { AgentConnectionPane } from './AgentConnectionPane';
import { ModelPickerCard } from './ModelPickerCard';
import { ComposerTextArea } from './ComposerTextArea';
import { modelDisplayName } from '../model/ModelPickerPresentation';
import { ChatMessageState, updateChatMessages } from '../model/MarkdownPresentation';
import { ConversationListItem } from './ConversationListItem';
import { ConversationListData, ConversationListRow } from '../model/ConversationListData';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { LengthMetrics } from '@kit.ArkUI';
import { conversationDisplayMessages, ConversationDisplayMessage } from '../model/ConversationPresentation';
import { ConversationNavigator } from './ConversationNavigator';
import { ConversationAnchor, ConversationNavigationCache, conversationAnchors } from '../model/ConversationNavigation';
import { ChatTextSelection, ChatTextSelectionOwner } from '../service/ChatTextSelection';

interface ConversationReadingPosition { rowId: string; offset: number; }

/** Remote Agent conversation. Layout changes never create or stop a remote run. */
@Component
export struct ConversationPane {
  @Prop
  @Watch('onTaskChanged')
  task: TaskSession;
  @Prop @Watch('syncBranchContext') host: HostProfile;
  @Prop agentStatus: string = '未连接';
  @Prop agentError: string = '';
  @Prop @Watch('syncBranchContext') agentConnected: boolean = false;
  @Prop agentBusy: boolean = false;
  @Prop accounts: AgentAccountInfo[] = [];
  @Prop selectedAccountId: string = '';
  @Prop selectedModelId: string = '';
  @Prop selectedThinkingLevel: string = '';
  @Prop projectsVisible: boolean = false;
  @Prop toolsVisible: boolean = false;
  @Prop toolKind: ToolKind = 'terminal';
  @Prop viewportWidth: number = 600;
  @Prop viewportHeight: number = 800;
  @Prop @Watch('onPaneVisibilityChanged') paneVisible: boolean = true;
  @State private modelPickerOpen: boolean = false;
  @Prop @Watch('onAuxiliaryContentChanged') executionHistory: string[] = [];
  onConnectAgent: () => void = (): void => {};
  onAccounts: () => void = (): void => {};
  onSelectModel: (accountId: string, modelId: string, thinkingLevel?: string) => void = (_accountId: string, _modelId: string, _thinkingLevel?: string): void => {};
  onStop: () => void = (): void => {};
  onDraft: (value: string, taskId: string) => void = (_value: string, _taskId: string): void => {};
  onSend: () => void = (): void => {};
  onOpenTool: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  @Prop attachmentsBusy: boolean = false;
  onAddAttachments: () => void = (): void => {};
  onRemoveAttachment: (id: string) => void = (_id: string): void => {};
  onRetryAttachment: (id: string) => void = (_id: string): void => {};
  onVoice: () => void = (): void => {};
  onToggleTools: () => void = (): void => {};

  private messageScroller: Scroller = new Scroller();
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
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
  private anchorRows: number[] = [];
  private followByTask: Map<string, boolean> = new Map<string, boolean>();
  private expandedProcesses: Set<string> = new Set<string>();
  private readingAnchorId: string = '';
  private readingAnchorOffset: number = 0;
  @State private displayedMessages: ChatMessageState[] = [];
  @State private followLatest: boolean = true;
  @State private hasUnseenOutput: boolean = false;
  @State private executionExpanded: boolean = false;
  private restoringScroll: boolean = false;
  private userScrolling: boolean = false;
  private navigationCache: ConversationNavigationCache = new ConversationNavigationCache();
  private measureFrame: FrameUpdate = new FrameUpdate();
  private navigationActive: boolean = false;
  private navigationWasFollowing: boolean = false;
  private navigatorVisibleTasks: Set<string> = new Set<string>();
  private conversationTurns: number = 0;
  @State private navigatorLatched: boolean = false;
  @State private anchors: ConversationAnchor[] = [];
  @State private activeAnchor: number = 0;
  @State private historyWidth: number = 0;
  @State private historyHeight: number = 0;
  @StorageProp('workbenchForeground') @Watch('syncBranchContext') private branchForeground: boolean = true;
  @State private gitBranch: string = '';
  private branchHandle?: RemoteWorkspaceHandle;
  private branchKey: string = '';
  private detachBranch?: () => void;
  private branchTimer: number = -1;
  private branchTaskStatus: string = '';
  private contentHeight: number = 0;
  private scrollViewportHeight: number = 0;
  @State private composerComposing: boolean = false;

  aboutToAppear(): void {
    this.onTaskChanged();
  }

  aboutToDisappear(): void {
    this.clearBranchContext();
    this.selections.dispose();
    this.cancelMeasurements();
    this.cancelListRefresh();
    this.cancelAuxiliaryUpdate();
    this.cancelNavigation();
    this.rememberScrollOffset();
    if (this.scrollTimer !== -1) {
      clearTimeout(this.scrollTimer);
      this.scrollTimer = -1;
    }
  }

  private onTaskChanged(): void {
    const switched = this.visibleTaskId !== this.task.id;
    if (switched) { this.rememberScrollOffset(); this.cancelListRefresh(); }
    const visible = conversationDisplayMessages(this.task.messages, this.running());
    const contentChanged = switched || this.messagesChanged(visible);
    if (contentChanged) {
      this.displayedMessages = updateChatMessages(switched ? [] : this.displayedMessages, visible);
      this.displayedMessages.forEach((message: ChatMessageState) => {
        if (message.kind === 'process') message.expanded = this.expandedProcesses.has(this.task.id + ':' + message.id);
      });
    }
    if (switched) this.navigationCache.clear();
    if (contentChanged) {
      this.anchors = conversationAnchors(visible.filter((message: ConversationDisplayMessage) => message.kind !== 'process'), this.navigationCache);
      this.conversationTurns = this.task.messages.filter((message: ChatMessage) => message.role === 'user').length;
    }
    if (switched) {
      this.composerComposing = false;
      this.modelPickerOpen = false;
      this.cancelNavigation();
      this.cancelScroll();
      this.cancelMeasurements();
      this.activeAnchor = 0; this.contentHeight = 0;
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
      this.onAgentContentChanged();
    }
    if (switched || this.branchTaskStatus !== this.task.status) {
      this.branchTaskStatus = this.task.status; this.syncBranchContext();
    }
    if (this.conversationTurns < 20) {
      this.navigatorLatched = false; this.navigatorVisibleTasks.delete(this.task.id);
    }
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

  private toggleProcess(message: ChatMessageState): void {
    this.beforeDisclosure();
    message.expanded = !message.expanded;
    const key = this.task.id + ':' + message.id;
    if (message.expanded) this.expandedProcesses.add(key);
    else this.expandedProcesses.delete(key);
    this.refreshList(); this.scheduleMeasurements();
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
    this.listData.update(this.task.id, this.displayedMessages);
    this.anchorRows = this.anchors.map((anchor: ConversationAnchor) => this.listData.messageIndex(anchor.messageId));
    this.contentHeight = this.listData.estimatedHeight();
  }
  private contentDisclosureChanged(): void { this.refreshList(); this.scheduleMeasurements(); }

  private rememberReadingAnchor(): void {
    if (this.followLatest) { this.readingAnchorId = ''; return; }
    const index = Math.min(this.firstVisible, this.listData.totalCount() - 1);
    if (index < 0) return;
    try {
      const rect = this.messageScroller.getItemRect(index);
      if (rect.height <= 0) return;
      this.readingAnchorId = this.listData.getData(index).id;
      this.readingAnchorOffset = -rect.y;
    } catch (_) {}
  }

  private restoreReadingAnchor(): void {
    if (!this.readingAnchorId || this.followLatest || this.userScrolling || this.navigationActive || !this.paneVisible) return;
    const index = this.listData.indexOf(this.readingAnchorId);
    if (index < 0) return;
    this.restoringScroll = true;
    try {
      const rect = this.messageScroller.getItemRect(index);
      if (rect.height > 0) {
        const offset = Math.min(this.readingAnchorOffset, Math.max(0, rect.height - 1));
        const delta = rect.y + offset;
        if (Math.abs(delta) >= 0.5) this.messageScroller.scrollBy(0, delta);
      } else {
        this.messageScroller.scrollToIndex(index, false, ScrollAlign.START,
          { extraOffset: LengthMetrics.vp(this.readingAnchorOffset) });
      }
    } catch (_) {
      this.messageScroller.scrollToIndex(index, false, ScrollAlign.START,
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
    if (this.followLatest) this.scheduleScroll();
    else this.hasUnseenOutput = true;
  }

  private cancelScroll(): void {
    if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer);
    this.scrollTimer = -1;
  }

  private scheduleScroll(): void {
    // Throttle, rather than debounce: a fast token stream must not postpone scrolling indefinitely.
    if (this.scrollTimer !== -1) return;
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

  private keepLatestInLayout(): void {
    if (!this.paneVisible || !this.followLatest || this.navigationActive || this.userScrolling ||
      this.listData.totalCount() === 0 || this.messageScroller.isAtEnd()) return;
    // Index addressing does not require measuring every preceding message or trusting an estimated total height.
    this.restoringScroll = true;
    this.messageScroller.scrollToIndex(this.listData.totalCount(), false, ScrollAlign.END);
    this.restoringScroll = false;
  }

  private userWillScroll(source: ScrollSource): void {
    if (source === ScrollSource.SCROLLER || source === ScrollSource.SCROLLER_ANIMATION || source === ScrollSource.EDGE_EFFECT) return;
    this.cancelScroll(); this.userScrolling = true; this.followLatest = false;
  }

  private scrollStopped(): void {
    if (this.restoringScroll) return;
    // Programmatic scroll completion can arrive after another token changed the content height.
    // Only user scroll completion changes the user's follow preference.
    if (this.userScrolling) {
      this.userScrolling = false;
      this.followLatest = this.messageScroller.isAtEnd();
      if (this.followLatest) this.hasUnseenOutput = false;
      this.rememberReadingAnchor();
    }
    this.rememberScrollOffset();
  }

  private jumpToLatest(): void {
    ChatTextSelection.dismiss();
    this.navigationActive = false; this.userScrolling = false; this.cancelScroll();
    this.followLatest = true; this.hasUnseenOutput = false;
    this.readingAnchorId = '';
    this.followByTask.set(this.task.id, true); this.scheduleScroll();
  }

  private rememberScrollOffset(): void {
    if (this.visibleTaskId.length > 0 && !this.restoringScroll) {
      if (!this.userScrolling) this.rememberReadingAnchor();
      if (this.readingAnchorId) this.readingPositions.set(this.visibleTaskId,
        { rowId: this.readingAnchorId, offset: this.readingAnchorOffset });
      this.followByTask.set(this.visibleTaskId, this.followLatest);
    }
  }

  private showNavigator(): boolean {
    return this.navigatorLatched && this.historyHeight >= 160;
  }

  private updateNavigatorVisibility(): void {
    // Latch per conversation: a keyboard/fold resize must not make the rail flicker.
    if (this.navigatorLatched || this.conversationTurns < 20 || this.historyHeight < 240 ||
      !Number.isFinite(this.historyHeight) || !Number.isFinite(this.contentHeight)) return;
    if (this.contentHeight > this.historyHeight * 2) {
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
    const measuredTask = this.visibleTaskId;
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
    if (this.userScrolling) this.rememberReadingAnchor();
    this.updateActiveAnchor();
  }

  private updateActiveAnchor(): void {
    let low = 0, high = this.anchorRows.length - 1, active = this.anchorRows.length > 0 ? 0 : -1;
    while (low <= high) {
      const middle = Math.floor((low + high) / 2);
      if (this.anchorRows[middle] <= this.firstVisible) { active = middle; low = middle + 1; }
      else high = middle - 1;
    }
    if (active >= 0 && this.activeAnchor !== active) this.activeAnchor = active;
  }

  private beginNavigation(): void {
    if (this.navigationActive) return;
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
    const anchor = this.anchors.find((item: ConversationAnchor) => item.id === id);
    const index = anchor ? this.listData.messageIndex(anchor.messageId) : -1;
    if (index < 0) { this.cancelNavigation(); return; }
    ChatTextSelection.dismiss(); this.cancelScroll();
    this.navigationActive = false; this.userScrolling = false; this.followLatest = false;
    this.restoringScroll = true;
    this.readingAnchorId = this.listData.getData(index).id; this.readingAnchorOffset = 0;
    this.messageScroller.scrollToIndex(index, false, ScrollAlign.START);
    this.restoringScroll = false;
    this.firstVisible = index; this.updateActiveAnchor();
    this.followByTask.set(this.visibleTaskId, false);
    this.readingPositions.set(this.visibleTaskId, { rowId: this.readingAnchorId, offset: 0 });
  }

  private running(): boolean { return this.task.status === 'running' || this.task.status === 'waiting'; }
  private activeAccount(): AgentAccountInfo | undefined {
    return this.selectedAccountId ? this.accounts.find((account: AgentAccountInfo) => account.id === this.selectedAccountId) : this.accounts[0];
  }
  private activeAccountName(): string {
    const account = this.activeAccount();
    return account ? agentProviderLabel(account.provider) : '';
  }
  private activeModelId(): string {
    const account = this.activeAccount();
    return account ? agentSessionModelId(account, this.selectedModelId) : '';
  }
  private activeModelName(): string {
    const account = this.activeAccount();
    if (!account) return '';
    return agentProviderModels(account.provider).find((model: AgentProviderModel) => model.id === this.activeModelId())?.name ?? '重新选择模型';
  }
  private thinkingOptions(): string[] {
    const account = this.activeAccount();
    return account ? agentThinkingLevels(account.provider, this.activeModelId()) : [];
  }
  private activeThinkingLevel(): string {
    const account = this.activeAccount();
    return account ? agentModelThinkingLevel(account.provider, this.activeModelId(), this.selectedThinkingLevel) : 'off';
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
    return account !== undefined && agentProviderModels(account.provider).some((model: AgentProviderModel) => this.isModelSelected(account.id, model.id));
  }
  private canSend(): boolean {
    return this.agentConnected && !this.agentBusy && !this.running() && !this.composerComposing && this.modelAvailable() &&
      !(this.task.attachments ?? []).some((file: TaskAttachment) => file.status !== 'ready' || file.target !== attachmentTarget(this.host, this.task.directory)) &&
      (this.task.draft.trim().length > 0 || (this.task.attachments?.length ?? 0) > 0);
  }
  private send(): void { if (this.canSend()) { this.jumpToLatest(); this.onSend(); } }
  private placeholder(): string {
    if (this.running()) return '继续写下一条任务…';
    return '描述任务，或粘贴代码…';
  }

  private onPaneVisibilityChanged(): void {
    if (!this.paneVisible) this.modelPickerOpen = false;
    this.syncBranchContext();
  }
  private modelPickerWidth(): number { return Math.min(360, Math.max(200, this.viewportWidth - 24)); }
  private modelPillWidth(): number {
    const contentWidth = modelDisplayName(this.activeModelName() || '选择模型').length * 7 +
      (this.historyWidth >= 420 && this.thinkingOptions().length > 1 && this.activeThinkingLevel() !== 'off' ? 86 : 24);
    return Math.min(contentWidth, 300, Math.max(72, this.historyWidth - 156));
  }

  @Builder private modelPicker() {
    ModelPickerCard({ accounts: this.accounts, accountId: this.activeAccount()?.id ?? '',
      modelId: this.activeModelId(), modelName: this.activeModelName(), thinkingLevel: this.activeThinkingLevel(),
      levels: this.thinkingOptions(), selectionEnabled: !this.running() && !this.agentBusy, availableHeight: this.viewportHeight,
      onSelectModel: (accountId: string, modelId: string) => this.onSelectModel(accountId, modelId),
      onSelectThinking: (level: string) => this.chooseThinkingLevel(level),
      onAccounts: () => { this.modelPickerOpen = false; this.onAccounts(); },
      onClose: () => { this.modelPickerOpen = false; } })
  }

  @Builder private edgeNavigation() {
    // The tool shortcut stays independent of the global project sidebar handle.
    Row() {
      Blank().layoutWeight(1).hitTestBehavior(HitTestMode.None)
      if (!this.toolsVisible) {
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: this.toolKind, iconSize: 18 })
        }.id('chat-open-tools').width(44).height(44).padding(0).borderRadius(12)
          .backgroundColor($r('app.color.panel_background')).accessibilityText('展开工具区')
          .onClick(() => { this.modelPickerOpen = false; this.onToggleTools(); })
      }
    }.width('100%').padding({ left: 4, right: 4, top: 4 }).alignItems(VerticalAlign.Top)
      .hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder private executionRecords() {
    Column({ space: 4 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: this.executionExpanded ? 'chevron-down' : 'chevron-right', iconSize: 14 })
          Text('执行记录（' + this.executionHistory.length + '）').fontSize(12).fontColor($r('app.color.text_secondary'))
        }.width('100%')
      }.id('agent-execution-records').width('100%').height(44).padding({ left: 2, right: 2 })
        .backgroundColor(Color.Transparent).accessibilityText(this.executionExpanded ? '收起执行记录' : '展开执行记录')
        .onClick(() => { ChatTextSelection.dismiss(); this.executionExpanded = !this.executionExpanded; })
      if (this.executionExpanded) {
        Column({ space: 6 }) {
          ForEach(this.executionHistory, (record: string, index: number) => {
            Text(record, { controller: this.selections.controller('record-' + index + ':' + record) }).fontSize(12).fontFamily('monospace').lineHeight(18).width('100%')
              .fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.InApp)
              .onTextSelectionChange((start: number, end: number) => this.selections.changed('record-' + index + ':' + record, start, end))
              .onDisAppear(() => this.selections.release('record-' + index + ':' + record))
          }, (record: string, index: number) => index + ':' + record)
        }.width('100%').padding(8).alignItems(HorizontalAlign.Start)
          .borderRadius(8).backgroundColor($r('app.color.panel_background'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private emptyConversation(): boolean {
    return this.displayedMessages.length === 0 && this.executionHistory.length === 0 && !this.running();
  }

  private machineAddress(): string {
    const hostname = this.host.hostname.includes(':') ? '[' + this.host.hostname + ']' : this.host.hostname;
    return this.host.username + '@' + hostname + (this.host.port === 22 ? '' : ':' + this.host.port);
  }

  @Builder private welcome() {
    Column({ space: 16 }) {
      if (this.historyHeight >= 210) {
        WorkbenchIcon({ name: 'session-start', iconSize: 56, color: $r('app.color.text_muted') })
      }
      Text('想在 ' + this.task.project + ' 中完成什么？')
        .id('conversation-welcome-title').fontSize(this.historyWidth >= 560 ? 26 : 22)
        .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .textAlign(TextAlign.Center).width('100%').maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.historyHeight >= 150) {
        Text('描述问题、编写代码或排查故障，从第一条消息开始。')
          .fontSize(13).lineHeight(21).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center).width('100%')
      }
    }.id('conversation-welcome').width('100%').constraintSize({ maxWidth: 600 })
      .padding({ left: 28, right: 28, top: 44, bottom: 16 }).alignItems(HorizontalAlign.Center)
      .hitTestBehavior(HitTestMode.None)
  }

  private clearBranchContext(): void {
    if (this.branchTimer !== -1) clearInterval(this.branchTimer);
    this.branchTimer = -1; this.detachBranch?.(); this.detachBranch = undefined;
    this.branchHandle = undefined; this.branchKey = ''; this.gitBranch = '';
  }

  private syncBranchContext(): void {
    if (!this.branchForeground || !this.paneVisible || !this.host || this.host.removed || this.task.hostId !== this.host.id) {
      this.clearBranchContext(); return;
    }
    const key = RemoteWorkspaceRuntime.hostKey(this.host) + '\0' + workspaceKey(this.task.hostId, this.task.directory);
    if (key !== this.branchKey) {
      this.clearBranchContext();
      try {
        const handle = RemoteWorkspaceRuntime.open(this.getUIContext().getHostContext() as common.UIAbilityContext,
          this.host, workspaceKey(this.task.hostId, this.task.directory), this.task.directory);
        this.branchHandle = handle; this.branchKey = key;
        this.detachBranch = handle.controller.subscribe((view: WorkspaceView) => {
          if (this.branchKey === key) this.gitBranch = view.branch;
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
    if (phase !== 'ready' && (!this.agentConnected || !this.host.credentialId || !['idle', 'closed', 'error'].includes(phase))) return;
    handle.controller.refreshBranch();
  }

  @Builder private composerContext() {
    Scroll() {
      Row({ space: 12 }) {
        Row({ space: 5 }) {
          WorkbenchIcon({ name: 'server', iconSize: 14 })
          Text(this.host.name).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
        }.id('composer-machine').accessibilityText('机器：' + this.host.name + '，' + this.machineAddress())
        Row({ space: 5 }) {
          WorkbenchIcon({ name: 'folder', iconSize: 14 })
          Text(this.task.directory).fontSize(12).fontColor($r('app.color.text_secondary'))
            .maxLines(1).copyOption(CopyOptions.InApp)
        }.id('composer-directory').accessibilityText('工作目录：' + this.task.directory)
        if (this.gitBranch) {
          Row({ space: 5 }) {
            WorkbenchIcon({ name: 'git', iconSize: 14 })
            Text(this.gitBranch).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
          }.id('composer-branch').accessibilityText('Git 分支：' + this.gitBranch)
        }
      }.padding({ left: 6, right: 6 }).height(24).alignItems(VerticalAlign.Center)
    }.id('composer-context').width('100%').height(24).align(Alignment.Start)
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
  }


  private attachmentLabel(file: TaskAttachment): string {
    if (file.target !== attachmentTarget(this.host, this.task.directory)) return '机器变更 · 重传';
    if (file.status === 'error') return '失败 · 重试';
    if (file.status === 'ready') return attachmentSize(file.size);
    return file.size > 0 ? '上传 ' + Math.min(99, Math.floor(file.transferred * 100 / file.size)) + '%' : '上传中…';
  }

  @Builder private composerAttachments() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.task.attachments ?? [], (file: TaskAttachment) => {
          Row({ space: 0 }) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 6 }) {
                WorkbenchIcon({ name: file.status === 'ready' ? 'file' : file.status === 'error' ? 'refresh' : 'upload', iconSize: 15 })
                Text(file.name).fontSize(12).fontColor($r('app.color.text_primary')).constraintSize({ maxWidth: 120 })
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(this.attachmentLabel(file)).fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1)
              }.padding({ left: 8, right: 2 })
            }.id('composer-attachment-' + file.id).height(44).padding(0).backgroundColor(Color.Transparent)
              .accessibilityText(file.name + '，' + (file.error || this.attachmentLabel(file)))
              .onClick(() => { if (file.status === 'error' || file.target !== attachmentTarget(this.host, this.task.directory)) this.onRetryAttachment(file.id); })
            Button({ type: ButtonType.Normal }) {
              WorkbenchIcon({ name: 'close', iconSize: 13 })
            }.id('composer-remove-attachment-' + file.id).width(44).height(44).padding(0)
              .backgroundColor(Color.Transparent).accessibilityText('移除附件 ' + file.name)
              .onClick(() => this.onRemoveAttachment(file.id))
          }.height(44).borderRadius(10).backgroundColor($r('app.color.raised_background'))
        }, (file: TaskAttachment) => file.id + ":" + file.status + ":" + file.transferred + ":" + file.target + ":" + file.error)
      }.padding({ left: 6, right: 6 })
    }.id('composer-attachments').height(44).width('100%').margin({ top: 4 })
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
  }

  @Builder
  private composer() {
    Column({ space: 0 }) {
      this.composerContext()
      Column({ space: 0 }) {
        if ((this.task.attachments?.length ?? 0) > 0) this.composerAttachments()
        ForEach([this.task.id], (taskId: string) => {
          ComposerTextArea({ taskId, value: this.task.draft, placeholder: this.placeholder(),
            onDraft: (id: string, value: string) => this.onDraft(value, id),
            onComposing: (id: string, composing: boolean) => { if (id === this.task.id) this.composerComposing = composing; } })
        }, (taskId: string) => taskId)
        Row({ space: 0 }) {
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'plus', iconSize: 23, color: $r('app.color.text_primary') })
          }.id('composer-add-attachment').width(44).height(44).padding(0).borderRadius(22)
            .backgroundColor(Color.Transparent).enabled(!this.attachmentsBusy && !this.host.removed)
            .accessibilityText('添加并上传文件')
            .onClick(() => { ChatTextSelection.dismiss(); this.modelPickerOpen = false; this.onAddAttachments(); })
          Row() {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 4 }) {
                Text(modelDisplayName(this.activeModelName()) || '选择模型').fontSize(12).fontColor($r('app.color.text_secondary'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                if (this.historyWidth >= 420 && this.thinkingOptions().length > 1 && this.activeThinkingLevel() !== 'off') {
                  Text('思考·' + agentThinkingLabel(this.activeThinkingLevel())).fontSize(11).fontColor($r('app.color.text_muted')).maxLines(1)
                }
                WorkbenchIcon({ name: 'chevron-down', iconSize: 12, color: $r('app.color.text_muted') })
              }.width('100%').height(44).padding({ left: 6, right: 2 })
            }.id('composer-account').height(44).width(this.modelPillWidth()).padding(0).backgroundColor(Color.Transparent)
              .borderRadius(10)
              .accessibilityText('选择模型：' + (this.activeAccountName() ? this.activeAccountName() + '，' + this.composerModelLabel() : '尚未配置'))
              .onClick(() => { ChatTextSelection.dismiss(); this.modelPickerOpen = !this.modelPickerOpen; })
              .onDisAppear(() => { this.modelPickerOpen = false; })
              .bindPopup(this.modelPickerOpen, { builder: this.modelPicker, placement: Placement.Top,
                width: this.modelPickerWidth(), popupColor: Color.Transparent, enableArrow: false,
                radius: 20, targetSpace: 8, autoCancel: true, focusable: true,
                onStateChange: (event) => { if (!event.isVisible) this.modelPickerOpen = false; } })
          }.layoutWeight(1).justifyContent(FlexAlign.End)
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'mic', iconSize: 19, color: $r('app.color.text_secondary') })
          }
          .id('composer-voice')
          .width(44)
          .height(44)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .borderRadius(8)
          .accessibilityText('语音输入')
          .onClick((): void => this.onVoice())
          Button({ type: ButtonType.Normal }) {
            Stack() {
              if (this.running()) {
                Rect().width(11).height(11).radius(2).fill($r('app.color.app_background'))
              } else {
                WorkbenchIcon({ name: 'send', iconSize: 19, color: this.canSend() ? $r('app.color.app_background') : $r('app.color.text_muted') })
              }
            }.width(32).height(32).borderRadius(16)
              .backgroundColor(this.running() || this.canSend() ? $r('app.color.text_primary') : $r('app.color.raised_background'))
          }.id(this.running() ? 'agent-stop' : 'agent-send').width(44).height(44).padding(0).borderRadius(22)
            .backgroundColor(Color.Transparent)
            .enabled(this.running() ? this.agentConnected && !this.agentBusy : this.canSend())
            .accessibilityText(this.running() ? '停止当前远端任务' : '发送到远端 Agent')
            .onClick(() => { if (this.running()) this.onStop(); else this.send(); })
        }
        .width('100%')
        .padding({ left: 4, right: 0, bottom: 0 })
      }
      .width('100%')
      .id('composer-input-card')
      .borderRadius(16)
      .backgroundColor($r('app.color.panel_background'))
      .border({ width: 1, color: $r('app.color.divider_color') })
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: 0, bottom: 2 })
    .backgroundColor($r('app.color.app_background'))
  }

  build() {
    Column({ space: 0 }) {
      Stack({ alignContent: Alignment.TopStart }) {
      Row({ space: 0 }) {
        List({ scroller: this.messageScroller }) {
          LazyForEach(this.listData, (row: ConversationListRow) => {
            ListItem() {
              ConversationListItem({ row: row, onBeforeResize: () => this.beforeDisclosure(),
                onToggleProcess: () => this.toggleProcess(row.message), onContentChanged: () => this.contentDisclosureChanged() })
            }.id('conversation-row-' + row.id).width('100%')
              .onSizeChange((_old: SizeOptions, size: SizeOptions) => this.measureRow(this.task.id, row.id, Number(size.height)))
          }, (row: ConversationListRow) => row.id)
          ListItem() {
          Column() {
            if (this.executionHistory.length > 0 && !this.hasStructuredProcess()) this.executionRecords()
            if (this.agentConnected && this.running() && !this.displayedMessages.some((message: ChatMessageState) => message.kind === 'process' && message.running)) {
              Row({ space: 6 }) {
                LoadingProgress().width(16).height(16)
                Text(this.agentStatus).fontSize(12).fontColor($r('app.color.text_secondary'))
              }.height(28).width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ bottom: 4 })
          }.id('conversation-list-footer').width('100%')
            .onSizeChange(() => this.scheduleMeasurements())
        }
        .id('conversation-list').cachedCount(3).maintainVisibleContentPosition(true)
        .padding({ left: 8, right: this.showNavigator() ? 0 : 8, top: 6 })
        .height('100%')
        .layoutWeight(1)
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => this.viewportSizeChanged(size))
        .scrollBar(this.showNavigator() ? BarState.Off : BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .onWillScroll((_offset: number, _state: ScrollState, source: ScrollSource) => this.userWillScroll(source))
        .onScrollIndex((start: number, end: number) => this.visibleRowsChanged(start, end))
        .onDidScroll((): void => {
          if (this.userScrolling) this.rememberReadingAnchor();
          this.scheduleMeasurements();
        })
        .onScrollStop((): void => this.scrollStopped())
        if (this.showNavigator()) {
          ConversationNavigator({ anchors: this.anchors, activeIndex: this.activeAnchor,
            availableWidth: this.historyWidth, unseen: this.hasUnseenOutput && !this.followLatest,
            contextKey: this.task.id + ':' + this.historyWidth + ':' + this.projectsVisible + ':' + this.toolsVisible,
            onBegin: () => this.beginNavigation(), onCancel: () => this.cancelNavigation(),
            onJump: (id: string) => this.jumpToAnchor(id), onLatest: () => this.jumpToLatest() })
            // The tool shortcut occupies the top 48vp of this edge when closed.
            .padding({ top: this.toolsVisible ? 0 : 48 })
            .zIndex(2)
        }
      }.width('100%').height('100%').clip(false).alignItems(VerticalAlign.Top)
        .onAreaChange((_old: Area, area: Area) => {
          this.historyWidth = Number(area.width); this.historyHeight = Number(area.height);
          this.scheduleMeasurements();
        })
      if (this.emptyConversation()) {
        Column() { this.welcome() }.width('100%').height('100%')
          .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center).hitTestBehavior(HitTestMode.None)
      }
      this.edgeNavigation()
      }.width('100%').layoutWeight(1)
      if (this.hasUnseenOutput && !this.followLatest && !this.showNavigator()) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '回到最新', icon: 'chevron-down', textSize: 12 })
        }.id('agent-latest').height(44).fontSize(12).borderRadius(8)
          .backgroundColor($r('app.color.panel_background')).fontColor($r('app.color.text_primary')).onClick(() => this.jumpToLatest())
      }
      if (!this.agentConnected || this.agentError || !this.activeAccountName()) {
        Column() {
          AgentConnectionPane({ status: this.agentStatus, error: this.agentError, connected: this.agentConnected,
            busy: this.agentBusy, accountName: this.activeAccountName(), onConnect: () => this.onConnectAgent(), onAccounts: () => this.onAccounts() })
        }.width('100%').padding({ left: 8, right: 8, top: 4 })
      }
      this.composer();
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.app_background'))
  }
}
