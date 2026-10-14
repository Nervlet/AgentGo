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
import { ProjectWorkspace, TaskSession, ToolKind, ToolSession, ToolRailEntry, toolRailEntries, TERMINAL_GROUP_ID, rememberedTerminalId, activeWorkspaceTool } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { WorkbenchLayoutAction, fullscreenToolInsets, fullscreenTerminalInsets, FULLSCREEN_TOOL_ACTION_HEIGHT } from '../../../app/navigation/WorkbenchLayout';
import { TerminalRuntime } from '../../../core/workspace/TerminalRuntime';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { AgentTurnChanges } from '../../../core/agent/AgentProtocol';

// Layout and tabs only. TerminalRuntime owns connections independently of views.
@Component
export struct ToolWorkspacePane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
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
    if (!this.railHidden) {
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
      this.activeTerminalPhase = TerminalRuntime.manager(this.host).state(this.activeTerminalStateId).phase;
    }
    if (this.pendingCloseId && !this.workspace.tabs.some((tab: ToolSession) => tab.id === this.pendingCloseId)) this.pendingCloseId = '';
    if (this.lastTerminalTabSelection !== this.workspace.activeTabId) {
      this.lastTerminalTabSelection = this.workspace.activeTabId;
      this.revealActiveTerminal();
    }
    if (!this.fullscreen && !this.railHidden && this.lastVisibleTabId !== this.workspace.activeTabId) {
      this.lastVisibleTabId = this.workspace.activeTabId;
      setTimeout((): void => {
        if (!this.fullscreen && !this.railHidden) {
          const index = this.railEntries().findIndex((entry: ToolRailEntry) => this.railEntrySelected(entry));
          if (index >= 0) this.toolTabsScroller.scrollToIndex(index, false, ScrollAlign.AUTO);
        }
      }, 40);
    }
  }

  private activeTool(): ToolSession | undefined {
    return activeWorkspaceTool(this.workspace);
  }

  private activeKind(): ToolKind {
    return this.activeTool()?.kind ?? 'terminal';
  }

  private toolIcon(kind: ToolKind): string {
    if (kind === 'ports') return 'link';
    if (kind === 'diff') return 'diff';
    if (kind === 'git') return 'git';
    if (kind === 'tree') {
      return 'tree';
    }
    return 'terminal';
  }

  private sessionLabel(tab: ToolSession): string {
    this.appLanguageRevision;
    return toolSessionLabel(tab);
  }

  private terminalSessions(): ToolSession[] {
    return this.workspace.tabs.filter((tab: ToolSession) => tab.kind === 'terminal');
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
    return toolRailEntries().filter((entry: ToolRailEntry) => !!this.host || entry.kind !== 'ports');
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
    const state = TerminalRuntime.manager(this.host).state(id);
    if (state.phase !== 'ready') { this.onClose(id); return; }
    this.pendingCloseId = id; this.pendingCloseLabel = this.sessionLabel(tab); this.pendingCloseGeneration = state.generation; this.pendingCloseChanged = false;
  }

  private confirmCloseTerminal(): void {
    const id = this.pendingCloseId;
    if (!id) return;
    const tab = this.workspace.tabs.find((item: ToolSession) => item.id === id && item.kind === 'terminal');
    if (!tab) { this.pendingCloseId = ''; return; }
    const state = TerminalRuntime.manager(this.host).state(id);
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
    Column({ space: 4 }) {
      Text(this.localized($r('app.string.workspace_close_terminal_question'), this.pendingCloseLabel)).fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      Text(this.pendingCloseChanged ? this.localized($r('app.string.workspace_the_terminal_just_reconnected_confirm_again_to_disconnect')) : (this.host ? this.localized($r('app.string.workspace_the_ssh_connection_will_close_commands_running_remotely')) : this.localized($r('app.string.workspace_this_terminal_and_its_running_commands_will_stop')))).fontSize(12)
        .fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: 6 }) {
        Button($r('app.string.workspace_keep_terminal'), { type: ButtonType.Normal }).id('terminal-close-cancel').height(44).layoutWeight(1)
          .fontSize(12).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
          .onClick(() => { this.pendingCloseId = ''; })
        Button($r('app.string.workspace_disconnect_and_close'), { type: ButtonType.Normal }).id('terminal-close-confirm').height(44).layoutWeight(1)
          .fontSize(12).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.selected_background'))
          .onClick(() => { this.confirmCloseTerminal(); })
      }.width('100%')
    }.id('terminal-close-confirmation').width('100%').padding(10)
      .backgroundColor($r('app.color.raised_background'))
  }

  @Builder
  private terminalMenu(tab: ToolSession) {
    TerminalActionsMenu(tab.id, this.host?.name ?? this.localized($r('app.string.workspace_local_linux')), this.workspace.directory, this.host)
  }

  @Builder
  private terminalTab(tab: ToolSession) {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 4 }) {
          if (tab.id === this.activeTerminalStateId && tab.id === this.workspace.activeTabId) {
            Column().width(6).height(6).borderRadius(3)
              .backgroundColor(!this.host?.removed && this.activeTerminalPhase === 'ready' ? $r('app.color.success_color') : $r('app.color.text_muted'))
          }
          Text(this.sessionLabel(tab)).fontSize(12).layoutWeight(1)
            .fontColor(tab.id === this.workspace.activeTabId ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
      }.id('terminal-tab-' + tab.id).height(44).layoutWeight(1).padding({ left: 4, right: 4 }).borderRadius(0)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tab.id === this.workspace.activeTabId ? this.localized($r('app.string.workspace_selected_terminal_label'), this.sessionLabel(tab), this.terminalStatusLabel()) : this.localized($r('app.string.workspace_inactive_terminal_label'), this.sessionLabel(tab)))
        .onClick((): void => this.onSelect(tab.id))
        .bindContextMenu(this.terminalMenu(tab), ResponseType.LongPress)
      if (tab.id === this.workspace.activeTabId) {
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'close', iconSize: 15, color: $r('app.color.text_secondary') })
        }.id('terminal-close-' + tab.id).width(44).height(44).padding(0).borderRadius(0)
          .backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.workspace_close_tab'), this.sessionLabel(tab)))
          .onClick((): void => this.requestCloseTerminal(tab.id))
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
    Button({ type: ButtonType.Normal }) {
      WorkbenchIcon({ name: this.chatHidden ? 'chat' : 'minus', iconSize: 18,
        color: $r('app.color.text_secondary') })
    }.id('workspace-collapse').width(44).height(44).padding(0).borderRadius(0)
      .backgroundColor(Color.Transparent).accessibilityText($r('app.string.workspace_collapse_tools_and_return_to_conversation'))
      .onClick((): void => this.onReturnChat())
  }

  @Builder
  private restoreTabsButton() {
    Button({ type: ButtonType.Normal }) {
      WorkbenchIcon({ name: 'chevron-down', iconSize: 18, color: $r('app.color.text_secondary') })
    }.id('workspace-show-tool-tabs').width(44).height(44).padding(0).borderRadius(6)
      .backgroundColor($r('app.color.panel_background')).accessibilityText($r('app.string.workspace_expand_tool_tab_bar'))
      .onClick((): void => this.onLayoutAction('rail'))
  }

  @Builder
  private exitFullscreenButton() {
    Button({ type: ButtonType.Normal }) {
      WorkbenchIcon({ name: 'collapse', iconSize: 18,
        color: this.activeKind() === 'terminal' ? $r('app.color.terminal_foreground') : $r('app.color.text_secondary') })
    }.id('workspace-exit-fullscreen').width(44).height(44).padding(0).borderRadius(8)
      .margin({ top: this.activeKind() === 'terminal' ? 8 : 2, right: 8 })
      .backgroundColor(this.activeKind() === 'terminal' ? $r('app.color.terminal_control_background') : $r('app.color.panel_background'))
      .accessibilityText($r('app.string.workspace_exit_full_screen'))
      .onClick((): void => this.onMaximize())
  }

  @Builder
  private terminalSessionBar() {
    Row() {
      if (this.railHidden) this.restoreTabsButton()
      this.terminalTabs()
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'plus', iconSize: 18, color: $r('app.color.text_secondary') })
      }.id('terminal-add-session').width(44).height(44).padding(0).borderRadius(0)
        .backgroundColor(Color.Transparent).accessibilityText($r('app.string.workspace_new_terminal')).enabled(!this.host?.removed)
        .onClick((): void => this.onAdd('terminal'))
      if (this.railHidden) this.returnToChatButton()
    }.id('terminal-session-bar').width('100%').height(44)
      .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
  }

  @Builder
  private terminalContent() {
    if (this.terminalSessions().length === 0) {
      Column({ space: 10 }) {
        WorkbenchIcon({ name: 'terminal', iconSize: 25, color: $r('app.color.text_muted') })
        Text(this.host?.removed ? this.localized($r('app.string.workspace_connection_removed')) : this.localized($r('app.string.workspace_no_terminals_open'))).fontSize(14).fontColor($r('app.color.text_primary'))
        if (!this.host?.removed) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.localized($r('app.string.workspace_new_terminal')), icon: 'plus' })
          }.id('terminal-create-first').height(44).fontSize(13)
          .padding({ left: 18, right: 18 }).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
          .onClick((): void => this.onAdd('terminal'))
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
        WorkbenchIcon({ name: this.toolIcon(tab.kind), iconSize: 18,
          color: this.railEntrySelected(tab) ? this.accent : $r('app.color.text_secondary') })
        if (this.paneWidth >= 440) {
          Text(this.toolLabel(tab)).fontSize(12)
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
    Row() {
      List({ space: 0, scroller: this.toolTabsScroller }) {
        ForEach(this.railEntries(), (tab: ToolRailEntry) => {
          ListItem() { this.toolTab(tab) }.width(this.toolTabWidth()).height(44)
        }, (tab: ToolRailEntry) => tab.id)
      }.id('workspace-tool-tabs').listDirection(Axis.Horizontal).height(44).layoutWeight(1)
        .scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'chevron-up', iconSize: 18, color: $r('app.color.text_secondary') })
      }.id('workspace-hide-tool-tabs').width(44).height(44).padding(0).borderRadius(0)
        .backgroundColor(Color.Transparent).accessibilityText($r('app.string.workspace_hide_tool_tab_bar'))
        .onClick((): void => this.onLayoutAction('rail'))
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'expand', iconSize: 18, color: $r('app.color.text_secondary') })
      }.id('workspace-toggle-split').width(44).height(44).padding(0).borderRadius(0)
        .backgroundColor(Color.Transparent).accessibilityText($r('app.string.workspace_show_current_tool_full_screen'))
        .onClick((): void => this.onMaximize())
      this.returnToChatButton()
    }.id('workspace-tool-header').width('100%').height(44)
      .backgroundColor($r('app.color.panel_background'))
      .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true })
      // This paint sits outside the clipped tool content, so the terminal stays continuous through the bottom inset.
      if (this.activeKind() === 'terminal' && (this.activeTerminalPhase === 'ready' || this.host?.removed)) {
        SafeAreaPaint({ paintColor: $r('app.color.terminal_background') })
      }
      Column() {
        if (!this.fullscreen && !this.railHidden) this.toolTabs()
        if (!this.fullscreen && this.activeKind() === 'terminal') this.terminalSessionBar()
        if (!this.fullscreen && this.pendingCloseId.length > 0) this.closeConfirmation()
        Stack({ alignContent: Alignment.TopEnd }) {
          // Keep the terminal mounted and fill the viewport; the fullscreen exit control floats above it.
          Column() { this.terminalContent() }.width('100%').height('100%')
            .visibility(this.activeKind() === 'terminal' ? Visibility.Visible : Visibility.Hidden)
          WorkspacePane({ workspaceId: this.workspace.id, directory: this.workspace.directory, host: this.host, taskId: this.task.id, onReadChanges: this.onReadChanges,
            kind: this.activeKind(), visible: this.paneVisible && this.activeKind() !== 'terminal' && this.activeKind() !== 'ports',
            topReserved: this.fullscreen ? FULLSCREEN_TOOL_ACTION_HEIGHT : this.railHidden ? 96 : 0,
            onManageCredentials: this.onManageWorkspaceCredentials })
            .width('100%').height('100%').visibility(this.activeKind() === 'terminal' || this.activeKind() === 'ports' ? Visibility.Hidden : Visibility.Visible)
          if (this.host) PortForwardingPane({ host: this.host, credentials: this.credentials, drafts: this.portForwardDrafts, actions: this.workspaceActions,
            backRequest: this.portForwardDrafts.backRequest, onReturnChat: this.onReturnChat })
            .width('100%').height('100%')
            .padding({ top: this.fullscreen ? FULLSCREEN_TOOL_ACTION_HEIGHT : this.railHidden ? 44 : 0 })
            .visibility(this.activeKind() === 'ports' ? Visibility.Visible : Visibility.Hidden)
          if (!this.fullscreen && this.railHidden && this.activeKind() !== 'terminal' ) {
            Row() {
              this.restoreTabsButton()
              this.returnToChatButton()
            }.backgroundColor($r('app.color.panel_background')).borderRadius(10).margin(4)
          }
          if (this.fullscreen) this.exitFullscreenButton()
        }.width('100%').layoutWeight(1).clip(true)
      }.width('100%').height('100%').clip(true)
        .padding(this.activeKind() === 'terminal' ? fullscreenTerminalInsets(this.fullscreen) :
          fullscreenToolInsets(this.fullscreen, this.cutoutTop, this.cutoutRight, this.cutoutBottom, this.cutoutLeft))
        .backgroundColor(this.fullscreen && this.activeKind() === 'terminal' ? $r('app.color.terminal_background') : $r('app.color.panel_background'))
    }.width('100%').height('100%')
      .onAreaChange((_oldArea: Area, newArea: Area): void => {
        const width = Number(newArea.width);
        if (width > 0) this.paneWidth = width;
      })
  }
}
