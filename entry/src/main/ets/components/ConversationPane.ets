import { HostProfile } from '../model/HostProfile';
import { ChatMessage, TaskSession, ToolKind } from '../model/WorkbenchModels';
import { WorkbenchIcon } from './WorkbenchIcon';
import { ActionLabel } from './ActionLabel';
import { AgentApproval } from '../model/AgentProtocol';
import { AgentAccountInfo } from '../model/AgentAccount';
import { AgentConnectionPane } from './AgentConnectionPane';
import { ChatMessageState, updateChatMessages } from '../model/MarkdownPresentation';
import { ConversationMessage } from './ConversationMessage';
import { ConversationNavigator } from './ConversationNavigator';
import { ConversationAnchor, ConversationNavigationCache, conversationAnchors, activeConversationIndex } from '../model/ConversationNavigation';
import { ChatTextSelection, ChatTextSelectionOwner } from '../service/ChatTextSelection';

/** Remote Agent conversation. Layout changes never create or stop a remote run. */
@Component
export struct ConversationPane {
  @Prop
  @Watch('onTaskChanged')
  task: TaskSession;
  @Prop host: HostProfile;
  @Prop agentStatus: string = '未连接';
  @Prop agentError: string = '';
  @Prop agentConnected: boolean = false;
  @Prop agentBusy: boolean = false;
  @Prop accountName: string = '';
  @Prop accounts: AgentAccountInfo[] = [];
  @Prop selectedAccountId: string = '';
  @Prop projectsVisible: boolean = false;
  @Prop toolsVisible: boolean = false;
  @Prop @Watch('onAuxiliaryContentChanged') executionHistory: string[] = [];
  @Prop @Watch('onAuxiliaryContentChanged') approvals: AgentApproval[] = [];
  onConnectAgent: () => void = (): void => {};
  onAccounts: () => void = (): void => {};
  onSelectAccount: (id: string) => void = (_id: string): void => {};
  onStop: () => void = (): void => {};
  onApprove: (approvalId: string, decision: string) => void = (_approvalId: string, _decision: string): void => {};
  onDraft: (value: string) => void = (_value: string): void => {};
  onSend: () => void = (): void => {};
  onOpenTool: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  onVoice: () => void = (): void => {};
  onProjects: () => void = (): void => {};
  onToggleTools: () => void = (): void => {};

  private messageScroller: Scroller = new Scroller();
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  private visibleTaskId: string = '';
  private auxiliaryContent: string = '';
  private auxiliaryBaseline: boolean = false;
  private auxiliaryTimer: number = -1;
  private scrollTimer: number = -1;
  private scrollOffsets: Map<string, number> = new Map<string, number>();
  private followByTask: Map<string, boolean> = new Map<string, boolean>();
  @State private displayedMessages: ChatMessageState[] = [];
  @State private followLatest: boolean = true;
  @State private hasUnseenOutput: boolean = false;
  @State private executionExpanded: boolean = false;
  private restoringScroll: boolean = false;
  private userScrolling: boolean = false;
  private messagePositions: Map<string, number> = new Map<string, number>();
  private navigationCache: ConversationNavigationCache = new ConversationNavigationCache();
  private measureTimer: number = -1;
  private navigationActive: boolean = false;
  private navigationWasFollowing: boolean = false;
  private navigatorVisibleTasks: Set<string> = new Set<string>();
  private conversationTurns: number = 0;
  @State private navigatorLatched: boolean = false;
  @State private anchors: ConversationAnchor[] = [];
  @State private activeAnchor: number = 0;
  @State private historyWidth: number = 0;
  @State private historyHeight: number = 0;
  @State private contentHeight: number = 0;

  aboutToAppear(): void {
    this.onTaskChanged();
  }

  aboutToDisappear(): void {
    this.selections.dispose();
    this.cancelMeasurements();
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
    const contentChanged = switched || this.messagesChanged();
    if (contentChanged) this.displayedMessages = updateChatMessages(switched ? [] : this.displayedMessages, this.task.messages);
    if (switched) this.navigationCache.clear();
    if (contentChanged) {
      this.anchors = conversationAnchors(this.task.messages, this.navigationCache);
      this.conversationTurns = this.task.messages.filter((message: ChatMessage) => message.role === 'user').length;
    }
    if (switched) {
      this.cancelNavigation();
      this.rememberScrollOffset(); this.cancelScroll();
      this.cancelMeasurements();
      this.messagePositions.clear(); this.activeAnchor = 0; this.contentHeight = 0;
      this.userScrolling = false;
      this.executionExpanded = false;
      this.visibleTaskId = this.task.id;
      this.cancelAuxiliaryUpdate(); this.auxiliaryBaseline = false; this.onAuxiliaryContentChanged();
      this.navigatorLatched = this.navigatorVisibleTasks.has(this.task.id);
      this.followLatest = this.followByTask.get(this.task.id) ?? true;
      this.hasUnseenOutput = false;
      this.scheduleScroll(this.followLatest ? undefined : this.scrollOffsets.get(this.task.id));
    } else if (contentChanged) {
      this.onAgentContentChanged();
    }
    if (this.conversationTurns < 20) {
      this.navigatorLatched = false; this.navigatorVisibleTasks.delete(this.task.id);
    }
  }

  private messagesChanged(): boolean {
    if (this.displayedMessages.length !== this.task.messages.length) return true;
    return this.task.messages.some((message: ChatMessage, index: number) => {
      const displayed = this.displayedMessages[index];
      return displayed.id !== message.id || displayed.role !== message.role ||
        displayed.text !== message.text || displayed.time !== message.time;
    });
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
      const content = JSON.stringify([this.executionHistory, this.approvals]);
      const changed = this.auxiliaryBaseline && this.auxiliaryContent !== content;
      this.auxiliaryContent = content; this.auxiliaryBaseline = true;
      if (changed) this.onAgentContentChanged();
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

  private scheduleScroll(savedOffset?: number): void {
    // Throttle, rather than debounce: a fast token stream must not postpone scrolling indefinitely.
    if (this.scrollTimer !== -1) return;
    const taskId = this.visibleTaskId;
    this.scrollTimer = setTimeout((): void => {
      this.scrollTimer = -1;
      if (taskId !== this.visibleTaskId) return;
      this.restoringScroll = true;
      if (savedOffset !== undefined) this.messageScroller.scrollTo({ xOffset: 0, yOffset: savedOffset });
      else if (this.followLatest && !this.messageScroller.isAtEnd()) this.messageScroller.scrollEdge(Edge.Bottom);
      this.restoringScroll = false;
      this.updateActiveAnchor();
      this.rememberScrollOffset();
    }, 40);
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
    }
    this.rememberScrollOffset();
  }

  private jumpToLatest(): void {
    ChatTextSelection.dismiss();
    this.navigationActive = false; this.userScrolling = false; this.cancelScroll();
    this.followLatest = true; this.hasUnseenOutput = false;
    this.followByTask.set(this.task.id, true); this.scheduleScroll();
  }

  private rememberScrollOffset(): void {
    if (this.visibleTaskId.length > 0 && !this.restoringScroll) {
      this.scrollOffsets.set(this.visibleTaskId, this.messageScroller.currentOffset().yOffset);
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

  private measureMessage(taskId: string, messageId: string, top: number): void {
    if (taskId !== this.visibleTaskId || !Number.isFinite(top)) return;
    this.messagePositions.set(messageId, Math.max(0, top));
    this.scheduleMeasurements();
  }

  private scheduleMeasurements(): void {
    // Content and viewport measure separately; decide visibility after the layout batch.
    if (this.measureTimer !== -1) return;
    const measuredTask = this.visibleTaskId;
    this.measureTimer = setTimeout((): void => {
      this.measureTimer = -1;
      if (measuredTask === this.visibleTaskId) {
        this.updateNavigatorVisibility(); this.updateActiveAnchor();
      }
    }, 16);
  }

  private cancelMeasurements(): void {
    if (this.measureTimer !== -1) clearTimeout(this.measureTimer);
    this.measureTimer = -1;
  }

  private updateActiveAnchor(): void {
    const active = activeConversationIndex(this.anchors, this.messagePositions,
      this.messageScroller.currentOffset().yOffset + 12);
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
    const top = anchor ? this.messagePositions.get(anchor.messageId) : undefined;
    if (top === undefined) { this.cancelNavigation(); return; }
    ChatTextSelection.dismiss(); this.cancelScroll();
    this.navigationActive = false; this.userScrolling = false; this.followLatest = false;
    this.restoringScroll = true;
    this.messageScroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, top - 6), animation: false });
    this.restoringScroll = false;
    this.updateActiveAnchor(); this.rememberScrollOffset();
  }

  private running(): boolean { return this.task.status === 'running' || this.task.status === 'waiting' || this.approvals.length > 0; }
  private activeAccountName(): string {
    return this.accounts.find((account: AgentAccountInfo) => account.id === this.selectedAccountId)?.name || this.accountName;
  }
  private canSend(): boolean {
    return this.agentConnected && !this.agentBusy && !this.running() && this.activeAccountName().length > 0 && this.task.draft.trim().length > 0;
  }
  private send(): void { if (this.canSend()) { this.jumpToLatest(); this.onSend(); } }
  private placeholder(): string {
    if (this.approvals.length > 0) return '先确认上面的操作，也可以提前写好下一条…';
    if (this.running()) return '任务正在执行，可以提前写好下一条…';
    return '描述你想在这个项目中完成的任务…';
  }

  @Builder private manageAccountsLabel() {
    ActionLabel({ label: '管理模型账号', icon: 'settings', textSize: 16, iconSize: 18 }).height(44)
  }

  @Builder private accountMenu() {
    Menu() {
      ForEach(this.accounts, (account: AgentAccountInfo) => {
        MenuItem({ content: account.name + ' · ' + account.model })
          .id('agent-select-account-' + account.id).enabled(!this.running() && !this.agentBusy)
          .onClick(() => this.onSelectAccount(account.id))
      }, (account: AgentAccountInfo) => account.id)
      MenuItem(this.manageAccountsLabel).id('agent-manage-accounts').accessibilityText('管理模型账号').onClick(this.onAccounts)
    }
  }

  @Builder private approval(approval: AgentApproval) {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: 'shield', iconSize: 18, color: $r('app.color.warning_color') })
        Text('需要你确认 · ' + approval.toolName).fontSize(13).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
      }.width('100%')
      Scroll() {
        Text(JSON.stringify(approval.input, null, 2), { controller: this.selections.controller('approval-' + approval.approvalId) }).fontFamily('monospace').fontSize(12).lineHeight(18)
          .fontColor($r('app.color.text_primary')).width('100%').copyOption(CopyOptions.InApp)
          .onTextSelectionChange((start: number, end: number) => this.selections.changed('approval-' + approval.approvalId, start, end))
          .onDisAppear(() => this.selections.release('approval-' + approval.approvalId))
      }.width('100%').constraintSize({ maxHeight: 200 }).padding(8).borderRadius(8)
        .backgroundColor($r('app.color.app_background')).scrollBar(BarState.Auto)
      Row({ space: 8 }) {
        Button('拒绝', { type: ButtonType.Normal }).id('agent-deny-' + approval.approvalId).height(44).layoutWeight(1)
          .fontSize(13).borderRadius(8).backgroundColor($r('app.color.panel_background')).fontColor($r('app.color.text_primary'))
          .enabled(this.agentConnected && !this.agentBusy).onClick(() => this.onApprove(approval.approvalId, 'deny'))
        Button('允许本次', { type: ButtonType.Normal }).id('agent-allow-' + approval.approvalId).height(44).layoutWeight(1)
          .fontSize(13).borderRadius(8).backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
          .enabled(this.agentConnected && !this.agentBusy).onClick(() => this.onApprove(approval.approvalId, 'allow'))
      }.width('100%')
      if (!this.agentConnected) Text('重新连接后可确认，远端会保持等待。').fontSize(11).fontColor($r('app.color.text_muted'))
    }.id('agent-approval-' + approval.approvalId).width('100%').padding(8).borderRadius(10)
      .alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.raised_background'))
      .border({ width: 1, color: $r('app.color.divider_color') })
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

  @Builder
  private composer() {
    Column({ space: 0 }) {
      Column({ space: 0 }) {
        TextArea({
          text: this.task.draft,
          placeholder: this.placeholder()
        })
          .width('100%')
          .height(44)
          .maxLines(3)
          .padding({ left: 10, right: 10, top: 8, bottom: 4 })
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_muted'))
          .backgroundColor(Color.Transparent)
          .borderRadius(12)
          .enterKeyType(EnterKeyType.NEW_LINE)
          .onChange((value: string): void => this.onDraft(value))
          .id('session-draft-input').accessibilityText('Agent 任务输入框')
        Row({ space: 0 }) {
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'panel-left', iconSize: 19,
              color: this.projectsVisible ? $r('app.color.text_primary') : $r('app.color.text_secondary') })
          }.id('composer-projects').width(44).height(44).padding(0).borderRadius(8)
            .backgroundColor(this.projectsVisible ? $r('app.color.panel_background') : Color.Transparent)
            .accessibilityText(this.projectsVisible ? '收起项目列表' : '展开项目列表')
            .onClick((): void => this.onProjects())
          Button({ type: ButtonType.Normal }) {
            Row({ space: 4 }) {
              Text(this.activeAccountName() || '选择账号').fontSize(12).fontColor($r('app.color.text_secondary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              WorkbenchIcon({ name: 'chevron-down', iconSize: 12, color: $r('app.color.text_muted') })
            }.width('100%').justifyContent(FlexAlign.Start)
          }.id('composer-account').height(44).layoutWeight(1).padding({ left: 8, right: 6 }).backgroundColor(Color.Transparent)
            .accessibilityText('模型账号：' + (this.activeAccountName() || '尚未配置')).bindMenu(this.accountMenu)
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'terminal', iconSize: 19,
              color: this.toolsVisible ? $r('app.color.text_primary') : $r('app.color.text_secondary') })
          }.id('composer-tools').width(44).height(44).padding(0).borderRadius(8)
            .backgroundColor(this.toolsVisible ? $r('app.color.panel_background') : Color.Transparent)
            .accessibilityText(this.toolsVisible ? '收起工具区' : '显示工具区')
            .onClick((): void => this.onToggleTools())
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
          if (this.running()) {
            Button('停止', { type: ButtonType.Normal }).id('agent-stop').width(44).height(44).padding(0).fontSize(12).borderRadius(10)
              .backgroundColor($r('app.color.panel_background')).fontColor($r('app.color.text_primary'))
              .enabled(this.agentConnected && !this.agentBusy).accessibilityText('停止当前远端任务').onClick(this.onStop)
          } else {
            Button({ type: ButtonType.Normal }) {
              WorkbenchIcon({ name: 'send', iconSize: 20, color: this.canSend() ? $r('app.color.app_background') : $r('app.color.text_muted') })
            }.id('agent-send').width(44).height(44).padding(0).borderRadius(10)
              .backgroundColor(this.canSend() ? $r('app.color.text_primary') : $r('app.color.panel_background'))
              .enabled(this.canSend()).accessibilityText('发送到远端 Agent').onClick(() => this.send())
          }
        }
        .width('100%')
        .padding({ left: 2, right: 2, bottom: 2 })
      }
      .width('100%')
      .borderRadius(12)
      .backgroundColor($r('app.color.raised_background'))
      .border({ width: 1, color: $r('app.color.divider_color') })
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .backgroundColor($r('app.color.app_background'))
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 0 }) {
        if (this.showNavigator()) {
          ConversationNavigator({ anchors: this.anchors, activeIndex: this.activeAnchor,
            availableWidth: this.historyWidth, unseen: this.hasUnseenOutput && !this.followLatest,
            contextKey: this.task.id + ':' + this.historyWidth + ':' + this.projectsVisible + ':' + this.toolsVisible,
            onBegin: () => this.beginNavigation(), onCancel: () => this.cancelNavigation(),
            onJump: (id: string) => this.jumpToAnchor(id), onLatest: () => this.jumpToLatest() })
            .zIndex(2)
        }
        Scroll(this.messageScroller) {
          Column({ space: 6 }) {
            ForEach(this.displayedMessages, (message: ChatMessageState) => {
              Column() {
                ConversationMessage({ message: message })
              }.id('conversation-message-' + message.id).width('100%')
                .onAreaChange((_old: Area, area: Area) => this.measureMessage(this.task.id, message.id, Number(area.position.y)))
            }, (message: ChatMessageState) => this.task.id + ":" + message.id)
            if (this.executionHistory.length > 0) this.executionRecords()
            ForEach(this.approvals, (approval: AgentApproval) => {
              this.approval(approval)
            }, (approval: AgentApproval) => approval.approvalId)
            if (this.agentConnected && this.running() && this.approvals.length === 0) {
              Row({ space: 6 }) {
                LoadingProgress().width(16).height(16)
                Text(this.agentStatus).fontSize(12).fontColor($r('app.color.text_secondary'))
              }.height(28).width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: this.showNavigator() ? 0 : 8, right: 8, top: 6, bottom: 4 })
          .onAreaChange((oldArea: Area, newArea: Area) => {
            this.contentHeight = Number(newArea.height);
            this.scheduleMeasurements();
            if (Number(oldArea.height) !== this.contentHeight && this.followLatest) this.scheduleScroll();
          })
        }
        .height('100%')
        .layoutWeight(1)
        .align(Alignment.TopStart)
        .scrollBar(this.showNavigator() ? BarState.Off : BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .onWillScroll((_xOffset: number, _yOffset: number, _state: ScrollState, source: ScrollSource) => this.userWillScroll(source))
        .onDidScroll((): void => this.updateActiveAnchor())
        .onScrollStop((): void => this.scrollStopped())
      }.width('100%').layoutWeight(1).clip(false).alignItems(VerticalAlign.Top)
        .onAreaChange((_old: Area, area: Area) => {
          this.historyWidth = Number(area.width); this.historyHeight = Number(area.height);
          this.scheduleMeasurements();
        })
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
