import { WindowHeader } from '../../../shared/components/WindowHeader';
import { WindowChrome, emptyWindowChrome } from '../../../shared/model/WindowChrome';
import { BROWSER_VIEW } from '../model/TaskToolTabs';
import { WorkbenchToolPicker } from './WorkbenchToolPicker';
import { localized } from '../../../shared/i18n/Localization';
import { PortForwardingPane } from '../../workspace/components/PortForwardingPane';
import { ApplicationWorkspace } from '../../../core/application/ApplicationWorkspace';
import { PortForwardPanelState } from '../../workspace/model/PortForwardPanelState';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { WorkspacePane } from '../../workspace/components/WorkspacePane';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { TerminalPane } from '../../terminal/components/TerminalPane';
import { TerminalActionItems } from '../../terminal/components/TerminalActionsMenu';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectWorkspace, TaskSession, ToolKind, ToolSession, workbenchToolIcon,
  rememberedTerminalId, activeWorkspaceTool, isGlobalTask, terminalSessionNumber, toolSessionLabel } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { fullscreenToolInsets, fullscreenTerminalInsets, FULLSCREEN_TOOL_ACTION_HEIGHT } from '../../../app/navigation/WorkbenchLayout';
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

  @Prop @Watch('onWorkspaceChanged') workspace: ProjectWorkspace;
  @Prop task: TaskSession;
  onQuote: (id: string, text: string, side: boolean) => void = () => {};
  onReadChanges: (taskId: string, turnId?: string, path?: string) => Promise<AgentTurnChanges> = async () => { throw new Error(this.localized($r('app.string.workspace_connect_to_a_session_first'))); };
  @Prop credentials: CredentialInfo[] = [];
  @ObjectLink portForwardDrafts: PortForwardPanelState;
  workspaceActions?: ApplicationWorkspace;
  @Prop host: HostProfile | undefined = undefined;
  @Prop paneVisible: boolean = true;
  @Prop pickerOpen: boolean = false;
  onTogglePicker: () => void = () => {};
  @Prop @Watch('onWorkspaceChanged') browserSelected: boolean = false;
  @Prop browserPaneVisible: boolean = false;
  @Prop browserTabs: SessionBrowserTab[] = [];
  @Prop sideChatView: SideChatView = emptySideChat();
  @Prop sideChatUnavailable: string = '';
  @Prop terminalFocusTarget: string = '';
  @Prop terminalFocusRequest: number = 0;
  onTerminalFocusHandled: (id: string, request: number) => void = (_id: string, _request: number): void => {};
  @Prop @Watch('onWorkspaceChanged') tabIds: string[] = [];
  @State private headerWidth: number = 300;
  @Prop closeError: string = '';
  onDismissTab: (id: string, others: boolean) => void = (_id: string, _others: boolean): void => {};
  @Prop @Watch('onFullscreenChanged') fullscreen: boolean = false;
  @Prop showDockToggle: boolean = false;
  @Prop dockOpen: boolean = false;
  onToggleDock: () => void = () => {};
  @Prop chatHidden: boolean = false;
  @StorageProp('workbenchCutoutTop') private cutoutTop: number = 0;
  @StorageProp('workbenchCutoutRight') private cutoutRight: number = 0;
  @StorageProp('workbenchCutoutBottom') private cutoutBottom: number = 0;
  @StorageProp('workbenchCutoutLeft') private cutoutLeft: number = 0;
  onSelect: (id: string) => void = (_id: string): void => {};
  onAdd: (kind: ToolKind, createNew: boolean) => void = (_kind: ToolKind, _createNew: boolean): void => {};
  onReturnChat: () => void = (): void => {};
  onSideChatDraft: (taskId: string, text: string) => void = (_taskId: string, _text: string): void => {};
  onSideChatSend: (taskId: string) => void = (_taskId: string): void => {};
  onSideChatStop: (taskId: string) => void = (_taskId: string): void => {};
  onMaximize: () => void = (): void => {};
  onManageWorkspaceCredentials: () => void = (): void => {};
  onManageCredentials: (sessionId: string, generation: number) => void = (_sessionId: string, _generation: number): void => {};
  @State private activeTerminalPhase: string = 'idle';
  @State private activeTerminalStateId: string = '';
  @State private hoveredTab: string = '';

  private toolTabsScroller: Scroller = new Scroller();
  private lastVisibleTabId: string = '';

  aboutToAppear(): void {
    this.onWorkspaceChanged();
  }

  private onFullscreenChanged(): void {
    if (this.fullscreen) return;
    // AUTO reveals only an offscreen selection; it preserves a still-visible scroll position.
    this.lastVisibleTabId = '';
    this.onWorkspaceChanged();
  }

  private onWorkspaceChanged(): void {
    if (this.activeKind() === 'terminal') {
      this.activeTerminalStateId = rememberedTerminalId(this.workspace);
      this.activeTerminalPhase = TerminalRuntime.manager().state(this.activeTerminalStateId).phase;
    }
    const selection = this.selectedId();
    if (!this.toolRailVisible() || this.lastVisibleTabId === selection) return;
    this.lastVisibleTabId = selection;
    setTimeout((): void => {
      if (!this.toolRailVisible() || selection !== this.selectedId()) return;
      const index = this.visibleTabs().findIndex((tab: ToolSession) => tab.id === selection);
      if (index >= 0) this.toolTabsScroller.scrollToIndex(index, false, ScrollAlign.AUTO);
    }, 40);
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

  private showingPicker(): boolean { return this.pickerOpen || !this.tabIds.length; }

  private browserTabVisible(tab: SessionBrowserTab): boolean {
    return !this.showingPicker() && this.browserPaneVisible && this.task.id === tab.taskId && (this.host?.id ?? '') === tab.hostId;
  }

  private sideChatVisible(): boolean { return this.paneVisible && !this.showingPicker() && this.activeKind() === 'side-chat'; }

  private fileToolVisible(): boolean { return !['terminal', 'ports', 'browser', 'side-chat'].includes(this.activeKind()); }

  private sessionLabel(tab: ToolSession): string {
    this.appLanguageRevision;
    return toolSessionLabel(tab);
  }

  private hasTerminal(): boolean {
    return !!this.host && this.workspace.tabs.some((tab: ToolSession) => tab.kind === 'terminal');
  }

  private selectedId(): string {
    if (!this.tabIds.length) return '';
    return this.browserSelected ? BROWSER_VIEW : this.activeTool()?.id ?? '';
  }

  private visibleTabs(): ToolSession[] {
    const tabs: ToolSession[] = [];
    this.tabIds.forEach((id: string) => {
      if (id === BROWSER_VIEW) {
        if (this.browserAvailable()) tabs.push({ id, kind: 'browser', label: '' });
        return;
      }
      const tab = this.workspace.tabs.find((item: ToolSession) => item.id === id);
      if (tab && (this.host || tab.kind === 'tree' || tab.kind === 'side-chat')) tabs.push(tab);
    });
    return tabs;
  }

  private toolRailVisible(): boolean { return this.windowChrome.enabled || !this.fullscreen || this.showingPicker(); }
  private headerActionsWidth(): number { return this.toolRailVisible() ? 0 : FULLSCREEN_TOOL_ACTION_HEIGHT; }
  // One tab, its close button, plus, expand, and return each need a full touch target.
  private compact(): boolean { return this.headerWidth < M.touchSize * (this.showDockToggle ? 6 : 5) + M.spaceXs; }

  private toolLabel(tab: ToolSession): string {
    if (tab.kind === 'browser') return this.localized($r('app.string.browser_title'));
    if (tab.kind === 'tree') return this.localized($r('app.string.workspace_files_2'));
    if (tab.kind === 'git') return this.localized($r('app.string.chat_tools_git'));
    return this.sessionLabel(tab);
  }

  private tabWidth(tab: ToolSession): number {
    const active = tab.id === this.selectedId();
    if (this.compact()) return M.touchSize;
    if (this.headerWidth < 360) return active ? M.touchSize * 2 : M.touchSize;
    return (tab.kind === 'terminal' || tab.kind === 'browser' ? 78 : 64) + (active ? M.touchSize : 0);
  }

  private panelActionCount(): number {
    return 1 + (this.compact() ? 0 : 1) + (this.showDockToggle ? 1 : 0);
  }

  private tabStripWidth(): number {
    const tabs = this.visibleTabs();
    const controls = (1 + this.panelActionCount()) * M.touchSize;
    const available = Math.max(0, this.headerWidth - M.spaceXs - controls);
    const content = tabs.reduce((width: number, tab: ToolSession): number => width + this.tabWidth(tab), 0);
    return Math.min(available, content + Math.max(0, tabs.length - 1) * M.spaceXs);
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
  private terminalItems(tab: ToolSession) {
    TerminalActionItems(tab.id, this.host?.name ?? '', this.workspace.directory, this.host)
  }

  @Builder private tabMenu(tab: ToolSession) {
    Menu() {
      if (tab.kind === 'terminal') {
        this.terminalItems(tab)
        MenuItem({ content: this.localized($r('app.string.wb_end_terminal'), this.sessionLabel(tab)) })
          .id('terminal-end-session').contentFontColor($r('app.color.error_color'))
          .onClick(() => this.onDismissTab(tab.id, false))
      } else {
        MenuItem({ content: this.localized($r('app.string.workspace_close_tab'), this.toolLabel(tab)) })
          .onClick(() => this.onDismissTab(tab.id, false))
      }
      if (this.tabIds.length > 1) {
        MenuItem({ content: this.localized($r('app.string.wb_close_others')) }).onClick(() => this.onDismissTab(tab.id, true))
      }
    }
  }

  @Builder
  private exitFullscreenButton() {
    WindowHeader({ contentAlign: FlexAlign.End }) {
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'restore-diagonal', iconSize: M.iconAction,
          color: this.activeKind() === 'terminal' ? $r('app.color.terminal_foreground') : $r('app.color.text_secondary') })
      }.id('workspace-exit-fullscreen').width(M.touchSize).height(M.touchSize).padding(0).borderRadius(M.controlRadius)
        .margin({ top: this.activeKind() === 'terminal' ? M.spaceSm : 2, right: M.spaceSm })
        .backgroundColor(this.activeKind() === 'terminal' ? $r('app.color.terminal_control_background') : $r('app.color.panel_background'))
        .accessibilityText($r('app.string.workspace_exit_full_screen'))
        .onClick((): void => this.onMaximize())
    }
  }

  @Builder
  private terminalContent() {
    if (!this.hasTerminal()) {
      Column({ space: M.spaceMd }) {
        WorkbenchIcon({ name: 'terminal-square', iconSize: M.spaceXl, color: $r('app.color.text_muted') })
        Text(this.host?.removed ? this.localized($r('app.string.workspace_connection_removed')) : this.localized($r('app.string.workspace_no_terminals_open'))).fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
        if (!this.host?.removed) {
          FormAction({ actionId: 'terminal-create-first', label: this.localized($r('app.string.workspace_new_terminal')), icon: 'plus',
            onAction: (): void => this.onAdd('terminal', true) })
        }
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    } else if (this.tabIds.includes(rememberedTerminalId(this.workspace))) {
      // A bottom terminal owns its own WebView and must not acquire an invisible second resize listener.
      ForEach([rememberedTerminalId(this.workspace)], (id: string) => {
        TerminalPane({ sessionId: id, host: this.host, directory: this.workspace.directory,
          visibleInWorkspace: this.paneVisible && !this.showingPicker() && this.activeKind() === 'terminal',
          focusRequest: this.terminalFocusTarget === id ? this.terminalFocusRequest : 0,
          onFocusHandled: (request: number) => this.onTerminalFocusHandled(id, request),
          showStatusBar: false, insetContent: !this.fullscreen,
          onStateChanged: (sessionId: string, state: SshConnectionState) => {
            if (sessionId === this.workspace.activeTabId) { this.activeTerminalStateId = sessionId; this.activeTerminalPhase = state.phase; }
          },
          onManageCredentials: (sessionId: string, generation: number) => this.onManageCredentials(sessionId, generation) }).width('100%').height('100%')
      }, (id: string) => id)
    }
  }

  @Builder private toolTab(tab: ToolSession) {
    Stack() {
      Row().width('100%').height(M.workbenchActionSize).borderRadius(M.controlRadius)
        .backgroundColor($r('app.color.workbench_tab'))
        .opacity(!this.pickerOpen && tab.id === this.selectedId() ? 1 : this.hoveredTab === tab.id ? 0.55 : 0)
        .hitTestBehavior(HitTestMode.None)
      Row() {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: M.spaceXs }) {
            WorkbenchIcon({ name: workbenchToolIcon(tab.kind), iconSize: M.iconInline,
              color: tab.id === this.selectedId() ? $r('app.color.text_primary') : $r('app.color.workbench_secondary') })
            if (this.headerWidth >= 360) {
              Text(this.toolLabel(tab)).fontSize(M.typeCaption).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontColor(tab.id === this.selectedId() ? $r('app.color.text_primary') : $r('app.color.workbench_secondary')).flexShrink(1)
            } else if (tab.kind === 'terminal' && Number.isFinite(terminalSessionNumber(tab))) {
              Text(String(terminalSessionNumber(tab))).fontSize(M.typeCaption).fontColor($r('app.color.workbench_secondary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
            }
          }.width('100%').justifyContent(FlexAlign.Center)
        }.id('tool-tab-' + tab.id).layoutWeight(1).height(M.touchSize).padding(0).backgroundColor(Color.Transparent)
          .hoverEffect(HoverEffect.None).accessibilityText(tab.id === this.selectedId() ?
            this.localized($r('app.string.workspace_selected_label'), this.toolLabel(tab)) : this.toolLabel(tab))
          .onClick(() => this.onSelect(tab.id))
          .bindContextMenu(this.tabMenu(tab), ResponseType.LongPress)
          .bindContextMenu(this.tabMenu(tab), ResponseType.RightClick)
        if (tab.id === this.selectedId() && !this.compact()) {
          IconButton({ buttonId: 'tool-close-' + tab.id, icon: 'close', iconSize: M.iconSmall, subtleHover: true,
            label: this.localized(tab.kind === 'terminal' ? $r('app.string.wb_end_terminal') : $r('app.string.workspace_close_tab'), this.toolLabel(tab)),
            onAction: () => this.onDismissTab(tab.id, false) })
        }
      }.width('100%').height(M.touchSize)
    }.width(this.tabWidth(tab)).height(M.touchSize).onHover((over: boolean) => {
      if (over || this.hoveredTab === tab.id) this.hoveredTab = over ? tab.id : '';
    })
  }

  @Builder private surfacePicker() {
    WorkbenchToolPicker({
      remote: !!this.host, browser: this.browserAvailable(), activeId: this.selectedId(), activeKind: this.activeKind(),
      compact: this.compact(), fullscreen: this.fullscreen,
      currentLabel: this.selectedLabel(),
      onAdd: this.onAdd, onDismiss: () => this.onDismissTab(this.selectedId(), false),
      onMaximize: () => {
        if (this.pickerOpen) this.onTogglePicker();
        this.onMaximize();
      }
    }).width('100%').layoutWeight(1)
  }

  private selectedLabel(): string {
    const tab = this.visibleTabs().find((item: ToolSession) => item.id === this.selectedId());
    return tab ? this.toolLabel(tab) : '';
  }

  @Builder private toolTabs() {
    WindowHeader({ separatorWidth: this.showingPicker() ? 0 : 1,
      separatorColor: $r('app.color.workbench_divider'), fillColor: $r('app.color.workbench_background') }) {
      Row() {
        List({ space: M.spaceXs, scroller: this.toolTabsScroller }) {
          ForEach(this.visibleTabs(), (tab: ToolSession) => {
            ListItem() { this.toolTab(tab) }.width(this.tabWidth(tab)).height(M.touchSize)
          }, (tab: ToolSession) => tab.id)
        }.id('workspace-tool-tabs').listDirection(Axis.Horizontal).height(M.touchSize).width(this.tabStripWidth())
          .scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
          .onAreaChange(() => { this.lastVisibleTabId = ''; this.onWorkspaceChanged(); })
        if (this.tabIds.length) {
          IconButton({ buttonId: 'workspace-add-tool', icon: 'plus', iconSize: M.workbenchIcon, subtleHover: true, selected: this.pickerOpen,
            label: this.pickerOpen ? this.localized($r('app.string.wb_return_to_tool'), this.selectedLabel()) :
              this.localized($r('app.string.wb_add_tool')),
            onAction: this.onTogglePicker })
        }
        Blank().layoutWeight(1)
        if (!this.compact()) {
          IconButton({ icon: this.fullscreen ? 'restore-diagonal' : 'maximize-diagonal', iconSize: M.workbenchIcon,
            groupSize: this.panelActionCount(), groupIndex: 0, color: $r('app.color.workbench_secondary'),
            label: this.localized(this.fullscreen ?
            $r('app.string.workspace_exit_full_screen') : $r('app.string.workspace_show_current_tool_full_screen')),
            buttonId: this.fullscreen ? 'workspace-exit-fullscreen' : 'workspace-toggle-split', subtleHover: true, onAction: this.onMaximize })
        }
        if (this.showDockToggle) {
          IconButton({ buttonId: 'tools-terminal-dock', icon: 'panel-bottom', iconSize: M.workbenchIcon, subtleHover: true,
            groupSize: this.panelActionCount(), groupIndex: this.panelActionCount() - 2, color: $r('app.color.workbench_secondary'),
            selected: this.dockOpen, onAction: this.onToggleDock,
            label: this.localized(this.dockOpen ? $r('app.string.wb_dock_hide') : $r('app.string.wb_dock_show')) })
        }
        IconButton({ icon: this.chatHidden ? 'chevron-left' : 'panel-right', iconSize: M.workbenchIcon, selected: !this.chatHidden,
          groupSize: this.panelActionCount(), groupIndex: this.panelActionCount() - 1, color: $r('app.color.workbench_secondary'),
          label: this.localized($r('app.string.workspace_collapse_tools_and_return_to_conversation')),
          buttonId: 'workspace-collapse', subtleHover: true, onAction: this.onReturnChat })
      }.id('workspace-tool-header').width('100%').constraintSize({ minHeight: M.workbenchHeaderHeight }).padding({ left: M.spaceXs })
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.headerWidth = Number(size.width); })
    }
  }

  private paneBackground(): ResourceColor {
    if (this.showingPicker()) return $r('app.color.workbench_background');
    return this.fullscreen && this.activeKind() === 'terminal' ? $r('app.color.terminal_background') : $r('app.color.panel_background');
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true })
      // This paint sits outside the clipped tool content, so the terminal stays continuous through the bottom inset.
      if (!this.showingPicker() && this.activeKind() === 'terminal' &&
        (this.activeTerminalPhase === 'ready' || this.host?.removed)) {
        SafeAreaPaint({ paintColor: $r('app.color.terminal_background') })
      }
      Column() {
        if (this.toolRailVisible()) this.toolTabs()
        if (this.closeError) FormFeedback({ message: this.closeError, error: true }).width('100%').padding(M.spaceSm)
        if (this.showingPicker()) this.surfacePicker()
        Stack({ alignContent: Alignment.TopEnd }) {
          // Keep the terminal mounted and fill the viewport; the fullscreen exit control floats above it.
          Column() { this.terminalContent() }.width('100%').height('100%')
            .visibility(this.activeKind() === 'terminal' ? Visibility.Visible : Visibility.Hidden)
          WorkspacePane({ workspaceId: this.workspace.id, directory: this.workspace.directory, host: this.host, taskId: this.task.id, onReadChanges: this.onReadChanges,
            kind: this.fileToolVisible() ? this.activeKind() : 'tree', visible: this.paneVisible && !this.showingPicker() && this.fileToolVisible(),
            topReserved: this.headerActionsWidth(), onQuote: this.onQuote,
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
              .padding({ top: this.headerActionsWidth() }).width('100%').height('100%')
              .visibility(this.browserTabVisible(tab) ? Visibility.Visible : Visibility.Hidden)
              .accessibilityLevel(this.browserTabVisible(tab) ? 'auto' : 'no-hide-descendants')
          }, (tab: SessionBrowserTab): string => tab.taskId + ':' + tab.hostId)
          if (this.host) PortForwardingPane({ host: this.host, credentials: this.credentials, drafts: this.portForwardDrafts, actions: this.workspaceActions,
            topReserved: this.windowChrome.enabled ? this.headerActionsWidth() : 0,
            backRequest: this.portForwardDrafts.backRequest, onReturnChat: this.onReturnChat })
            .width('100%').height('100%')
            .padding({ top: this.windowChrome.enabled ? 0 : this.fullscreen ? FULLSCREEN_TOOL_ACTION_HEIGHT : 0 })
            .visibility(this.activeKind() === 'ports' ? Visibility.Visible : Visibility.Hidden)
          if (this.fullscreen && !this.windowChrome.enabled) this.exitFullscreenButton()
        }.width('100%').layoutWeight(1).clip(true).visibility(this.showingPicker() ? Visibility.None : Visibility.Visible)
          .accessibilityLevel(this.showingPicker() ? 'no-hide-descendants' : 'auto')
      }.width('100%').height('100%').clip(true)
        .padding(!this.showingPicker() && this.activeKind() === 'terminal' ? fullscreenTerminalInsets(this.fullscreen && !this.windowChrome.enabled) :
          fullscreenToolInsets(this.fullscreen, this.cutoutTop, this.cutoutRight, this.cutoutBottom, this.cutoutLeft))
        .backgroundColor(this.paneBackground())
    }.width('100%').height('100%')
  }
}
