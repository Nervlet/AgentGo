import { AgentRuntime } from '../../../core/agent/AgentRuntime';
import { AgentGitPreview, AgentWorkspace, AgentWorkspaceInfo } from '../../../core/agent/AgentProtocol';
import { workspacePhase } from '../../../core/agent/AgentWorkspace';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

@Component
export struct SessionWorktreePanel {
  @Prop taskId: string = '';
  @Prop workspace?: AgentWorkspace;
  @Prop connected: boolean = false;
  @Prop running: boolean = false;
  @Prop configurable: boolean = false;
  onClose: () => void = () => {};
  onConnect: () => void = () => {};
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private info: AgentWorkspaceInfo | undefined = undefined;
  @State private preview: AgentGitPreview | undefined = undefined;
  @State private ignoreText: string = '';
  @State private selected: string[] = [];
  @State private autoMerge: boolean = true;
  private alive: boolean = true;

  aboutToAppear(): void { this.autoMerge = this.workspace?.autoMerge ?? true; if (this.connected && !this.running) this.inspect(); }
  aboutToDisappear(): void { this.alive = false; }
  private async inspect(): Promise<void> {
    this.busy = true; this.error = '';
    try {
      const result = await AgentRuntime.manager().workspaceRequest(this.taskId, 'workspace.inspect');
      if (this.alive) this.info = result.workspaceInfo;
    } catch (error) { if (this.alive) this.error = (error as Error).message; }
    finally { if (this.alive) this.busy = false; }
  }
  private async previewGit(): Promise<void> {
    this.busy = true; this.error = '';
    try {
      const result = await AgentRuntime.manager().workspaceRequest(this.taskId, 'workspace.previewGit',
        this.preview ? { ignoreText: this.ignoreText } : {});
      if (!result.gitPreview) throw new Error('未能读取文件预览');
      if (this.alive) {
        this.preview = result.gitPreview; this.ignoreText = result.gitPreview.ignoreText;
        this.selected = this.selected.filter((file: string) => result.gitPreview!.files.includes(file));
      }
    } catch (error) { if (this.alive) this.error = (error as Error).message; }
    finally { if (this.alive) this.busy = false; }
  }
  private async configure(): Promise<void> {
    this.busy = true; this.error = '';
    try {
      await AgentRuntime.manager().workspaceRequest(this.taskId, 'workspace.configure', { workspaceMode: 'worktree', autoMerge: this.autoMerge });
      if (this.alive) this.onClose();
    } catch (error) { if (this.alive) this.error = (error as Error).message; }
    finally { if (this.alive) this.busy = false; }
  }
  private async initialize(): Promise<void> {
    if (!this.preview || this.ignoreText !== this.preview.ignoreText) { this.error = '忽略规则已修改，请先刷新文件预览'; return; }
    this.busy = true; this.error = '';
    try {
      const result = await AgentRuntime.manager().workspaceRequest(this.taskId, 'workspace.initializeGit',
        { files: this.selected, ignoreText: this.ignoreText, revision: this.preview.revision });
      if (this.alive) { this.info = result.workspaceInfo; this.preview = undefined; }
    } catch (error) { if (this.alive) this.error = (error as Error).message; }
    finally { if (this.alive) this.busy = false; }
  }
  private async action(kind: 'integrate' | 'revert'): Promise<void> {
    this.busy = true; this.error = '';
    try {
      await AgentRuntime.manager().workspaceAction(this.taskId, kind);
      if (this.alive) this.onClose();
    } catch (error) { if (this.alive) this.error = (error as Error).message; }
    finally { if (this.alive) this.busy = false; }
  }
  private canOperate(): boolean { return this.connected && !this.busy && !this.running; }
  @Builder private hint(value: string) {
    Text(value).fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
      .fontColor($r('app.color.text_secondary')).width('100%')
  }
  build() {
    Scroll() {
      Column({ space: ComponentMetrics.spaceMd }) {
        if (this.workspace) {
          this.hint(workspacePhase(this.workspace) + ' · ' + this.workspace.targetBranch)
          if (['attention', 'queued'].includes(this.workspace.state)) this.hint(this.workspace.message)
          Text(this.workspace.root).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).copyOption(CopyOptions.LocalDevice).width('100%')
        } else {
          this.hint('为这次任务创建独立目录，多个会话可以同时修改同一项目。工作区从当前提交创建，未提交的修改不会复制。')
          if (!this.configurable) this.hint('此会话已有消息或附件，请在新的空白会话中创建 Worktree。')
          else if (this.info?.git) this.hint('合入目标：' + (this.info.branch || '尚未选择分支') + (this.info.dirty ? '。目标目录有未提交修改，合入时会等待。' : ''))
        }
        if (!this.connected) {
          Button('连接远端后设置').height(ComponentMetrics.touchSize).onClick(() => { this.onClose(); this.onConnect(); })
        } else if (this.running) this.hint('任务运行中。结束后可修改设置或撤销合入。')
        if (this.workspace || (this.configurable && this.info?.git && !!this.info.head && !!this.info.branch)) {
          Row({ space: ComponentMetrics.spaceMd }) {
            Text('任务完成后自动合入').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.autoMerge }).enabled(this.canOperate()).accessibilityText('任务完成后自动合入')
              .onChange((value: boolean) => this.autoMerge = value)
          }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
          this.hint('通过验证后合入目标分支；冲突先尝试自动修复，需要你决定时保留成果。不会自动推送。')
          Button(this.workspace ? '保存设置' : '创建独立 Worktree').id('worktree-configure').height(ComponentMetrics.touchSize)
            .enabled(this.canOperate()).onClick(() => this.configure())
        }
        if (!this.workspace && this.configurable && this.info?.git && (!this.info.head || !this.info.branch)) {
          this.hint('请先在项目中建立首次提交并选择目标分支。')
        }
        if (!this.workspace && this.configurable && this.info && !this.info.git) {
          this.hint('当前目录尚未启用 Git。先查看文件和忽略规则，再确认首次提交。')
          Button(this.preview ? '刷新文件预览' : '查看启用 Git 的文件').height(ComponentMetrics.touchSize).enabled(this.canOperate()).onClick(() => this.previewGit())
          if (this.preview) {
            Text('忽略规则（.gitignore）').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
            TextArea({ text: this.ignoreText }).height(140).fontSize(ComponentMetrics.typeBody).enabled(this.canOperate())
              .onChange((value: string) => this.ignoreText = value)
            Text('选择首次提交的文件（' + this.selected.length + '/' + this.preview.files.length + '）')
              .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
            ForEach(this.preview.files, (file: string) => {
              Row({ space: ComponentMetrics.spaceSm }) {
                Checkbox({ name: file }).select(this.selected.includes(file)).enabled(this.canOperate()).accessibilityText(file)
                  .onChange((checked: boolean) => { this.selected = checked ? this.selected.concat([file]) : this.selected.filter((item: string) => item !== file); })
                Text(file).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary')).layoutWeight(1)
              }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
            }, (file: string) => file)
            this.hint('确认后将创建 Git 仓库，提交选中的文件和上述忽略规则。')
            Button('确认启用 Git 并首次提交').height(ComponentMetrics.touchSize)
              .enabled(this.canOperate() && this.selected.length > 0 && this.ignoreText === this.preview.ignoreText).onClick(() => this.initialize())
          }
        }
        if (this.workspace && ['review', 'attention'].includes(this.workspace.state)) {
          Button(this.workspace.state === 'review' ? '确认合入' : '重新验证并合入').height(ComponentMetrics.touchSize)
            .enabled(this.canOperate()).onClick(() => this.action('integrate'))
        }
        if (this.workspace?.lastCommit && this.workspace.lastAction !== 'revert') {
          this.hint('撤销会创建新的提交并重新验证，保留目标分支后续的修改。')
          Button('撤销上次合入').height(ComponentMetrics.touchSize).enabled(this.canOperate()).onClick(() => this.action('revert'))
        }
        if (this.busy) LoadingProgress().width(24).height(24)
        if (this.error) Text(this.error).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
        if (this.connected && (!this.info || !!this.error) && !this.busy && !this.running) Button('刷新状态').height(ComponentMetrics.touchSize).onClick(() => this.inspect())
      }.width('100%').padding(ComponentMetrics.pageInset).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').scrollBar(BarState.Auto)
  }
}
