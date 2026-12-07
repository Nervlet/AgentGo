import { WindowHeader } from '../../../shared/components/WindowHeader';
import { WindowChrome, emptyWindowChrome } from '../../../shared/model/WindowChrome';
import { toolSessionLabel } from '../../../core/workspace/WorkbenchModels';
import { localized } from '../../../shared/i18n/Localization';
import { PortForwardingPane } from '../../workspace/components/PortForwardingPane';
import { ApplicationWorkspace } from '../../../core/application/ApplicationWorkspace';
import { PortForwardPanelState } from '../../workspace/model/PortForwardPanelState';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { WorkspacePane } from '../../workspace/components/WorkspacePane';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { TerminalPane } from '../../terminal/components/TerminalPane';
import { TerminalActionsMenu } from '../../terminal/components/TerminalActionsMenu';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectWorkspace, TaskSession, ToolKind, ToolSession, ToolRailEntry, toolRailEntries, workbenchToolIcon,
  TERMINAL_GROUP_ID, rememberedTerminalId, activeWorkspaceTool, isGlobalTask } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchLayoutAction, fullscreenToolInsets, fullscreenTerminalInsets, FULLSCREEN_TOOL_ACTION_HEIGHT } from '../../../app/navigation/WorkbenchLayout';
import { TerminalRuntime } from '../../../core/workspace/TerminalRuntime';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { AgentTurnChanges } from '../../../core/agent/AgentProtocol';
import { workspaceArkWebAvailable } from '../../../core/browser/LocalBrowserRuntime';
import { LocalBrowserPane } from './LocalBrowserPane';
import { SessionBrowserTab } from '../../../core/browser/SessionBrowserTabs';
import { SideChatPane } from '../../chat/components/SideChatPane';
import { SideChatView, emptySideChat } from '../../chat/model/SideChat';

// Layout and tabs only. TerminalRuntime owns connections independently of views.
@Component
export struct ToolWorkspacePane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('workbenchWindowChrome') private windowChrome: WindowChrome = emptyWindowChrome();
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @StorageProp('appAccentBackground') private accentBackground: string = '#EAF0FF';
  @Prop @Watch('onWorkspaceChanged') workspace: ProjectWorkspace;
  @Prop task: TaskSession;
  onReadChanges: (taskId: string, turnId?: string, path?: string) => Promise<AgentTurnChanges> = async () => { throw new Error(this.localized($r('app.string.workspace_connect_to_a_session_first'))); };
  @Prop credentials: CredentialInfo[] = [];
  @ObjectLink portForwardDrafts: PortForwardPanelState;
  workspaceActions?: ApplicationWorkspace;
  @Prop host: HostProfile | undefined = undefined;
  @Prop paneVisible: boolean = true;
  @Prop @Watch('onWorkspaceChanged') browserSelected: boolean = false;
  @Prop browserPaneVisible: boolean = false;
  @Prop browserTabs: SessionBrowserTab[] = [];
  @Prop sideChatView: SideChatView = emptySideChat();
  @Prop sideChatUnavailable: string = '';
  @Prop terminalFocusTarget: string = '';
  @Prop terminalFocusRequest: number = 0;
  onTerminalFocusHandled: (id: string, request: number) => void = (_id: string, _request: number): void => {};
  @Prop @Watch('onRailVisibilityChanged') railHidden: boolean = false;
  @Prop @Watch('onFullscreenChanged') fullscreen: boolean = false;
  @Prop chatHidden: boolean = false;
  @StorageProp('workbenchCutoutTop') private cutoutTop: number = 0;
  @StorageProp('workbenchCutoutRight') private cutoutRight: number = 0;
  @StorageProp('workbenchCutoutBottom') private cutoutBottom: number = 0;
  @StorageProp('workbenchCutoutLeft') private cutoutLeft: number = 0;
  onLayoutAction: (action: WorkbenchLayoutAction) => void = (_action: WorkbenchLayoutAction): void => {};
  onSelect: (id: string) => void = (_id: string): void => {};
  onAdd: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  onClose: (id: string) => void = (_id: string): void => {};
  onReturnChat: () => void = (): void => {};
  onSideChatDraft: (taskId: string, text: string) => void = (_taskId: string, _text: string): void => {};
  onSideChatSend: (taskId: string) => void = (_taskId: string): void => {};
  onSideChatStop: (taskId: string) => void = (_taskId: string): void => {};
  onMaximize: () => void = (): void => {};
  onManageWorkspaceCredentials: () => void = (): void => {};
  onManageCredentials: (sessionId: string, generation: number) => void = (_sessionId: string, _generation: number): void => {};
  @State private activeTerminalPhase: string = 'idle';
  @State private activeTerminalStateId: string = '';
  @State private pendingCloseId: string = '';
  @State private pendingCloseLabel: string = '';
  @State private pendingCloseChanged: boolean = false;
  @State private paneWidth: number = 360;
  private pendingCloseGeneration: number = -1;

  private terminalTabsScroller: Scroller = new Scroller();
  private lastTerminalTabSelection: string = '';
  private toolTabsScroller: Scroller = new Scroller();
  private lastVisibleTabId: string = '';

  aboutToAppear(): void {
    this.onWorkspaceChanged();
  }

  private onRailVisibilityChanged(): void {
    if (this.toolRailVisible()) {
      this.lastVisibleTabId = '';
      this.onWorkspaceChanged();
    }
  }

  private onFullscreenChanged(): void {
    if (this.fullscreen) return;
    // AUTO reveals only an offscreen selection; it preserves a still-visible scroll position.
    this.lastVisibleTabId = '';
    this.onWorkspaceChanged();
    this.revealActiveTerminal();
  }

  private onWorkspaceChanged(): void {
    if (this.activeKind() === 'terminal') {
      this.activeTerminalStateId = rememberedTerminalId(this.workspace);
      this.activeTerminalPhase = TerminalRuntime.manager().state(this.activeTerminalStateId).phase;
    }
    if (this.pendingCloseId && !this.workspace.tabs.some((tab: ToolSession) => tab.id === this.pendingCloseId)) this.pendingCloseId = '';
    if (this.lastTerminalTabSelection !== this.workspace.activeTabId) {
      this.lastTerminalTabSelection = this.workspace.activeTabId;
      this.revealActiveTerminal();
    }
    const railSelection = this.browserSelected ? 'browser' : this.workspace.activeTabId;
    if (this.toolRailVisible() && this.lastVisibleTabId !== railSelection) {
      this.lastVisibleTabId = railSelection;
      setTimeout((): void => {
        if (this.toolRailVisible()) {
          const index = this.railEntries().findIndex((entry: ToolRailEntry) => this.railEntrySelected(entry));
          if (index >= 0) this.toolTabsScroller.scrollToIndex(index, false, ScrollAlign.AUTO);
        }
      }, 40);
    }
  }

  private browserAvailable(): boolean { return workspaceArkWebAvailable(isGlobalTask(this.task), this.host); }

  private activeTool(): ToolSession | undefined {
    const active = activeWorkspaceTool(this.workspace);
    if (active?.kind !== 'browser' && (this.host || active?.kind === 'tree' || active?.kind === 'side-chat')) return active;
    return this.workspace.tabs.find((tab: ToolSession) => tab.kind === 'tree');
  }

  private activeKind(): ToolKind {
    if (this.browserSelected && this.browserAvailable()) return 'browser';
    return this.activeTool()?.kind ?? (this.host ? 'terminal' : 'tree');
  }

  private browserTabVisible(tab: SessionBrowserTab): boolean {
    return this.browserPaneVisible && this.task.id === tab.taskId && (this.host?.id ?? '') === tab.hostId;
  }

  private sideChatVisible(): boolean { return this.paneVisible && this.activeKind() === 'side-chat'; }

  private fileToolVisible(): boolean { return !['terminal', 'ports', 'browser', 'side-chat'].includes(this.activeKind()); }

  private sessionLabel(tab: ToolSession): string {
    this.appLanguageRevision;
    return toolSessionLabel(tab);
  }

  private terminalSessions(): ToolSession[] {
    return this.host ? this.workspace.tabs.filter((tab: ToolSession) => tab.kind === 'terminal') : [];
  }

  private revealActiveTerminal(): void {
    if (this.fullscreen || this.activeKind() !== 'terminal') return;
    setTimeout((): void => {
      if (this.fullscreen || this.activeKind() !== 'terminal') return;
      const index = this.terminalSessions().findIndex((tab: ToolSession) => tab.id === this.workspace.activeTabId);
      if (index >= 0) this.terminalTabsScroller.scrollToIndex(index, false, ScrollAlign.AUTO);
    }, 40);
  }

  private railEntries(): ToolRailEntry[] {
    this.appLanguageRevision;
    return toolRailEntries(this.browserAvailable(), !!this.host);
  }
  private toolRailVisible(): boolean { return !this.windowChrome.enabled && !this.fullscreen && !this.railHidden; }
  private headerActionsWidth(): number {
    if (this.windowChrome.enabled) return M.touchSize * 2 + M.spaceXs * 3;
    if (this.fullscreen) return M.touchSize + M.spaceSm + M.spaceXs;
    return this.railHidden ? (M.touchSize + M.spaceXs) * 2 : 0;
  }

  private toolLabel(entry: ToolRailEntry): string {
    if (entry.kind === 'tree') return this.localized($r('app.string.workspace_files_2'));
    if (entry.kind === 'git') return 'Git';
    return entry.label;
  }

  private toolTabWidth(): number { return this.paneWidth >= 440 ? 72 : 44; }

  private railEntrySelected(entry: ToolRailEntry): boolean {
    return entry.kind === this.activeKind();
  }

  private openRailEntry(entry: ToolRailEntry): void {
    if (entry.kind === 'terminal') this.onSelect(TERMINAL_GROUP_ID);
    else this.onAdd(entry.kind);
  }

  private requestCloseTerminal(id: string): void {
    const tab = this.workspace.tabs.find((item: ToolSession) => item.id === id && item.kind === 'terminal');
    if (!tab) return;
    const state = TerminalRuntime.manager().state(id);
    if (state.phase !== 'ready') { this.onClose(id); return; }
    this.pendingCloseId = id; this.pendingCloseLabel = this.sessionLabel(tab); this.pendingCloseGeneration = state.generation; this.pendingCloseChanged = false;
  }

  private confirmCloseTerminal(): void {
    const id = this.pendingCloseId;
    if (!id) return;
    const tab = this.workspace.tabs.find((item: ToolSession) => item.id === id && item.kind === 'terminal');
    if (!tab) { this.pendingCloseId = ''; return; }
    const state = TerminalRuntime.manager().state(id);
    // A reconnect while this confirmation was open requires a fresh decision.
    if (state.phase === 'ready' && state.generation !== this.pendingCloseGeneration) {
      this.pendingCloseGeneration = state.generation; this.pendingCloseChanged = true; return;
    }
    this.pendingCloseId = ''; this.onClose(id);
  }

  private terminalStatusLabel(): string {
    if (this.host?.removed) return this.localized($r('app.string.workspace_connection_removed'));
    if (this.activeTerminalPhase === 'ready') return this.localized($r('app.string.workspace_connected_2'));
    if (this.activeTerminalPhase === 'connecting') return this.localized($r('app.string.workspace_connecting_2'));
    if (this.activeTerminalPhase === 'auth' || this.activeTerminalPhase === 'verify') return this.localized($r('app.string.workspace_awaiting_authentication'));
    if (this.activeTerminalPhase === 'error') return this.localized($r('app.string.workspace_connection_failed'));
    return this.localized($r('app.string.workspace_not_connected_2'));
  }

  @Builder
  private closeConfirmation() {
    Column({ space: M.spaceXs }) {
      Text(this.localized($r('app.string.workspace_close_terminal_question'), this.pendingCloseLabel)).fontSize(M.typeBody).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      Text(this.pendingCloseChanged ? this.localized($r('app.string.workspace_the_terminal_just_reconnected_confirm_again_to_disconnect')) : this.localized($r('app.string.workspace_the_ssh_connection_will_close_commands_running_remotely'))).fontSize(M.typeCaption)
        .lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End }) {
        FormAction({ actionId: 'terminal-close-cancel', label: this.localized($r('app.string.workspace_keep_terminal')),
          onAction: (): void => { this.pendingCloseId = ''; } }).margin({ left: M.spaceSm, top: M.spaceXs })
        FormAction({ actionId: 'terminal-close-confirm', label: this.localized($r('app.string.workspace_disconnect_and_close')), destructive: true,
          onAction: (): void => { this.confirmCloseTerminal(); } }).margin({ left: M.spaceSm, top: M.spaceXs })
      }.width('100%')
    }.id('terminal-close-confirmation').width('100%').padding(M.spaceMd)
      .backgroundColor($r('app.color.raised_background'))
  }

  @Builder
  private terminalMenu(tab: ToolSession) {
    TerminalActionsMenu(tab.id, this.host?.name ?? '', this.workspace.directory, this.host)
  }

  @Builder
  private terminalTab(tab: ToolSession) {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 4 }) {
          if (tab.id === this.activeTerminalStateId && tab.id === this.workspace.activeTabId) {
            Circle().width(6).height(6).flexShrink(0)
              .fill(!this.host?.removed && this.activeTerminalPhase === 'ready' ? $r('app.color.success_color') : $r('app.color.text_muted'))
          }
          Text(this.sessionLabel(tab)).fontSize(M.typeCaption).layoutWeight(1)
            .fontColor(tab.id === this.workspace.activeTabId ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
      }.id('terminal-tab-' + tab.id).height(44).layoutWeight(1).padding({ left: 4, right: 4 }).borderRadius(0)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tab.id === this.workspace.activeTabId ? this.localized($r('app.string.workspace_selected_terminal_label'), this.sessionLabel(tab), this.terminalStatusLabel()) : this.localized($r('app.string.workspace_inactive_terminal_label'), this.sessionLabel(tab)))
        .onClick((): void => this.onSelect(tab.id))
        .bindContextMenu(this.terminalMenu(tab), ResponseType.LongPress)
      if (tab.id === this.workspace.activeTabId) {
        IconButton({ icon: 'close', label: this.localized($r('app.string.workspace_close_tab'), this.sessionLabel(tab)),
          buttonId: 'terminal-close-' + tab.id, iconSize: M.iconInline, onAction: (): void => this.requestCloseTerminal(tab.id) })
      }
    }.width(104).height(44)
      .backgroundColor(tab.id === this.workspace.activeTabId ? $r('app.color.selected_background') : Color.Transparent)
      .border({ width: { bottom: 2 }, color: tab.id === this.workspace.activeTabId ? $r('app.color.text_secondary') : Color.Transparent })
  }

  @Builder
  private terminalTabs() {
    List({ space: 0, scroller: this.terminalTabsScroller }) {
      ForEach(this.terminalSessions(), (tab: ToolSession) => {
        ListItem() { this.terminalTab(tab) }.width(104).height(44)
      }, (tab: ToolSession) => tab.id)
    }.id('terminal-session-tabs').listDirection(Axis.Horizontal).height(44).layoutWeight(1)
      .scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      .onAreaChange((): void => this.revealActiveTerminal())
  }

  @Builder
  private returnToChatButton() {
    IconButton({ icon: this.chatHidden ? 'chat' : 'minus', label: this.localized($r('app.string.workspace_collapse_tools_and_return_to_conversation')),
      buttonId: 'workspace-collapse', onAction: (): void => this.onReturnChat() })
  }

  @Builder
  private restoreTabsButton() {
    IconButton({ icon: 'chevron-down', label: this.localized($r('app.string.workspace_expand_tool_tab_bar')),
      buttonId: 'workspace-show-tool-tabs', onAction: (): void => this.onLayoutAction('rail') })
  }

  @Builder
  private exitFullscreenButton() {
    WindowHeader({ contentAlign: FlexAlign.End }) {
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'collapse', iconSize: M.iconAction,
          color: this.activeKind() === 'terminal' ? $r('app.color.terminal_foreground') : $r('app.color.text_secondary') })
      }.id('workspace-exit-fullscreen').width(M.touchSize).height(M.touchSize).padding(0).borderRadius(M.controlRadius)
        .margin({ top: this.activeKind() === 'terminal' ? M.spaceSm : 2, right: M.spaceSm })
        .backgroundColor(this.activeKind() === 'terminal' ? $r('app.color.terminal_control_background') : $r('app.color.panel_background'))
        .accessibilityText($r('app.string.workspace_exit_full_screen'))
        .onClick((): void => this.onMaximize())
    }
  }

  @Builder
  private desktopToolActions() {
    Row({ space: M.spaceXs }) {
      IconButton({ icon: this.fullscreen ? 'collapse' : 'expand',
        label: this.localized(this.fullscreen ? $r('app.string.workspace_exit_full_screen') :
          $r('app.string.workspace_show_current_tool_full_screen')),
        buttonId: this.fullscreen ? 'workspace-exit-fullscreen' : 'workspace-toggle-split',
        subtleHover: true, onAction: this.onMaximize })
      IconButton({ icon: 'close', label: this.localized($r('app.string.workspace_collapse_tools_and_return_to_conversation')),
        buttonId: 'workspace-collapse', subtleHover: true, onAction: this.onReturnChat })
    }.margin(M.spaceXs)
  }

  @Builder
  private terminalSessionBar() {
    WindowHeader({ separatorWidth: 1 }) {
      Row() {
        if (!this.windowChrome.enabled && this.railHidden) this.restoreTabsButton()
        this.terminalTabs()
        IconButton({ icon: 'plus', label: this.localized($r('app.string.workspace_new_terminal')), buttonId: 'terminal-add-session',
          available: !this.host?.removed, onAction: (): void => this.onAdd('terminal') })
        if (this.windowChrome.enabled) this.desktopToolActions()
        if (!this.windowChrome.enabled && this.railHidden) this.returnToChatButton()
      }.id('terminal-session-bar').width('100%').height(44)
    }
  }

  @Builder
  private terminalContent() {
    if (this.terminalSessions().length === 0) {
      Column({ space: M.spaceMd }) {
        WorkbenchIcon({ name: 'terminal', iconSize: M.spaceXl, color: $r('app.color.text_muted') })
        Text(this.host?.removed ? this.localized($r('app.string.workspace_connection_removed')) : this.localized($r('app.string.workspace_no_terminals_open'))).fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
        if (!this.host?.removed) {
          FormAction({ actionId: 'terminal-create-first', label: this.localized($r('app.string.workspace_new_terminal')), icon: 'plus',
            onAction: (): void => this.onAdd('terminal') })
        }
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    } else {
      ForEach([rememberedTerminalId(this.workspace)], (id: string) => {
        TerminalPane({ sessionId: id, host: this.host, directory: this.workspace.directory,
          visibleInWorkspace: this.paneVisible && this.activeKind() === 'terminal',
          focusRequest: this.terminalFocusTarget === id ? this.terminalFocusRequest : 0,
          onFocusHandled: (request: number) => this.onTerminalFocusHandled(id, request),
          showStatusBar: false,
          onStateChanged: (sessionId: string, state: SshConnectionState) => {
            if (sessionId === this.workspace.activeTabId) { this.activeTerminalStateId = sessionId; this.activeTerminalPhase = state.phase; }
          },
          onManageCredentials: (sessionId: string, generation: number) => this.onManageCredentials(sessionId, generation) }).width('100%').height('100%')
      }, (id: string) => id)
    }
  }

  @Builder
  private toolTab(tab: ToolRailEntry) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 5 }) {
        WorkbenchIcon({ name: workbenchToolIcon(tab.kind), iconSize: 18,
          color: this.railEntrySelected(tab) ? this.accent : $r('app.color.text_secondary') })
        if (this.paneWidth >= 440) {
          Text(this.toolLabel(tab)).fontSize(M.typeCaption)
            .fontColor(this.railEntrySelected(tab) ? this.accent : $r('app.color.text_secondary'))
            .maxLines(1)
        }
      }.justifyContent(FlexAlign.Center)
    }.id('tool-rail-' + tab.id).width(this.toolTabWidth()).height(44).padding(0).borderRadius(0)
      .backgroundColor(this.railEntrySelected(tab) ? this.accentBackground : Color.Transparent)
      .border({ width: { bottom: 2 }, color: this.railEntrySelected(tab) ? this.accent : Color.Transparent })
      .accessibilityText(this.railEntrySelected(tab) ? this.localized($r('app.string.workspace_selected_label'), this.toolLabel(tab)) : this.toolLabel(tab))
      .onClick((): void => this.openRailEntry(tab))
  }

  @Builder
  private toolTabs() {
    WindowHeader({ separatorWidth: 1, fillColor: $r('app.color.panel_background') }) {
      Row() {
        List({ space: 0, scroller: this.toolTabsScroller }) {
          ForEach(this.railEntries(), (tab: ToolRailEntry) => {
            ListItem() { this.toolTab(tab) }.width(this.toolTabWidth()).height(44)
          }, (tab: ToolRailEntry) => tab.id)
        }.id('workspace-tool-tabs').listDirection(Axis.Horizontal).height(44).layoutWeight(1)
          .scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
        IconButton({ icon: 'chevron-up', label: this.localized($r('app.string.workspace_hide_tool_tab_bar')), buttonId: 'workspace-hide-tool-tabs',
          onAction: (): void => this.onLayoutAction('rail') })
        IconButton({ icon: 'expand', label: this.localized($r('app.string.workspace_show_current_tool_full_screen')), buttonId: 'workspace-toggle-split',
          onAction: (): void => this.onMaximize() })
        this.returnToChatButton()
      }.id('workspace-tool-header').width('100%').height(44)
    }
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true })
      // This paint sits outside the clipped tool content, so the terminal stays continuous through the bottom inset.
      if (this.activeKind() === 'terminal' && (this.activeTerminalPhase === 'ready' || this.host?.removed)) {
        SafeAreaPaint({ paintColor: $r('app.color.terminal_background') })
      }
      Column() {
        if (this.toolRailVisible()) this.toolTabs()
        if (this.activeKind() === 'terminal' && (!this.fullscreen || this.windowChrome.enabled)) this.terminalSessionBar()
        if ((!this.fullscreen || this.windowChrome.enabled) && this.pendingCloseId.length > 0) this.closeConfirmation()
        Stack({ alignContent: Alignment.TopEnd }) {
          // Keep the terminal mounted and fill the viewport; the fullscreen exit control floats above it.
          Column() { this.terminalContent() }.width('100%').height('100%')
            .visibility(this.activeKind() === 'terminal' ? Visibility.Visible : Visibility.Hidden)
          WorkspacePane({ workspaceId: this.workspace.id, directory: this.workspace.directory, host: this.host, taskId: this.task.id, onReadChanges: this.onReadChanges,
            kind: this.fileToolVisible() ? this.activeKind() : 'tree', visible: this.paneVisible && this.fileToolVisible(),
            topReserved: this.headerActionsWidth(),
            onManageCredentials: this.onManageWorkspaceCredentials })
            .width('100%').height('100%').visibility(this.fileToolVisible() ? Visibility.Visible : Visibility.Hidden)
          if (this.workspace.tabs.some((tab: ToolSession): boolean => tab.kind === 'side-chat')) {
            ForEach([this.task.id], (taskId: string): void => {
              SideChatPane({ view: this.sideChatView.taskId === taskId ? this.sideChatView : emptySideChat(taskId),
                visible: this.sideChatVisible(), available: !this.sideChatUnavailable, unavailable: this.sideChatUnavailable,
                onDraft: (text: string): void => this.onSideChatDraft(taskId, text),
                onSend: (): void => this.onSideChatSend(taskId), onStop: (): void => this.onSideChatStop(taskId) })
                .padding({ top: this.headerActionsWidth() > 0 ? M.touchSize + M.spaceXs : 0 })
                .width('100%').height('100%')
                .visibility(this.sideChatVisible() ? Visibility.Visible : Visibility.Hidden)
                .accessibilityLevel(this.sideChatVisible() ? 'auto' : 'no-hide-descendants')
            }, (taskId: string): string => taskId)
          }
          // Selection, resizing and changing tools hide a resident tab without destroying its WebView.
          ForEach(this.browserTabs.filter((tab: SessionBrowserTab): boolean => tab.resident), (tab: SessionBrowserTab): void => {
            LocalBrowserPane({ taskId: tab.taskId, hostId: tab.hostId, released: tab.released, visible: this.browserTabVisible(tab) })
              .padding({ top: M.touchSize }).width('100%').height('100%')
              .visibility(this.browserTabVisible(tab) ? Visibility.Visible : Visibility.Hidden)
              .accessibilityLevel(this.browserTabVisible(tab) ? 'auto' : 'no-hide-descendants')
          }, (tab: SessionBrowserTab): string => tab.taskId + ':' + tab.hostId)
          if (this.host) PortForwardingPane({ host: this.host, credentials: this.credentials, drafts: this.portForwardDrafts, actions: this.workspaceActions,
            topReserved: this.windowChrome.enabled ? this.headerActionsWidth() : 0,
            backRequest: this.portForwardDrafts.backRequest, onReturnChat: this.onReturnChat })
            .width('100%').height('100%')
            .padding({ top: this.windowChrome.enabled ? 0 : this.fullscreen ? FULLSCREEN_TOOL_ACTION_HEIGHT : this.railHidden ? M.touchSize : 0 })
            .visibility(this.activeKind() === 'ports' ? Visibility.Visible : Visibility.Hidden)
          if (this.windowChrome.enabled && this.activeKind() !== 'terminal') {
            WindowHeader({ contentAlign: FlexAlign.End, hitTestMode: HitTestMode.Transparent }) {
              this.desktopToolActions()
            }
          }
          if (!this.windowChrome.enabled && !this.fullscreen && this.railHidden && this.activeKind() !== 'terminal') {
            WindowHeader({ contentAlign: FlexAlign.End, hitTestMode: HitTestMode.Transparent }) {
              Row() {
                this.restoreTabsButton()
                this.returnToChatButton()
              }.backgroundColor($r('app.color.panel_background')).borderRadius(M.controlRadius).margin(M.spaceXs)
            }
          }
          if (this.fullscreen && !this.windowChrome.enabled) this.exitFullscreenButton()
        }.width('100%').layoutWeight(1).clip(true)
      }.width('100%').height('100%').clip(true)
        .padding(this.activeKind() === 'terminal' ? fullscreenTerminalInsets(this.fullscreen && !this.windowChrome.enabled) :
          fullscreenToolInsets(this.fullscreen, this.cutoutTop, this.cutoutRight, this.cutoutBottom, this.cutoutLeft))
        .backgroundColor(this.fullscreen && this.activeKind() === 'terminal' ? $r('app.color.terminal_background') : $r('app.color.panel_background'))
    }.width('100%').height('100%')
      .onAreaChange((_oldArea: Area, newArea: Area): void => {
        const width = Number(newArea.width);
        if (width > 0) this.paneWidth = width;
      })
  }
}
