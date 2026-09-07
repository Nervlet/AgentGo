import { TerminalPane } from './TerminalPane';
import { HostProfile } from '../model/HostProfile';
import { ProjectWorkspace, TaskSession, ToolKind, ToolSession, ToolRailEntry, toolRailEntries, TERMINAL_GROUP_ID } from '../model/WorkbenchModels';
import { WorkbenchIcon } from './WorkbenchIcon';

// Layout and tabs only. SSH lifetime is owned by SshSessionManager.
@Component
export struct ToolWorkspacePane {
  @Prop @Watch('onWorkspaceChanged') workspace: ProjectWorkspace;
  @Prop task: TaskSession;
  @Prop host: HostProfile;
  @Prop railCollapsed: boolean = true;
  @Prop @Watch('onRailVisibilityChanged') railHidden: boolean = false;
  @Prop headerHidden: boolean = false;
  @Prop chatVisible: boolean = true;
  @Prop canSplit: boolean = true;
  onSelect: (id: string) => void = (_id: string): void => {};
  onAdd: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  onClose: (id: string) => void = (_id: string): void => {};
  onRailToggle: () => void = (): void => {};
  onRailHidden: (hidden: boolean) => void = (_hidden: boolean): void => {};
  onRestoreHeader: () => void = (): void => {};
  onReturnChat: () => void = (): void => {};
  onMaximize: () => void = (): void => {};
  onCommandInput: (command: string) => void = (_command: string): void => {};

  private terminalTabsScroller: Scroller = new Scroller();
  private lastTerminalTabSelection: string = '';
  private railScroller: Scroller = new Scroller();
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

  private onWorkspaceChanged(): void {
    if (this.lastTerminalTabSelection !== this.workspace.activeTabId) {
      this.lastTerminalTabSelection = this.workspace.activeTabId;
      this.revealActiveTerminal();
    }
    if (!this.railHidden && this.lastVisibleTabId !== this.workspace.activeTabId) {
      this.lastVisibleTabId = this.workspace.activeTabId;
      setTimeout((): void => {
        if (!this.railHidden) {
          const index = this.railEntries().findIndex((entry: ToolRailEntry) => this.railEntrySelected(entry));
          this.railScroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, index - 1) * 44 });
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

  private activeLabel(): string {
    return this.railEntries().find((entry: ToolRailEntry) => entry.kind === this.activeKind())?.label ?? this.activeTool()?.label ?? '终端';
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
    if (this.activeKind() !== 'terminal') return;
    setTimeout((): void => {
      if (this.activeKind() !== 'terminal') return;
      const index = this.terminalSessions().findIndex((tab: ToolSession) => tab.id === this.workspace.activeTabId);
      if (index >= 0) this.terminalTabsScroller.scrollToIndex(index, false, ScrollAlign.AUTO);
    }, 40);
  }

  private railEntries(): ToolRailEntry[] { return toolRailEntries(); }

  private railEntrySelected(entry: ToolRailEntry): boolean {
    return entry.kind === this.activeKind() || (entry.kind === 'tree' && this.activeKind() === 'file');
  }

  private openRailEntry(entry: ToolRailEntry): void {
    if (entry.kind === 'terminal') this.onSelect(TERMINAL_GROUP_ID);
    else this.onAdd(entry.kind);
  }

  @Builder
  private optionsMenu() {
    Menu() {
      MenuItem({ content: this.railHidden ? '显示工具侧栏' : '隐藏工具侧栏' })
        .onClick((): void => this.onRailHidden(!this.railHidden))
      if (this.canSplit) {
        MenuItem({ content: this.chatVisible ? '最大化工具区域' : '恢复左右分栏' })
          .onClick((): void => this.onMaximize())
      }
      MenuItem({ content: this.chatVisible ? '收起工具，回到对话' : '返回对话' })
        .onClick((): void => this.onReturnChat())
      if (this.headerHidden) {
        MenuItem({ content: '显示顶部任务栏' }).onClick((): void => this.onRestoreHeader())
      }
      if (this.activeTool() && this.activeKind() === 'file') {
        MenuItem({ content: '关闭当前文件' })
          .onClick((): void => {
            const active = this.activeTool();
            if (active) {
              this.onClose(active.id);
            }
          })
      }
      if (this.railHidden) {
        ForEach(this.railEntries(), (tab: ToolRailEntry) => {
          MenuItem({ content: `${this.railEntrySelected(tab) ? '✓  ' : ''}${tab.label}` })
            .onClick((): void => this.openRailEntry(tab))
        }, (tab: ToolRailEntry) => tab.id)
      }
    }
  }

  @Builder
  private terminalTab(tab: ToolSession) {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Text(tab.label).fontSize(12)
          .fontColor(tab.id === this.workspace.activeTabId ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.id('terminal-tab-' + tab.id).height(44).layoutWeight(1).padding({ left: 4, right: 4 }).borderRadius(0)
        .backgroundColor(Color.Transparent)
        .accessibilityText(tab.label + (tab.id === this.workspace.activeTabId ? '，已选中' : '，点击切换'))
        .onClick((): void => this.onSelect(tab.id))
      if (tab.id === this.workspace.activeTabId) {
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'close', iconSize: 15, color: $r('app.color.text_secondary') })
        }.id('terminal-close-' + tab.id).width(44).height(44).padding(0).borderRadius(0)
          .backgroundColor(Color.Transparent).accessibilityText('关闭 ' + tab.label)
          .onClick((): void => this.onClose(tab.id))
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
  private contextBar() {
    Row({ space: this.activeKind() === 'terminal' ? 0 : 6 }) {
      if (this.activeKind() === 'terminal') {
        this.terminalTabs()
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'plus', iconSize: 18, color: $r('app.color.text_secondary') })
        }.id('terminal-add-session').width(44).height(44).padding(0).borderRadius(5)
          .backgroundColor(Color.Transparent).accessibilityText('新建终端')
          .onClick((): void => this.onAdd('terminal'))
      } else {
      WorkbenchIcon({ name: this.toolIcon(this.activeKind()), iconSize: 15, color: $r('app.color.text_muted') })
      Text(this.activeLabel())
        .fontSize(12).fontColor($r('app.color.text_secondary'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      Text(this.activeKind() === 'terminal' ? 'SSH' : '待接入').fontSize(10).fontColor($r('app.color.text_muted'))
      }
      if (this.railHidden || (this.headerHidden && this.activeKind() !== 'terminal')) {
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'more', iconSize: 18, color: $r('app.color.text_secondary') })
        }.id('workspace-context-menu').width(44).height(44).padding(0).borderRadius(5)
          .backgroundColor(Color.Transparent).accessibilityText('工作区选项与工具侧栏')
          .bindMenu(this.optionsMenu)
      }
      if (this.headerHidden) {
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'panel-right-close', iconSize: 18, color: $r('app.color.text_secondary') })
        }.id('workspace-collapse').width(44).height(44).padding(0).borderRadius(5)
          .backgroundColor(Color.Transparent).accessibilityText('收起工作区，回到对话')
          .onClick((): void => this.onReturnChat())
      }
    }.width('100%').height(this.activeKind() === 'terminal' || this.railHidden || this.headerHidden ? 44 : 32)
      .padding({ left: this.activeKind() === 'terminal' ? 0 : 10,
        right: this.activeKind() === 'terminal' || this.railHidden || this.headerHidden ? 0 : 10 })
      .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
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
        Text('还没有打开的终端').fontSize(14).fontColor($r('app.color.text_primary'))
        Button('新建终端', { type: ButtonType.Normal }).id('terminal-create-first').height(44).fontSize(13)
          .padding({ left: 18, right: 18 }).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
          .onClick((): void => this.onAdd('terminal'))
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    } else {
      ForEach([this.activeTool()?.id ?? ''], (id: string) => {
        TerminalPane({ sessionId: id, host: this.host, directory: this.workspace.directory, command: this.activeTool()?.input ?? '',
          onCommandInput: (value: string) => this.onCommandInput(value) }).width('100%').height('100%')
      }, (id: string) => id)
    }
  }

  @Builder
  private railTab(tab: ToolRailEntry) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: this.toolIcon(tab.kind), iconSize: 19, color: $r('app.color.text_secondary') })
        if (!this.railCollapsed) {
          Text(tab.label).fontSize(11).fontColor($r('app.color.text_primary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }
      }.width('100%').justifyContent(this.railCollapsed ? FlexAlign.Center : FlexAlign.Start)
    }.id('tool-rail-' + tab.id)
      .width('100%').height(44).padding({ left: this.railCollapsed ? 0 : 8, right: this.railCollapsed ? 0 : 5 })
      .borderRadius(0)
      .backgroundColor(this.railEntrySelected(tab) ? $r('app.color.selected_background') : Color.Transparent)
      .border({ width: { left: 2 }, color: this.railEntrySelected(tab) ? $r('app.color.text_secondary') : Color.Transparent })
      .accessibilityText(tab.label + (this.railEntrySelected(tab) ? '，已选中' : ''))
      .onClick((): void => this.openRailEntry(tab))
  }

  @Builder
  private rail() {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: this.railCollapsed ? 'chevron-left' : 'chevron-right', iconSize: 18, color: $r('app.color.text_secondary') })
          if (!this.railCollapsed) {
            Text('收起').fontSize(11).fontColor($r('app.color.text_secondary'))
          }
        }
      }.width('100%').height(44).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
        .accessibilityText(this.railCollapsed ? '展开工具名称' : '收起工具名称')
        .onClick((): void => this.onRailToggle())
      Scroll(this.railScroller) {
        Column() {
          ForEach(this.railEntries(), (tab: ToolRailEntry) => {
            this.railTab(tab)
          }, (tab: ToolRailEntry) => tab.id)
        }.width('100%')
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: 'more', iconSize: 19, color: $r('app.color.text_secondary') })
          if (!this.railCollapsed) {
            Text('更多').fontSize(11).fontColor($r('app.color.text_secondary'))
          }
        }
      }.width('100%').height(44).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
        .id('workspace-rail-menu').accessibilityText('工具侧栏选项').bindMenu(this.optionsMenu)
    }
    .width(this.railCollapsed ? 44 : 104)
    .height('100%')
    .backgroundColor($r('app.color.panel_background'))
    .border({ width: { left: 1 }, color: $r('app.color.divider_color') })
  }

  build() {
    Row() {
      Column() {
        this.contextBar()
        Column() {
          if (this.activeKind() === 'terminal') {
            this.terminalContent()
          } else if (this.activeKind() === 'diff') {
            this.emptyView('diff', '改动视图待接入', '当前请在 SSH 终端使用 git diff 查看改动。')
          } else if (this.activeKind() === 'git') {
            this.emptyView('git', 'Git 图待接入', '当前请在 SSH 终端使用 git log 查看历史。')
          } else if (this.activeKind() === 'tree') {
            this.emptyView('tree', '文件浏览待接入', '当前请在 SSH 终端浏览和编辑文件。')

          } else {
            this.emptyView('file', '文件内容待接入', '连接远程文件服务后，可以查看真实文件内容。')
          }
        }.width('100%').layoutWeight(1).clip(true)
      }.layoutWeight(1).height('100%').clip(true)
      if (!this.railHidden) {
        this.rail()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.panel_background'))
    .clip(true)
  }
}
