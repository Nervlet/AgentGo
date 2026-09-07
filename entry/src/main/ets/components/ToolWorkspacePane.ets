import { HostProfile } from '../model/HostProfile';
import { ProjectWorkspace, TaskSession, ToolKind, ToolSession, ToolRailEntry, toolRailEntries, TERMINAL_GROUP_ID } from '../model/WorkbenchModels';
import { WorkbenchIcon } from './WorkbenchIcon';
import { CodePreviewPane } from './CodePreviewPane';

// The repository views below are an explicitly labelled, local example. Real
// workspaces stay empty until their remote adapters can return actual data.
@Component
export struct ToolWorkspacePane {
  @Prop @Watch('onWorkspaceChanged') workspace: ProjectWorkspace;
  @Prop task: TaskSession;
  @Prop host: HostProfile;
  @Prop railCollapsed: boolean = true;
  @Prop @Watch('onRailVisibilityChanged') railHidden: boolean = false;
  @Prop headerHidden: boolean = false;
  @Prop chatVisible: boolean = true;
  onSelect: (id: string) => void = (_id: string): void => {};
  onAdd: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  onClose: (id: string) => void = (_id: string): void => {};
  onRailToggle: () => void = (): void => {};
  onRailHidden: (hidden: boolean) => void = (_hidden: boolean): void => {};
  onRestoreHeader: () => void = (): void => {};
  onReturnChat: () => void = (): void => {};
  onMaximize: () => void = (): void => {};
  onCommand: (command: string) => void = (_command: string): void => {};
  onCommandInput: (command: string) => void = (_command: string): void => {};
  onReview: () => void = (): void => {};
  onRequestChange: () => void = (): void => {};

  @State private srcExpanded: boolean = true;
  @State private authExpanded: boolean = true;
  @State private testsExpanded: boolean = true;
  @State private selectedFile: string = '';
  @State private selectedCommit: number = 0;
  private terminalScroller: Scroller = new Scroller();
  private terminalTabsScroller: Scroller = new Scroller();
  private lastTerminalTabSelection: string = '';
  private railScroller: Scroller = new Scroller();
  private lastWorkspaceId: string = '';
  private lastVisibleTabId: string = '';
  private lastTerminalId: string = '';
  private lastTerminalOutput: string = '';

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
    if (this.lastWorkspaceId !== this.workspace.id) {
      this.lastWorkspaceId = this.workspace.id;
      this.selectedFile = ''; this.selectedCommit = 0;
      this.srcExpanded = true; this.authExpanded = true; this.testsExpanded = true;
    }
    if (this.lastTerminalTabSelection !== this.workspace.activeTabId) {
      this.lastTerminalTabSelection = this.workspace.activeTabId;
      this.revealActiveTerminal();
    }
    const active = this.activeTool();
    if (active && active.kind === 'terminal' &&
      (active.id !== this.lastTerminalId || active.output !== this.lastTerminalOutput)) {
      this.lastTerminalId = active.id;
      this.lastTerminalOutput = active.output;
      setTimeout((): void => {
        if (this.activeKind() === 'terminal') {
          this.terminalScroller.scrollEdge(Edge.Bottom);
        }
      }, 40);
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
    return this.activeTool()?.label ?? '终端';
  }

  private isExample(): boolean {
    return this.host.isDemo === true;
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

  private railEntries(): ToolRailEntry[] { return toolRailEntries(this.workspace); }

  private railEntrySelected(entry: ToolRailEntry): boolean {
    return entry.kind === 'terminal' ? this.activeKind() === 'terminal' : entry.id === this.activeTool()?.id;
  }

  private executeCommand(): void {
    const input = this.activeTool()?.input ?? '';
    if (this.isExample() && input.trim().length > 0) {
      this.onCommand(input);
    }
  }

  private fileText(path: string): string {
    if (path === 'src/auth/callback.ts') {
      return 'export function resolveRedirect(next: string | null): string {\n  if (!next || !next.startsWith("/")) {\n    return "/dashboard";\n  }\n  if (next.startsWith("//")) {\n    return "/dashboard";\n  }\n  return next;\n}\n';
    }
    if (path === 'tests/auth-redirect.test.ts') {
      return 'describe("登录后的重定向", () => {\n  it("保留站内目标地址", () => {\n    expect(resolveRedirect("/projects"))\n      .toBe("/projects");\n  });\n\n  it("忽略外部地址", () => {\n    expect(resolveRedirect("//example.com"))\n      .toBe("/dashboard");\n  });\n});';
    }
    if (path === 'package.json') {
      return '{\n  "name": "nervlet-web-example",\n  "private": true,\n  "scripts": {\n    "test": "vitest run",\n    "dev": "vite"\n  }\n}';
    }
    return '# Nervlet Web\n\n这是演示工作区中的示例文件。\n\n远程文件浏览将在接入 SSH 文件服务后启用。';
  }

  @Builder
  private addMenu() {
    Menu() {
      MenuItem({ content: '终端' }).onClick((): void => this.onSelect(TERMINAL_GROUP_ID))
      MenuItem({ content: '改动' }).onClick((): void => this.onAdd('diff'))
      MenuItem({ content: 'Git 图' }).onClick((): void => this.onAdd('git'))
      MenuItem({ content: '文件树' }).onClick((): void => this.onAdd('tree'))
    }
  }

  @Builder
  private optionsMenu() {
    Menu() {
      MenuItem({ content: this.railHidden ? '显示标签侧栏' : '隐藏标签侧栏' })
        .onClick((): void => this.onRailHidden(!this.railHidden))
      if (this.chatVisible) {
        MenuItem({ content: '展开工具区域' }).onClick((): void => this.onMaximize())
      }
      MenuItem({ content: this.chatVisible ? '收起工具，回到对话' : '返回对话' })
        .onClick((): void => this.onReturnChat())
      if (this.headerHidden) {
        MenuItem({ content: '显示顶部任务栏' }).onClick((): void => this.onRestoreHeader())
      }
      if (this.activeTool() && this.activeKind() !== 'terminal') {
        MenuItem({ content: '关闭当前标签' })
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
            .onClick((): void => this.onSelect(tab.id))
        }, (tab: ToolRailEntry) => tab.id)
        MenuItem({ content: '打开改动' }).onClick((): void => this.onAdd('diff'))
        MenuItem({ content: '打开 Git 图' }).onClick((): void => this.onAdd('git'))
        MenuItem({ content: '打开文件树' }).onClick((): void => this.onAdd('tree'))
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
      Text(this.isExample() ? '示例' : '待接入').fontSize(10).fontColor($r('app.color.text_muted'))
      }
      if (this.railHidden || (this.headerHidden && this.activeKind() !== 'terminal')) {
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'more', iconSize: 18, color: $r('app.color.text_secondary') })
        }.id('workspace-context-menu').width(44).height(44).padding(0).borderRadius(5)
          .backgroundColor(Color.Transparent).accessibilityText('工作区选项与标签侧栏')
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
    Column() {
      Scroll(this.terminalScroller) {
        Text(this.isExample() ? (this.activeTool()?.output || '本地示例终端 · 命令不会在远程执行')
          : 'SSH 终端尚未接入。连接远程终端服务后，可在这里执行命令。')
          .fontFamily('monospace')
          .fontSize(12)
          .lineHeight(20)
          .fontColor($r('app.color.text_primary'))
          .copyOption(CopyOptions.InApp)
          .width('100%')
          .padding(10)
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.TopStart)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.None)

      Row({ space: 6 }) {
        TextInput({ text: this.activeTool()?.input ?? '', placeholder: this.isExample() ? '输入命令…' : '远程终端待接入' })
          .id('terminal-command-input')
          .layoutWeight(1)
          .height(44)
          .fontSize(13)
          .fontFamily('monospace')
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_muted'))
          .backgroundColor($r('app.color.raised_background'))
          .border({ width: 1, color: $r('app.color.divider_color'), radius: 9 })
          .padding({ left: 10, right: 10 })
          .enterKeyType(EnterKeyType.Send)
          .enabled(this.isExample())
          .onChange((value: string): void => this.onCommandInput(value))
          .onSubmit((): void => this.executeCommand())
          .accessibilityText('终端命令')
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'return', iconSize: 20, color: $r('app.color.text_primary') })
        }
        .width(44)
        .height(44)
        .padding(0)
        .borderRadius(9)
        .backgroundColor($r('app.color.selected_background'))
        .enabled(this.isExample() && (this.activeTool()?.input.trim().length ?? 0) > 0)
        .opacity(this.isExample() && (this.activeTool()?.input.trim().length ?? 0) > 0 ? 1 : 0.45)
        .accessibilityText('执行命令')
        .onClick((): void => this.executeCommand())
      }
      .width('100%')
      .padding(8)
      .border({ width: { top: 1 }, color: $r('app.color.divider_color') })
    }
    .height('100%')
    .width('100%')
    }
  }

  @Builder
  private diffLine(value: string, added: boolean) {
    Text(value)
      .fontFamily('monospace')
      .fontSize(11)
      .lineHeight(19)
      .fontColor(added ? $r('app.color.success_color') : $r('app.color.error_color'))
      .width('100%')
      .padding({ left: 8, right: 6, top: 3, bottom: 3 })
  }

  @Builder
  private diffContent() {
    if (!this.isExample()) {
      this.emptyView('diff', '还没有文件改动', '连接远程 Agent 后，任务产生的真实改动会显示在这里。')
    } else if (this.task.id !== 'demo-auth') {
      this.emptyView('diff', '当前任务没有改动', '文件改动跟随当前任务。切换到“修复登录后的重定向”可查看示例改动。')
    } else {
      Column() {
        Scroll() {
          Column({ space: 8 }) {
            Row() {
              Text('2 个文件').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
              Text('+18 −4').fontSize(12).fontColor($r('app.color.success_color'))
            }.width('100%').padding({ left: 2, right: 2, top: 2, bottom: 2 })
            Column() {
              Text('src/auth/callback.ts')
                .fontSize(11).fontFamily('monospace').fontColor($r('app.color.text_primary'))
                .width('100%').padding(8).backgroundColor($r('app.color.raised_background'))
              this.diffLine('− return "/dashboard";', false)
              this.diffLine('+ const next = params.get("next");', true)
              this.diffLine('+ return resolveRedirect(next);', true)
            }.width('100%').border({ width: 1, color: $r('app.color.divider_color'), radius: 7 }).clip(true)
            Column() {
              Text('tests/auth-redirect.test.ts')
                .fontSize(11).fontFamily('monospace').fontColor($r('app.color.text_primary'))
                .width('100%').padding(8).backgroundColor($r('app.color.raised_background'))
              this.diffLine('+ it("保留站内目标地址", () => {', true)
              this.diffLine('+   expect(resolveRedirect("/projects"))', true)
              this.diffLine('+     .toBe("/projects");', true)
              this.diffLine('+ });', true)
            }.width('100%').border({ width: 1, color: $r('app.color.divider_color'), radius: 7 }).clip(true)
            Text('示例改动摘要 · 未读取远程文件')
              .fontSize(10).fontColor($r('app.color.text_muted')).width('100%')
          }.width('100%').padding(8)
        }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
        Row({ space: 6 }) {
          Button(this.task.reviewed ? '已查看' : '标记已查看', { type: ButtonType.Normal })
            .layoutWeight(1).height(44).fontSize(12).borderRadius(7)
            .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.selected_background'))
            .enabled(!this.task.reviewed).onClick((): void => this.onReview())
          Button('请 Agent 调整', { type: ButtonType.Normal })
            .layoutWeight(1).height(44).fontSize(12).borderRadius(7)
            .fontColor($r('app.color.text_secondary')).backgroundColor($r('app.color.raised_background'))
            .onClick((): void => this.onRequestChange())
        }.width('100%').padding(8).border({ width: { top: 1 }, color: $r('app.color.divider_color') })
      }.width('100%').height('100%')
    }
  }

  @Builder
  private commitRow(index: number, title: string, description: string, branch: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 9 }) {
        Text(index === 0 ? '●\n│' : index === 3 ? '●' : '●\n│')
          .fontFamily('monospace').fontSize(17).lineHeight(21)
          .fontColor(index === this.selectedCommit ? $r('app.color.text_primary') : $r('app.color.text_muted'))
          .width(18).alignSelf(ItemAlign.Start)
        Column({ space: 4 }) {
          if (branch.length > 0) {
            Text(branch).fontSize(10).fontColor($r('app.color.text_secondary'))
              .padding({ left: 5, right: 5, top: 2, bottom: 2 })
              .borderRadius(4).backgroundColor($r('app.color.raised_background'))
          }
          Text(title).fontSize(12).fontColor($r('app.color.text_primary')).maxLines(2)
          Text(description).fontSize(10).fontColor($r('app.color.text_muted')).maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').alignItems(VerticalAlign.Top)
    }
    .padding(8).width('100%').constraintSize({ minHeight: 62 }).borderRadius(6)
    .backgroundColor(index === this.selectedCommit ? $r('app.color.selected_background') : Color.Transparent)
    .onClick((): void => { this.selectedCommit = index; })
  }

  @Builder
  private gitContent() {
    if (!this.isExample()) {
      this.emptyView('git', 'Git 历史待接入', '连接远程仓库后，在这里浏览分支和提交记录。')
    } else {
      Scroll() {
        Column({ space: 2 }) {
          Text('示例仓库 · main').fontSize(11).fontColor($r('app.color.text_muted'))
            .width('100%').padding({ left: 8, bottom: 6 })
          this.commitRow(0, '修复登录后的重定向', 'e3a29c1 · 你 · 刚刚', 'fix/auth-redirect')
          this.commitRow(1, '补充登录状态检查', 'b741af2 · hanbing · 2 小时前', 'main')
          this.commitRow(2, '整理认证模块', 'a2cf930 · hanbing · 昨天', '')
          this.commitRow(3, '初始化工作区', '81fa201 · hanbing · 昨天', '')
          Column({ space: 5 }) {
            Text(this.selectedCommit === 0 ? '2 个文件 · +18 −4' : '示例提交详情')
              .fontSize(12).fontColor($r('app.color.text_primary'))
            Text('这是用于体验交互的示例历史，未读取远程 Git 数据。')
              .fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted'))
            if (this.selectedCommit === 0) {
              Button('查看改动', { type: ButtonType.Normal })
                .height(44).fontSize(12).fontColor($r('app.color.text_primary'))
                .backgroundColor($r('app.color.raised_background')).borderRadius(6)
                .onClick((): void => this.onAdd('diff'))
            }
          }.width('100%').alignItems(HorizontalAlign.Start).padding(9)
            .margin({ top: 8 }).border({ width: { top: 1 }, color: $r('app.color.divider_color') })
        }.padding(8).width('100%')
      }.height('100%').width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
    }
  }

  @Builder
  private folderRow(label: string, depth: number, expanded: boolean, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: expanded ? 'chevron-down' : 'chevron-right', iconSize: 13, color: $r('app.color.text_muted') })
        WorkbenchIcon({ name: 'folder', iconSize: 16, color: $r('app.color.text_secondary') })
        Text(label).fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
      }.width('100%')
    }
    .width('100%').height(44).padding({ left: 8 + depth * 14, right: 8 }).borderRadius(5)
    .backgroundColor(Color.Transparent).onClick(action)
    .accessibilityText(`${expanded ? '收起' : '展开'} ${label}`)
  }

  @Builder
  private fileRow(label: string, path: string, depth: number, state: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: 'file', iconSize: 15, color: $r('app.color.text_muted') })
        Text(label).fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (state.length > 0) {
          Text(state).fontSize(10).fontColor($r('app.color.success_color'))
        }
      }.width('100%')
    }
    .width('100%').height(44).padding({ left: 27 + depth * 14, right: 8 }).borderRadius(5)
    .backgroundColor(Color.Transparent)
    .onClick((): void => { this.selectedFile = path; })
  }

  @Builder
  private filePreview(path: string, canGoBack: boolean) {
    Column() {
      Row({ space: 6 }) {
        if (canGoBack) {
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'chevron-left', iconSize: 17, color: $r('app.color.text_secondary') })
          }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText('返回文件树').onClick((): void => { this.selectedFile = ''; })
        }
        Text(path).fontFamily('monospace').fontSize(11).fontColor($r('app.color.text_secondary'))
          .layoutWeight(1).maxLines(2)
      }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: canGoBack ? 0 : 8, right: 8 })
        .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      CodePreviewPane({ path, source: this.fileText(path), notice: '示例文件 · 只读' })
        .layoutWeight(1).width('100%')
    }.width('100%').height('100%')
  }

  @Builder
  private treeContent() {
    if (!this.isExample()) {
      this.emptyView('tree', '文件浏览待接入', '连接远程文件服务后，在这里浏览项目目录和文件。')
    } else if (this.selectedFile.length > 0) {
      this.filePreview(this.selectedFile, true)
    } else {
      Scroll() {
        Column() {
          Text(this.workspace.directory).fontFamily('monospace').fontSize(10)
            .fontColor($r('app.color.text_muted')).width('100%').padding(8)
          this.folderRow('src', 0, this.srcExpanded, (): void => { this.srcExpanded = !this.srcExpanded; })
          if (this.srcExpanded) {
            this.folderRow('auth', 1, this.authExpanded, (): void => { this.authExpanded = !this.authExpanded; })
            if (this.authExpanded) {
              this.fileRow('callback.ts', 'src/auth/callback.ts', 2, 'M')
            }
          }
          this.folderRow('tests', 0, this.testsExpanded, (): void => { this.testsExpanded = !this.testsExpanded; })
          if (this.testsExpanded) {
            this.fileRow('auth-redirect.test.ts', 'tests/auth-redirect.test.ts', 1, 'A')
          }
          this.fileRow('package.json', 'package.json', 0, '')
          this.fileRow('README.md', 'README.md', 0, '')
        }.width('100%').padding(4)
      }.width('100%').height('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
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
      .onClick((): void => this.onSelect(tab.id))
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
        .accessibilityText(this.railCollapsed ? '展开标签名称' : '收起标签名称')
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
          WorkbenchIcon({ name: 'plus', iconSize: 19, color: $r('app.color.text_secondary') })
          if (!this.railCollapsed) {
            Text('新建').fontSize(11).fontColor($r('app.color.text_secondary'))
          }
        }
      }.width('100%').height(44).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
        .accessibilityText('新建工具标签').bindMenu(this.addMenu)
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: 'more', iconSize: 19, color: $r('app.color.text_secondary') })
          if (!this.railCollapsed) {
            Text('更多').fontSize(11).fontColor($r('app.color.text_secondary'))
          }
        }
      }.width('100%').height(44).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
        .accessibilityText('工具标签选项').bindMenu(this.optionsMenu)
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
            this.diffContent()
          } else if (this.activeKind() === 'git') {
            this.gitContent()
          } else if (this.activeKind() === 'tree') {
            this.treeContent()
          } else if (this.isExample()) {
            this.filePreview(this.activeTool()?.filePath || 'README.md', false)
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
