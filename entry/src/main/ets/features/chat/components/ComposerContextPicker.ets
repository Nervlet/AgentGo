import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { GitBranchChoice, GitBranchChoices } from '../../workspace/service/WorkspaceService';

/** One anchored menu; choosing a machine only browses its projects until a project is selected. */
@Component
export struct ComposerContextPicker {
  @Prop @Watch('taskChanged') taskId: string = '';
  @Prop hostId: string = '';
  @Prop hostName: string = '';
  @Prop projectId: string = '';
  @Prop projectName: string = '';
  @Prop directory: string = '';
  @Prop globalSession: boolean = false;
  @Prop branch: string = '';
  @Prop worktree: boolean = false;
  onWorktree: () => void = () => {};
  @Prop hosts: HostProfile[] = [];
  @Prop projects: ProjectProfile[] = [];
  @Prop selectionEnabled: boolean = false;
  @Prop changing: boolean = false;
  @Prop @Watch('visibilityChanged') visible: boolean = true;
  @Prop availableWidth: number = 340;
  @Prop availableHeight: number = 700;
  onBeforeOpen: () => void = () => {};
  onProject: (taskId: string, projectId: string) => void = () => {};
  onGlobal: (taskId: string) => void = () => {};
  onNewProject: (taskId: string, hostId: string) => void = () => {};
  onNewHost: () => void = () => {};
  onDirectory: () => void = () => {};
  onBranches: (taskId: string) => Promise<GitBranchChoices> = async () => ({ currentRef: '', head: '', branches: [] });
  onBranch: (taskId: string, ref: string, currentRef: string, head: string) => Promise<void> = async () => {};
  @State private menu: string = '';
  @State private query: string = '';
  @State private browsingHostId: string = '';
  @State private choices: GitBranchChoices = { currentRef: '', head: '', branches: [] };
  @State private loading: boolean = false;
  @State private switching: boolean = false;
  @State private error: string = '';
  private request: number = 0;
  private alive: boolean = true;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void { this.alive = true; }
  aboutToDisappear(): void { this.alive = false; this.request++; }
  private taskChanged(): void { this.close(); this.switching = false; this.choices = { currentRef: '', head: '', branches: [] }; }
  private visibilityChanged(): void { if (!this.visible) this.close(); }
  private close(): void { this.menu = ''; this.query = ''; this.error = ''; this.loading = false; this.request++; }
  private open(kind: string): void {
    if (this.switching || this.changing) return;
    if (this.menu === kind) { this.close(); return; }
    this.onBeforeOpen(); this.request++; this.menu = kind; this.query = ''; this.error = ''; this.loading = false;
    this.browsingHostId = this.hostId;
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
    if (kind === 'branch') this.loadBranches();
  }
  private browse(hostId: string): void {
    if (!this.selectionEnabled) return;
    this.browsingHostId = hostId; this.query = ''; this.menu = 'project';
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
  }
  private matches(value: string): boolean { return value.toLowerCase().includes(this.query.trim().toLowerCase()); }
  private matchingHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile) => !host.removed && this.matches(host.name + ' ' + host.hostname)); }
  private matchingProjects(): ProjectProfile[] {
    return this.projects.filter((project: ProjectProfile) => project.locations[0]?.hostId === this.browsingHostId &&
      this.matches(project.name + ' ' + project.locations[0].directory));
  }
  private matchingBranches(): GitBranchChoice[] { return this.choices.branches.filter((branch: GitBranchChoice) => this.matches(branch.name)); }
  private hostLabel(): string { return this.hosts.find((host: HostProfile) => host.id === this.browsingHostId)?.name ?? this.hostName; }
  private menuWidth(): number { return Math.max(180, Math.min(360, this.availableWidth - 12)); }
  private listHeight(): number { return Math.max(88, Math.min(280, this.availableHeight * 0.42)); }
  private async loadBranches(): Promise<void> {
    const taskId = this.taskId, request = ++this.request;
    this.loading = true; this.error = ''; this.choices = { currentRef: '', head: '', branches: [] };
    try {
      const choices = await this.onBranches(taskId);
      if (this.alive && this.taskId === taskId && this.request === request) this.choices = choices;
    } catch (error) {
      if (this.alive && this.taskId === taskId && this.request === request) this.error = (error as Error).message;
    } finally { if (this.alive && this.taskId === taskId && this.request === request) this.loading = false; }
  }
  private async selectBranch(branch: GitBranchChoice): Promise<void> {
    if (!this.selectionEnabled || this.loading || this.switching || this.changing) return;
    if (branch.ref === this.choices.currentRef) { this.close(); return; }
    const taskId = this.taskId, request = ++this.request;
    this.switching = true; this.error = '';
    try {
      await this.onBranch(taskId, branch.ref, this.choices.currentRef, this.choices.head);
      if (this.alive && this.taskId === taskId && this.request === request) this.close();
    } catch (error) {
      if (this.alive && this.taskId === taskId && this.request === request) this.error = (error as Error).message;
    } finally { if (this.alive && this.taskId === taskId) this.switching = false; }
  }

  @Builder private option(icon: string, title: string, subtitle: string, selected: boolean, enabled: boolean, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 9 }) {
        WorkbenchIcon({ name: icon, iconSize: 17, strokeWidth: 1.4 })
        Column({ space: 3 }) {
          Text(title).fontSize(13).fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          if (subtitle) Text(subtitle).fontSize(11).fontColor($r('app.color.text_muted')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).ellipsisMode(EllipsisMode.CENTER).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (selected) WorkbenchIcon({ name: 'check', iconSize: 16, strokeWidth: 1.4 })
      }.width('100%')
    }.width('100%').height(subtitle ? 54 : 44).padding({ left: 10, right: 10 }).borderRadius(12)
      .backgroundColor(selected ? $r('app.color.component_highlight') : Color.Transparent)
      .enabled(enabled).accessibilityText(title + (subtitle ? '，' + subtitle : '') + (selected ? '，已选中' : ''))
      .onClick(action)
  }
  @Builder private hint(text: string) {
    Text(text).fontSize(12).lineHeight(18).fontColor($r('app.color.text_muted')).width('100%').padding(10)
  }
  @Builder private menuBody() {
    Column({ space: 4 }) {
      if (this.menu === 'project' && this.browsingHostId) {
        Text(this.hostLabel() + ' · Project').fontSize(11).fontColor($r('app.color.text_muted'))
          .width('100%').padding({ left: 10, right: 10, top: 6 }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'search', iconSize: 17, strokeWidth: 1.4 })
        TextInput({ text: this.query, placeholder: this.menu === 'machine' ? '搜索 SSH 机器' : this.menu === 'project' ? '搜索 Project' : '搜索 Git 分支' })
          .layoutWeight(1).height(44).padding({ left: 0, right: 0 }).fontSize(13).fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_muted')).backgroundColor(Color.Transparent)
          .enabled(!this.switching).onChange((value: string) => this.query = value)
      }.width('100%').padding({ left: 10, right: 10 })
      Divider().strokeWidth(0.5).color($r('app.color.component_border')).margin({ bottom: 3 })
      Scroll(this.scroller) {
        Column({ space: 2 }) {
          if (this.menu === 'machine') {
            ForEach(this.matchingHosts(), (host: HostProfile) => {
              this.option('server', host.name, host.username + '@' + host.hostname, host.id === this.hostId && !this.globalSession,
                this.selectionEnabled, () => this.browse(host.id))
            }, (host: HostProfile) => host.id)
            if (this.matches('手机 全局会话')) this.option('phone', '手机', '全局会话 · 不绑定 SSH 和项目', this.globalSession,
              this.selectionEnabled, () => { this.close(); this.onGlobal(this.taskId); })
            if (!this.matchingHosts().length && !this.matches('手机 全局会话')) this.hint('没有匹配的机器')
          } else if (this.menu === 'project') {
            ForEach(this.matchingProjects(), (project: ProjectProfile) => {
              this.option('folder', project.name, project.id === this.projectId ? this.directory : project.locations[0].directory,
                project.id === this.projectId, this.selectionEnabled, () => { this.close(); this.onProject(this.taskId, project.id); })
            }, (project: ProjectProfile) => project.id)
            if (!this.browsingHostId) this.hint('全局会话在手机执行，不绑定项目。选择 SSH 机器后即可选择 Project。')
            else if (!this.matchingProjects().length) this.hint(this.query ? '没有匹配的项目' : '这台机器还没有项目')
          } else if (this.menu === 'branch') {
            if (this.loading || this.switching) {
              Row({ space: 8 }) {
                LoadingProgress().width(16).height(16)
                Text(this.switching ? '正在切换分支…' : '读取分支…').fontSize(12).fontColor($r('app.color.text_secondary'))
              }.width('100%').height(52).justifyContent(FlexAlign.Center)
            } else {
              ForEach(this.matchingBranches(), (branch: GitBranchChoice) => {
                this.option('git', branch.name, branch.remote ? '远程分支 · 创建本地跟踪分支' : '', branch.ref === this.choices.currentRef,
                  this.selectionEnabled && !this.worktree, () => this.selectBranch(branch))
              }, (branch: GitBranchChoice) => branch.ref)
              if (!this.error && !this.matchingBranches().length) this.hint(this.query ? '没有匹配的分支' : '暂无可切换分支，请先创建首次提交')
            }
            if (this.error) this.hint(this.error)
          }
        }.width('100%')
      }.width('100%').constraintSize({ maxHeight: this.listHeight() }).scrollBar(BarState.Auto)
      Divider().strokeWidth(0.5).color($r('app.color.component_border')).margin({ top: 3 })
      if (this.menu === 'machine' && this.selectionEnabled) {
        this.option('plus', '添加 SSH 机器', '', false, true, () => { this.close(); this.onNewHost(); })
      } else if (this.menu === 'project') {
        if (this.selectionEnabled && this.browsingHostId) this.option('plus', '新建 Project', '', false, true,
          () => { const hostId = this.browsingHostId; this.close(); this.onNewProject(this.taskId, hostId); })
        if (this.projectId && this.browsingHostId === this.hostId) this.option('copy', '查看或复制工作目录', this.directory, false, true,
          () => { this.close(); this.onDirectory(); })
        if (!this.browsingHostId && this.selectionEnabled) this.option('server', '选择 SSH 机器', '', false, true, () => this.open('machine'))
      } else if (this.menu === 'branch') {
        Row({ space: 4 }) {
          Text(this.worktree ? '独立工作区的分支由当前会话管理。' : '分支属于项目目录，同目录的会话会共用。').fontSize(11).lineHeight(16).fontColor($r('app.color.text_muted')).layoutWeight(1)
          Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'refresh', iconSize: 16, strokeWidth: 1.4 }) }
            .width(44).height(44).padding(0).backgroundColor(Color.Transparent).enabled(!this.loading && !this.switching)
            .accessibilityText('刷新分支').onClick(() => this.loadBranches())
        }.width('100%').padding({ left: 10 })
      }
      if (!this.selectionEnabled && !this.changing) this.hint('会话环境已固定，可在新会话中切换。')
    }.width('100%').padding(6).borderRadius(18).backgroundColor($r('app.color.component_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
      .shadow({ radius: 16, color: $r('app.color.component_shadow'), offsetY: 4 })
  }
  private pillIcon(kind: string): string {
    return kind === 'machine' ? (this.globalSession ? 'phone' : 'server') : kind === 'project' ? (this.globalSession ? 'chat' : 'folder') : 'git';
  }
  private pillLabel(kind: string): string {
    return kind === 'machine' ? (this.globalSession ? '手机' : this.hostName) : kind === 'project' ? (this.globalSession ? '全局会话' : this.projectName) : this.branch;
  }
  private pillMaxWidth(kind: string): number {
    const width = Math.max(132, this.availableWidth - (this.showWorktree() ? 116 : 12));
    const hasBranch = !this.globalSession && !!this.branch;
    const share = kind === 'machine' ? (hasBranch ? 0.35 : 0.4) : kind === 'project' ? (hasBranch ? 0.4 : 0.6) : 0.25;
    return Math.max(44, Math.min(kind === 'project' ? 320 : 200, width * share));
  }
  private showWorktree(): boolean { return !this.globalSession && !!this.hostId && !!this.projectId; }
  private openWorktree(): void {
    if (this.changing) return;
    this.close(); this.onBeforeOpen(); this.onWorktree();
  }
  // Read reactive props inside the builder; value parameters would retain the initial session's labels.
  @Builder private pill(kind: string) {
    Row({ space: 5 }) {
      WorkbenchIcon({ name: this.pillIcon(kind), iconSize: 14, strokeWidth: 1.4 })
      Text(this.pillLabel(kind)).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
    }.constraintSize({ maxWidth: this.pillMaxWidth(kind) }).height(30).padding({ left: 7, right: 7 }).borderRadius(15)
      .backgroundColor(this.menu === kind ? $r('app.color.component_highlight') : Color.Transparent)
  }
  build() {
    Row({ space: 2 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('machine') }
        .id('composer-machine').height(44).constraintSize({ minWidth: 44, maxWidth: this.pillMaxWidth('machine') }).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText('选择 SSH 机器：' + (this.globalSession ? '手机' : this.hostName)).enabled(!this.changing).onClick(() => this.open('machine'))
      Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('project') }
        .id('composer-project').height(44).constraintSize({ minWidth: 44, maxWidth: this.pillMaxWidth('project') }).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText('选择 Project：' + this.projectName + '，' + this.directory).enabled(!this.changing).onClick(() => this.open('project'))
      if (!this.globalSession && this.branch) {
        Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('branch') }
          .id('composer-branch').height(44).constraintSize({ minWidth: 44, maxWidth: this.pillMaxWidth('branch') }).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('选择 Git 分支：' + this.branch).enabled(!this.changing).onClick(() => this.open('branch'))
      }
      if (this.showWorktree()) {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 6 }) {
            Checkbox({ name: 'composer-worktree-state' }).select(this.worktree).width(16).height(16).margin(0)
              .focusable(false).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
            Text('Worktree').fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          }.width('100%').padding({ left: 7, right: 7 }).hitTestBehavior(HitTestMode.None)
        }.id('composer-worktree').width(104).height(ComponentMetrics.touchSize).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.worktree ? 'Worktree，已启用，查看设置' : 'Worktree，未启用，设置独立工作区')
          .enabled(!this.changing).onClick(() => this.openWorktree())
      }
    }.id('composer-context').width('100%').height(44)
      .bindPopup(this.menu !== '', { builder: this.menuBody, placement: Placement.TopLeft, width: this.menuWidth(),
        popupColor: Color.Transparent, enableArrow: false, radius: 18, targetSpace: 4, autoCancel: true, focusable: true,
        onStateChange: (event) => { if (!event.isVisible) this.close(); } })
  }
}
