import { SafeAreaPaint } from './SafeAreaPaint';
import { TerminalPane } from './TerminalPane';
import { TerminalActionsMenu } from './TerminalActionsMenu';
import { HostProfile } from '../model/HostProfile';
import { ProjectWorkspace, TaskSession, ToolKind, ToolSession, ToolRailEntry, toolRailEntries, TERMINAL_GROUP_ID, rememberedTerminalId } from '../model/WorkbenchModels';
import { WorkbenchIcon } from './WorkbenchIcon';
import { ActionLabel } from './ActionLabel';
import { WorkbenchLayoutAction } from '../model/WorkbenchLayout';
import { SshRuntime } from '../service/ssh/SshRuntime';
import { TerminalState } from '../service/ssh/SshSessionManager';

// Layout and tabs only. SSH lifetime is owned by SshSessionManager.
@Component
export struct ToolWorkspacePane {
  @Prop @Watch('onWorkspaceChanged') workspace: ProjectWorkspace;
  @Prop task: TaskSession;
  @Prop host: HostProfile;
  @Prop paneVisible: boolean = true;
  @Prop @Watch('onRailVisibilityChanged') railHidden: boolean = false;
  @Prop @Watch('onFullscreenChanged') fullscreen: boolean = false;
  @Prop showProjectNavigation: boolean = false;
  @StorageProp('workbenchCutoutTop') private cutoutTop: number = 0;
  @StorageProp('workbenchCutoutRight') private cutoutRight: number = 0;
  onLayoutAction: (action: WorkbenchLayoutAction) => void = (_action: WorkbenchLayoutAction): void => {};
  onSelect: (id: string) => void = (_id: string): void => {};
  onAdd: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  onClose: (id: string) => void = (_id: string): void => {};
  onProjects: () => void = (): void => {};
  onReturnChat: () => void = (): void => {};
  onMaximize: () => void = (): void => {};
  onSuggestedCommand: (command: string) => void = (_command: string): void => {};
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
      this.activeTerminalPhase = SshRuntime.manager().state(this.activeTerminalStateId).phase;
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
    if (this.workspace.activeTabId === TERMINAL_GROUP_ID) return undefined;
    return this.workspace.tabs.find((tab: ToolSession) => tab.id === this.workspace.activeTabId)
      ?? this.workspace.tabs[0];
  }

  private activeKind(): ToolKind {
    return this.activeTool()?.kind ?? 'terminal';
  }

  private toolIcon(kind: ToolKind): string {
    if (kind === 'diff') return 'diff';
    if (kind === 'git') return 'git';
    if (kind === 'tree') {
      return 'tree';
    }
    if (kind === 'file') {
      return 'file';
    }
    return 'terminal';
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

  private toolOrder(kind: ToolKind): number {
    if (kind === 'terminal') return 0;
    if (kind === 'tree') return 1;
    if (kind === 'diff') return 2;
    return 3;
  }

  private railEntries(): ToolRailEntry[] {
    return toolRailEntries().sort((left: ToolRailEntry, right: ToolRailEntry): number =>
      this.toolOrder(left.kind) - this.toolOrder(right.kind));
  }

  private toolLabel(entry: ToolRailEntry): string {
    if (entry.kind === 'tree') return '文件';
    if (entry.kind === 'git') return 'Git';
    return entry.label;
  }

  private toolTabWidth(): number { return this.paneWidth >= 440 ? 72 : 44; }

  private railEntrySelected(entry: ToolRailEntry): boolean {
    return entry.kind === this.activeKind() || (entry.kind === 'tree' && this.activeKind() === 'file');
  }

  private openRailEntry(entry: ToolRailEntry): void {
    if (entry.kind === 'terminal') this.onSelect(TERMINAL_GROUP_ID);
    else this.onAdd(entry.kind);
  }

  private requestCloseTerminal(id: string): void {
    const tab = this.workspace.tabs.find((item: ToolSession) => item.id === id && item.kind === 'terminal');
    if (!tab) return;
    const state = SshRuntime.manager().state(id);
    if (state.phase !== 'ready') { this.onClose(id); return; }
    this.pendingCloseId = id; this.pendingCloseLabel = tab.label; this.pendingCloseGeneration = state.generation; this.pendingCloseChanged = false;
  }

  private confirmCloseTerminal(): void {
    const id = this.pendingCloseId;
    if (!id) return;
    const tab = this.workspace.tabs.find((item: ToolSession) => item.id === id && item.kind === 'terminal');
    if (!tab) { this.pendingCloseId = ''; return; }
    const state = SshRuntime.manager().state(id);
    // A reconnect while this confirmation was open requires a fresh decision.
    if (state.phase === 'ready' && state.generation !== this.pendingCloseGeneration) {
      this.pendingCloseGeneration = state.generation; this.pendingCloseChanged = true; return;
    }
    this.pendingCloseId = ''; this.onClose(id);
  }

  private terminalStatusLabel(): string {
    if (this.host.removed) return '连接已移除';
    if (this.activeTerminalPhase === 'ready') return '已连接';
    if (this.activeTerminalPhase === 'connecting') return '正在连接';
    if (this.activeTerminalPhase === 'auth' || this.activeTerminalPhase === 'verify') return '等待认证';
    if (this.activeTerminalPhase === 'error') return '连接失败';
    return '未连接';
  }

  @Builder
  private closeConfirmation() {
    Column({ space: 4 }) {
      Text('关闭 ' + this.pendingCloseLabel + '？').fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      Text(this.pendingCloseChanged ? '终端刚刚重新连接，请再确认是否断开并关闭。' : 'SSH 连接会断开，远程运行中的命令可能中断。').fontSize(12)
        .fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: 6 }) {
        Button('保留终端', { type: ButtonType.Normal }).id('terminal-close-cancel').height(44).layoutWeight(1)
          .fontSize(12).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
          .onClick(() => { this.pendingCloseId = ''; })
        Button('断开并关闭', { type: ButtonType.Normal }).id('terminal-close-confirm').height(44).layoutWeight(1)
          .fontSize(12).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.selected_background'))
          .onClick(() => { this.confirmCloseTerminal(); })
      }.width('100%')
    }.id('terminal-close-confirmation').width('100%').padding(10)
      .backgroundColor($r('app.color.raised_background'))
  }

  @Builder
  private terminalMenu(tab: ToolSession) {
    TerminalActionsMenu(tab.id, this.host.name, this.workspace.directory)
  }

  @Builder
  private terminalTab(tab: ToolSession) {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 4 }) {
          if (tab.id === this.activeTerminalStateId && tab.id === this.workspace.activeTabId) {
            Column().width(6).height(6).borderRadius(3)
              .backgroundColor(!this.host.removed && this.activeTerminalPhase === 'ready' ? $r('app.color.success_color') : $r('app.color.text_muted'))
          }
          Text(tab.label).fontSize(12).layoutWeight(1)
            .fontColor(tab.id === this.workspace.activeTabId ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
      }.id('terminal-tab-' + tab.id).height(44).layoutWeight(1).padding({ left: 4, right: 4 }).borderRadius(0)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tab.label + (tab.id === this.workspace.activeTabId ? '，已选中，' + this.terminalStatusLabel() : '，点击切换，长按打开快捷键'))
        .onClick((): void => this.onSelect(tab.id))
        .bindContextMenu(this.terminalMenu(tab), ResponseType.LongPress)
      if (tab.id === this.workspace.activeTabId) {
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'close', iconSize: 15, color: $r('app.color.text_secondary') })
        }.id('terminal-close-' + tab.id).width(44).height(44).padding(0).borderRadius(0)
          .backgroundColor(Color.Transparent).accessibilityText('关闭 ' + tab.label)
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
  private projectNavigationButton() {
    Button({ type: ButtonType.Normal }) {
      WorkbenchIcon({ name: 'panel-left', iconSize: 18, color: $r('app.color.text_secondary') })
    }.id('workspace-projects').width(44).height(44).padding(0).borderRadius(0)
      .backgroundColor(Color.Transparent).accessibilityText('展开项目列表')
      .onClick((): void => this.onProjects())
  }

  @Builder
  private returnToChatButton() {
    Button({ type: ButtonType.Normal }) {
      WorkbenchIcon({ name: this.showProjectNavigation ? 'chat' : 'panel-right-close', iconSize: 18,
        color: $r('app.color.text_secondary') })
    }.id('workspace-collapse').width(44).height(44).padding(0).borderRadius(0)
      .backgroundColor(Color.Transparent).accessibilityText('收起工具，回到对话')
      .onClick((): void => this.onReturnChat())
  }

  @Builder
  private restoreTabsButton() {
    Button({ type: ButtonType.Normal }) {
      WorkbenchIcon({ name: 'chevron-down', iconSize: 18, color: $r('app.color.text_secondary') })
    }.id('workspace-show-tool-tabs').width(44).height(44).padding(0).borderRadius(6)
      .backgroundColor($r('app.color.panel_background')).accessibilityText('展开工具标签栏')
      .onClick((): void => this.onLayoutAction('rail'))
  }

  @Builder
  private exitFullscreenButton() {
    Button({ type: ButtonType.Normal }) {
      WorkbenchIcon({ name: 'collapse', iconSize: 18, color: $r('app.color.text_secondary') })
    }.id('workspace-exit-fullscreen').width(44).height(44).padding(0).borderRadius(8)
      .margin({ top: 4 + this.cutoutTop, right: 4 + this.cutoutRight })
      .backgroundColor($r('app.color.panel_background')).accessibilityText('退出全屏')
      .onClick((): void => this.onMaximize())
  }

  @Builder
  private terminalSessionBar() {
    Row() {
      if (this.railHidden && this.showProjectNavigation) this.projectNavigationButton()
      if (this.railHidden) this.restoreTabsButton()
      this.terminalTabs()
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'plus', iconSize: 18, color: $r('app.color.text_secondary') })
      }.id('terminal-add-session').width(44).height(44).padding(0).borderRadius(0)
        .backgroundColor(Color.Transparent).accessibilityText('新建终端').enabled(!this.host.removed)
        .onClick((): void => this.onAdd('terminal'))
      if (this.railHidden) this.returnToChatButton()
    }.id('terminal-session-bar').width('100%').height(44)
      .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
  }

  @Builder
  private fileContextBar() {
    Row() {
      if (this.railHidden && this.showProjectNavigation) this.projectNavigationButton()
      if (this.railHidden) this.restoreTabsButton()
      WorkbenchIcon({ name: 'file', iconSize: 15, color: $r('app.color.text_muted') })
        .margin({ right: 6 })
      Text(this.activeTool()?.label ?? '文件').fontSize(12).fontColor($r('app.color.text_secondary'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close', iconSize: 18 }) }
        .id('workspace-close-file').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText('关闭当前文件').onClick(() => { const file = this.activeTool(); if (file) this.onClose(file.id); })
      if (this.railHidden) this.returnToChatButton()
    }.width('100%').height(44).padding({ left: this.railHidden ? 0 : 10 })
      .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
  }

  private suggestedCommand(): string {
    if (this.activeKind() === 'git') return 'git log --graph --oneline --decorate -30';
    if (this.activeKind() === 'diff') return 'git diff';
    if (this.activeKind() === 'tree') return 'ls -la';
    return '';
  }

  @Builder
  private emptyView(icon: string, title: string, description: string) {
    Column({ space: 10 }) {
      WorkbenchIcon({ name: icon, iconSize: 25, color: $r('app.color.text_muted') })
      Text(title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text(description)
        .fontSize(12)
        .lineHeight(19)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .constraintSize({ maxWidth: 240 })
      if (!this.host.removed && this.suggestedCommand().length > 0) {
        Text(this.suggestedCommand()).fontSize(12).fontFamily('monospace')
          .fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center).constraintSize({ maxWidth: 240 })
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '复制并打开终端', icon: 'copy' })
        }.id('tool-suggested-command').height(44).accessibilityText('复制命令并打开终端')
          .fontSize(13).padding({ left: 16, right: 16 }).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
          .onClick(() => this.onSuggestedCommand(this.suggestedCommand()))
        Text('在终端中粘贴，按回车运行。').fontSize(11).fontColor($r('app.color.text_muted'))
      }
    }
    .padding(18)
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private terminalContent() {
    if (this.terminalSessions().length === 0) {
      Column({ space: 10 }) {
        WorkbenchIcon({ name: 'terminal', iconSize: 25, color: $r('app.color.text_muted') })
        Text(this.host.removed ? '连接已移除' : '还没有打开的终端').fontSize(14).fontColor($r('app.color.text_primary'))
        if (!this.host.removed) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: '新建终端', icon: 'plus' })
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
          showStatusBar: false,
          onStateChanged: (sessionId: string, state: TerminalState) => {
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
          color: this.railEntrySelected(tab) ? $r('app.color.text_primary') : $r('app.color.text_secondary') })
        if (this.paneWidth >= 440) {
          Text(this.toolLabel(tab)).fontSize(12)
            .fontColor(this.railEntrySelected(tab) ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
            .maxLines(1)
        }
      }.justifyContent(FlexAlign.Center)
    }.id('tool-rail-' + tab.id).width(this.toolTabWidth()).height(44).padding(0).borderRadius(0)
      .backgroundColor(this.railEntrySelected(tab) ? $r('app.color.selected_background') : Color.Transparent)
      .border({ width: { bottom: 2 }, color: this.railEntrySelected(tab) ? $r('app.color.text_secondary') : Color.Transparent })
      .accessibilityText(tab.label + (this.railEntrySelected(tab) ? '，已选中' : ''))
      .onClick((): void => this.openRailEntry(tab))
  }

  @Builder
  private toolTabs() {
    Row() {
      if (this.showProjectNavigation) this.projectNavigationButton()
      List({ space: 0, scroller: this.toolTabsScroller }) {
        ForEach(this.railEntries(), (tab: ToolRailEntry) => {
          ListItem() { this.toolTab(tab) }.width(this.toolTabWidth()).height(44)
        }, (tab: ToolRailEntry) => tab.id)
      }.id('workspace-tool-tabs').listDirection(Axis.Horizontal).height(44).layoutWeight(1)
        .scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'chevron-up', iconSize: 18, color: $r('app.color.text_secondary') })
      }.id('workspace-hide-tool-tabs').width(44).height(44).padding(0).borderRadius(0)
        .backgroundColor(Color.Transparent).accessibilityText('隐藏工具标签栏')
        .onClick((): void => this.onLayoutAction('rail'))
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'expand', iconSize: 18, color: $r('app.color.text_secondary') })
      }.id('workspace-toggle-split').width(44).height(44).padding(0).borderRadius(0)
        .backgroundColor(Color.Transparent).accessibilityText('全屏显示当前工具')
        .onClick((): void => this.onMaximize())
      this.returnToChatButton()
    }.id('workspace-tool-header').width('100%').height(44)
      .backgroundColor($r('app.color.panel_background'))
      .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true })
      Column() {
        if (!this.fullscreen && !this.railHidden) this.toolTabs()
        if (!this.fullscreen && this.activeKind() === 'terminal') this.terminalSessionBar()
        else if (!this.fullscreen && this.activeKind() === 'file') this.fileContextBar()
        if (!this.fullscreen && this.pendingCloseId.length > 0) this.closeConfirmation()
        Stack({ alignContent: Alignment.TopEnd }) {
          // Keep the last terminal mounted when switching tools; its SSH and viewport stay intact.
          Column() { this.terminalContent() }.width('100%').height('100%')
            .visibility(this.activeKind() === 'terminal' ? Visibility.Visible : Visibility.Hidden)
          if (this.activeKind() === 'diff') {
            this.emptyView('diff', '改动视图待接入', '当前请在 SSH 终端使用 git diff 查看改动。')
          } else if (this.activeKind() === 'git') {
            this.emptyView('git', 'Git 图待接入', '当前请在 SSH 终端使用 git log 查看历史。')
          } else if (this.activeKind() === 'tree') {
            this.emptyView('tree', '文件浏览待接入', '当前请在 SSH 终端浏览和编辑文件。')
          } else if (this.activeKind() === 'file') {
            this.emptyView('file', '文件内容待接入', '连接远程文件服务后，可以查看真实文件内容。')
          }
          if (!this.fullscreen && this.railHidden && this.activeKind() !== 'terminal' && this.activeKind() !== 'file') {
            this.restoreTabsButton()
          }
          if (this.fullscreen) this.exitFullscreenButton()
        }.width('100%').layoutWeight(1).clip(true)
      }.width('100%').height('100%').clip(true)
        .backgroundColor($r('app.color.panel_background'))
    }.width('100%').height('100%')
      .onAreaChange((_oldArea: Area, newArea: Area): void => {
        const width = Number(newArea.width);
        if (width > 0) this.paneWidth = width;
      })
  }
}
