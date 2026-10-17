import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { GitBranchChoice, GitBranchChoices } from '../../workspace/service/WorkspaceService';

/** One anchored menu; choosing a machine only browses its projects until a project is selected. */
@Component
export struct ComposerContextPicker {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('taskChanged') taskId: string = '';
  @Prop hostId: string = '';
  @Prop hostName: string = '';
  @Prop projectId: string = '';
  @Prop projectName: string = '';
  @Prop directory: string = '';
  @Prop globalSession: boolean = false;
  @Prop branch: string = '';
  @Prop worktree: boolean = false;
  onWorktree: (taskId: string, enabled: boolean) => Promise<void> = async () => {};
  @State private worktreeChanging: boolean = false;
  @State private worktreeError: string = '';
  private worktreeRequest: number = 0;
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
  aboutToDisappear(): void { this.alive = false; this.request++; this.worktreeRequest++; }
  private taskChanged(): void { this.worktreeRequest++; this.worktreeChanging = false; this.worktreeError = ''; this.close(); this.switching = false; this.choices = { currentRef: '', head: '', branches: [] }; }
  private visibilityChanged(): void { if (!this.visible) this.close(); }
  private close(): void { this.menu = ''; this.query = ''; this.error = ''; this.loading = false; this.request++; }
  private open(kind: string): void {
    if (this.switching || this.changing || this.worktreeChanging) return;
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
      .enabled(enabled).accessibilityText(title + (subtitle ? ', ' + subtitle : '') + (selected ? this.localized($r('app.string.chat_selected')) : ''))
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
        TextInput({ text: this.query, placeholder: this.menu === 'machine' ? this.localized($r('app.string.chat_search_ssh_hosts')) : this.menu === 'project' ? this.localized($r('app.string.chat_search_projects')) : this.localized($r('app.string.chat_search_git_branches')) })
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
            if (this.matches(this.localized($r('app.string.chat_phone_global_chat')))) this.option('phone', this.localized($r('app.string.chat_phone')), this.localized($r('app.string.chat_global_chat_no_ssh_host_or_project')), this.globalSession,
              this.selectionEnabled, () => { this.close(); this.onGlobal(this.taskId); })
            if (!this.matchingHosts().length && !this.matches(this.localized($r('app.string.chat_phone_global_chat')))) this.hint(this.localized($r('app.string.chat_no_matching_hosts')))
          } else if (this.menu === 'project') {
            ForEach(this.matchingProjects(), (project: ProjectProfile) => {
              this.option('folder', project.name, project.id === this.projectId ? this.directory : project.locations[0].directory,
                project.id === this.projectId, this.selectionEnabled, () => { this.close(); this.onProject(this.taskId, project.id); })
            }, (project: ProjectProfile) => project.id)
            if (!this.browsingHostId) this.hint(this.localized($r('app.string.chat_global_chats_run_on_your_phone_without_a_project_choose_an_ssh_ho')))
            else if (!this.matchingProjects().length) this.hint(this.query ? this.localized($r('app.string.chat_no_matching_projects')) : this.localized($r('app.string.chat_no_projects_on_this_host_yet')))
          } else if (this.menu === 'branch') {
            if (this.loading || this.switching) {
              Row({ space: 8 }) {
                LoadingProgress().width(16).height(16)
                Text(this.switching ? this.localized($r('app.string.chat_switching_branch')) : this.localized($r('app.string.chat_loading_branches'))).fontSize(12).fontColor($r('app.color.text_secondary'))
              }.width('100%').height(52).justifyContent(FlexAlign.Center)
            } else {
              ForEach(this.matchingBranches(), (branch: GitBranchChoice) => {
                this.option('git', branch.name, branch.remote ? this.localized($r('app.string.chat_remote_branch_create_a_local_tracking_branch')) : '', branch.ref === this.choices.currentRef,
                  this.selectionEnabled && !this.worktree, () => this.selectBranch(branch))
              }, (branch: GitBranchChoice) => branch.ref)
              if (!this.error && !this.matchingBranches().length) this.hint(this.query ? this.localized($r('app.string.chat_no_matching_branches')) : this.localized($r('app.string.chat_create_an_initial_commit_to_switch_branches')))
            }
            if (this.error) this.hint(this.error)
          }
        }.width('100%')
      }.width('100%').constraintSize({ maxHeight: this.listHeight() }).scrollBar(BarState.Auto)
      Divider().strokeWidth(0.5).color($r('app.color.component_border')).margin({ top: 3 })
      if (this.menu === 'machine' && this.selectionEnabled) {
        this.option('plus', this.localized($r('app.string.chat_add_ssh_host')), '', false, true, () => { this.close(); this.onNewHost(); })
      } else if (this.menu === 'project') {
        if (this.selectionEnabled && this.browsingHostId) this.option('plus', this.localized($r('app.string.chat_new_project')), '', false, true,
          () => { const hostId = this.browsingHostId; this.close(); this.onNewProject(this.taskId, hostId); })
        if (this.projectId && this.browsingHostId === this.hostId) this.option('copy', this.localized($r('app.string.chat_view_or_copy_working_directory')), this.directory, false, true,
          () => { this.close(); this.onDirectory(); })
        if (!this.browsingHostId && this.selectionEnabled) this.option('server', this.localized($r('app.string.chat_choose_ssh_host')), '', false, true, () => this.open('machine'))
      } else if (this.menu === 'branch') {
        Row({ space: 4 }) {
          Text(this.worktree ? this.localized($r('app.string.chat_this_chat_manages_the_branch_of_its_isolated_workspace')) : this.localized($r('app.string.chat_branches_belong_to_the_project_directory_and_are_shared_by_chats_'))).fontSize(11).lineHeight(16).fontColor($r('app.color.text_muted')).layoutWeight(1)
          Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'refresh', iconSize: 16, strokeWidth: 1.4 }) }
            .width(44).height(44).padding(0).backgroundColor(Color.Transparent).enabled(!this.loading && !this.switching)
            .accessibilityText(this.localized($r('app.string.chat_refresh_branches'))).onClick(() => this.loadBranches())
        }.width('100%').padding({ left: 10 })
      }
      if (!this.selectionEnabled && !this.changing) this.hint(this.localized($r('app.string.chat_this_chat_s_environment_is_fixed_start_a_new_chat_to_switch_envir')))
    }.width('100%').padding(6).borderRadius(18).backgroundColor($r('app.color.component_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
      .shadow({ radius: 16, color: $r('app.color.component_shadow'), offsetY: 4 })
  }
  private pillIcon(kind: string): string {
    return kind === 'machine' ? (this.globalSession ? 'phone' : 'server') : kind === 'project' ? (this.globalSession ? 'chat' : 'folder') : 'git';
  }
  private pillLabel(kind: string): string {
    return kind === 'machine' ? (this.globalSession ? this.localized($r('app.string.chat_phone')) : this.hostName) : kind === 'project' ? (this.globalSession ? this.localized($r('app.string.chat_global_chat')) : this.projectName) : this.branch;
  }
  private pillMaxWidth(kind: string): number {
    const width = Math.max(132, this.availableWidth - (this.showWorktree() ? 116 : 12));
    const hasBranch = !this.globalSession && !!this.branch;
    const share = kind === 'machine' ? (hasBranch ? 0.35 : 0.4) : kind === 'project' ? (hasBranch ? 0.4 : 0.6) : 0.25;
    return Math.max(44, Math.min(kind === 'project' ? 320 : 200, width * share));
  }
  private showWorktree(): boolean { return !this.globalSession && !!this.hostId && !!this.projectId; }
  private canToggleWorktree(): boolean {
    return this.showWorktree() &&
      !this.changing && !this.switching && !this.worktreeChanging;
  }
  private async toggleWorktree(): Promise<void> {
    if (!this.canToggleWorktree()) return;
    const taskId = this.taskId, request = ++this.worktreeRequest;
    this.close(); this.onBeforeOpen(); this.worktreeChanging = true; this.worktreeError = '';
    try {
      await this.onWorktree(taskId, !this.worktree);
    } catch (error) {
      if (this.alive && this.taskId === taskId && request === this.worktreeRequest) this.worktreeError = (error as Error).message;
    } finally {
      if (this.alive && this.taskId === taskId && request === this.worktreeRequest) this.worktreeChanging = false;
    }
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
    Column({ space: 4 }) {
      Row({ space: 2 }) {
        Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('machine') }
          .id('composer-machine').height(44).constraintSize({ minWidth: 44, maxWidth: this.pillMaxWidth('machine') }).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.localized($r('app.string.chat_choose_host_label'), this.globalSession ? this.localized($r('app.string.chat_phone')) : this.hostName)).enabled(!this.changing).onClick(() => this.open('machine'))
        Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('project') }
          .id('composer-project').height(44).constraintSize({ minWidth: 44, maxWidth: this.pillMaxWidth('project') }).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.localized($r('app.string.chat_choose_project_label'), this.projectName, this.directory)).enabled(!this.changing).onClick(() => this.open('project'))
        if (!this.globalSession && this.branch) {
          Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('branch') }
            .id('composer-branch').height(44).constraintSize({ minWidth: 44, maxWidth: this.pillMaxWidth('branch') }).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText(this.localized($r('app.string.chat_choose_branch_label'), this.branch)).enabled(!this.changing).onClick(() => this.open('branch'))
        }
        if (this.showWorktree()) {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            Row({ space: 6 }) {
              if (this.worktreeChanging) {
                LoadingProgress().width(16).height(16)
              } else {
                Checkbox({ name: 'composer-worktree-state' }).select(this.worktree).width(16).height(16).margin(0)
                  .focusable(false).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
              }
              Text(this.localized($r('app.string.chat_isolated_workspace_label'))).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            }.width('100%').padding({ left: 7, right: 7 }).hitTestBehavior(HitTestMode.None)
          }.id('composer-worktree').width(104).height(ComponentMetrics.touchSize).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText(this.worktree ? this.localized($r('app.string.chat_disable_worktree')) : this.localized($r('app.string.chat_enable_worktree')))
            .enabled(this.canToggleWorktree()).onClick(() => this.toggleWorktree())
        }
      }.id('composer-context').width('100%').height(44)
        .bindPopup(this.menu !== '', { builder: this.menuBody, placement: Placement.TopLeft, width: this.menuWidth(),
          popupColor: Color.Transparent, enableArrow: false, radius: 18, targetSpace: 4, autoCancel: true, focusable: true,
          onStateChange: (event) => { if (!event.isVisible) this.close(); } })
      if (this.worktreeError) {
        Text(this.worktreeError).id('composer-worktree-error').fontSize(ComponentMetrics.typeCaption)
          .fontColor($r('app.color.error_color')).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
