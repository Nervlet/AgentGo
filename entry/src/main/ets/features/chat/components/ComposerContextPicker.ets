import { plainEscape } from '../../../shared/model/AppKeyboard';
import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { GitBranchChoice, GitBranchChoices } from '../../workspace/service/WorkspaceService';

/** One anchored menu; choosing a machine only browses its projects until a project is selected. */
@Component
export struct ComposerContextPicker {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('taskChanged') taskId: string = '';
  @Prop hostId: string = '';
  @Prop @Watch('syncConnectionProgress') connectionBusy: boolean = false;
  @State private connectionProgress: boolean = false;
  private connectionTimer: number = -1;
  private connectionRevision: number = 0;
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
  onBranches: (taskId: string) => Promise<GitBranchChoices> = async () => ({ currentRef: '', head: '', branches: [] });
  onBranch: (taskId: string, ref: string, currentRef: string, head: string) => Promise<void> = async () => {};
  @State private menu: string = '';
  @State private query: string = '';
  @State private browsingHostId: string = '';
  @State private choices: GitBranchChoices = { currentRef: '', head: '', branches: [] };
  @State private loading: boolean = false;
  @State private switching: boolean = false;
  @State private error: string = '';
  /** The tapped pill and why it is unavailable ('<kind>:fixed' or '<kind>:worktree'), shown inline. */
  @State private notice: string = '';
  private request: number = 0;
  private alive: boolean = true;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void { this.alive = true; this.syncConnectionProgress(); }
  aboutToDisappear(): void { this.alive = false; this.clearConnectionProgress(); this.request++; this.worktreeRequest++; }
  private taskChanged(): void { this.syncConnectionProgress(); this.worktreeRequest++; this.worktreeChanging = false; this.worktreeError = ''; this.close(); this.switching = false; this.choices = { currentRef: '', head: '', branches: [] }; }
  private visibilityChanged(): void { this.syncConnectionProgress(); if (!this.visible) this.close(); }
  private clearConnectionProgress(): void {
    this.connectionRevision++;
    if (this.connectionTimer !== -1) clearTimeout(this.connectionTimer);
    this.connectionTimer = -1; this.connectionProgress = false;
  }
  private syncConnectionProgress(): void {
    this.clearConnectionProgress();
    if (!this.alive || !this.visible || !this.connectionBusy) return;
    const revision = this.connectionRevision, taskId = this.taskId;
    this.connectionTimer = setTimeout((): void => {
      if (revision !== this.connectionRevision || !this.alive || !this.visible || !this.connectionBusy || taskId !== this.taskId) return;
      this.connectionTimer = -1; this.connectionProgress = true;
    }, 800);
  }
  private machineAccessibilityLabel(): string {
    const name = this.globalSession ? this.localized($r('app.string.chat_phone')) : this.hostName;
    return this.connectionProgress ? this.localized($r('app.string.chat_connecting_host_label'), name) :
      this.localized($r('app.string.chat_choose_host_label'), name);
  }
  private close(): void { this.menu = ''; this.query = ''; this.error = ''; this.notice = ''; this.loading = false; this.request++; }
  private noticeText(): string {
    return this.notice.endsWith(':worktree') ? this.localized($r('app.string.chat_this_chat_manages_the_branch_of_its_isolated_workspace'))
      : this.localized($r('app.string.chat_this_chat_s_environment_is_fixed_start_a_new_chat_to_switch_envir'));
  }
  private open(kind: string): void {
    if (this.switching || this.changing || this.worktreeChanging) return;
    if (this.menu === kind) { this.close(); return; }
    // An unavailable choice is explained inline beside the pills; tapping the same pill again dismisses the note.
    const blocked = !this.selectionEnabled ? 'fixed' : kind === 'branch' && this.worktree ? 'worktree' : '';
    if (blocked) { this.notice = this.notice === kind + ':' + blocked ? '' : kind + ':' + blocked; return; }
    if (kind === 'project' && !this.hostId) { this.open('machine'); return; }
    this.onBeforeOpen(); this.request++; this.menu = kind; this.query = ''; this.error = ''; this.notice = ''; this.loading = false;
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
  private menuWidth(): number { return Math.max(200, Math.min(320, this.availableWidth - 12)); }
  private listHeight(): number { return Math.max(88, Math.min(280, this.availableHeight * 0.42)); }
  private searchNeeded(): boolean {
    if (this.menu === 'machine') return this.hosts.length + 1 > 6;
    if (this.menu === 'project') return this.projects.length > 6;
    return this.choices.branches.length > 8;
  }
  private showSearch(): boolean { return this.searchNeeded() || !!this.query; }
  private searchPlaceholder(): Resource {
    return this.menu === 'machine' ? $r('app.string.chat_search_ssh_hosts')
      : this.menu === 'project' ? $r('app.string.chat_search_projects') : $r('app.string.chat_search_git_branches');
  }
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
    const taskId = this.taskId;
    const request = ++this.request;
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
      Row({ space: 10 }) {
        Stack() {
          WorkbenchIcon({ name: icon, iconSize: 16, strokeWidth: 1.4,
            color: selected ? this.accent : $r('app.color.text_secondary') })
        }.width(28).height(28).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor(selected ? this.accentBackground : $r('app.color.component_inset'))
        Column({ space: 2 }) {
          Text(title).fontSize(13).fontWeight(selected ? FontWeight.Medium : FontWeight.Regular)
            .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          if (subtitle) Text(subtitle).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (selected) WorkbenchIcon({ name: 'check', iconSize: 16, strokeWidth: 1.5, color: this.accent })
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: subtitle ? 50 : ComponentMetrics.touchSize }).padding({ left: 8, right: 10 })
      .borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(selected ? this.accentBackground : Color.Transparent)
      .enabled(enabled).opacity(enabled ? 1 : 0.45)
      .accessibilityText(title + (subtitle ? ', ' + subtitle : '') + (selected ? this.localized($r('app.string.chat_selected')) : ''))
      .onClick(action)
  }
  @Builder private hint(text: string, error: boolean = false) {
    Text(text).fontSize(ComponentMetrics.typeCaption).lineHeight(16).fontColor(error ? $r('app.color.error_color') : $r('app.color.text_muted'))
      .width('100%').padding({ left: 10, right: 10, top: 8, bottom: 8 })
  }
  @Builder private menuBody() {
    Column({ space: 0 }) {
      if (this.showSearch()) {
        Row({ space: 7 }) {
          WorkbenchIcon({ name: 'search', iconSize: 16, strokeWidth: 1.4, color: $r('app.color.text_muted') })
          TextInput({ text: this.query, placeholder: this.localized(this.searchPlaceholder()) })
            .layoutWeight(1).height(36).padding({ left: 0, right: 0 }).fontSize(13).fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_muted')).backgroundColor(Color.Transparent)
            .enabled(!this.switching).onChange((value: string) => this.query = value)
        }.width('100%').height(40).padding({ left: 8, right: 8 }).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_inset')).margin({ bottom: 4 })
      }
      Scroll(this.scroller) {
        Column({ space: 2 }) {
          if (this.menu === 'machine') {
            ForEach(this.matchingHosts(), (host: HostProfile) => {
              this.option('server', host.name, host.localEnvironment === 'hishell' ? this.localized($r('app.string.settings_hishell_title')) :
                this.hosts.length > 1 ? host.username + '@' + host.hostname : '',
                host.id === this.hostId && !this.globalSession, this.selectionEnabled, () => this.browse(host.id))
            }, (host: HostProfile) => host.id)
            if (this.matches(this.localized($r('app.string.chat_phone_global_chat')))) {
              this.option('device', this.localized($r('app.string.chat_phone')), '', this.globalSession,
                this.selectionEnabled, () => { this.close(); this.onGlobal(this.taskId); })
            }
            if (!this.matchingHosts().length && !this.matches(this.localized($r('app.string.chat_phone_global_chat')))) {
              this.hint(this.localized($r('app.string.chat_no_matching_hosts')))
            }
          } else if (this.menu === 'project') {
            ForEach(this.matchingProjects(), (project: ProjectProfile) => {
              this.option('folder', project.name, '', project.id === this.projectId, this.selectionEnabled,
                () => { this.close(); this.onProject(this.taskId, project.id); })
            }, (project: ProjectProfile) => project.id)
            if (!this.matchingProjects().length) {
              this.hint(this.query ? this.localized($r('app.string.chat_no_matching_projects')) : this.localized($r('app.string.chat_no_projects_on_this_host_yet')))
            }
          } else if (this.menu === 'branch') {
            if (this.loading || this.switching) {
              Row({ space: 8 }) {
                LoadingProgress().width(16).height(16)
                Text(this.switching ? this.localized($r('app.string.chat_switching_branch')) : this.localized($r('app.string.chat_loading_branches'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
              }.width('100%').constraintSize({ minHeight: 52 }).justifyContent(FlexAlign.Center)
            } else {
              ForEach(this.matchingBranches(), (branch: GitBranchChoice) => {
                this.option('git', branch.name, '', branch.ref === this.choices.currentRef,
                  this.selectionEnabled && !this.worktree, () => this.selectBranch(branch))
              }, (branch: GitBranchChoice) => branch.ref)
              if (!this.error && !this.matchingBranches().length) {
                this.hint(this.query ? this.localized($r('app.string.chat_no_matching_branches')) : this.localized($r('app.string.chat_create_an_initial_commit_to_switch_branches')))
              }
            }
          }
        }.width('100%')
      }.width('100%').constraintSize({ maxHeight: this.listHeight() }).scrollBar(BarState.Auto)
      if (this.menu === 'machine' && this.selectionEnabled) {
        Divider().strokeWidth(0.5).color($r('app.color.component_border')).margin({ top: 4, bottom: 4 })
        this.option('plus', this.localized($r('app.string.chat_add_ssh_host')), '', false, true,
          () => { this.close(); this.onNewHost(); })
      } else if (this.menu === 'project' && this.selectionEnabled && this.browsingHostId) {
        Divider().strokeWidth(0.5).color($r('app.color.component_border')).margin({ top: 4, bottom: 4 })
        this.option('plus', this.localized($r('app.string.chat_new_project')), '', false, true,
          () => { const hostId = this.browsingHostId; this.close(); this.onNewProject(this.taskId, hostId); })
      }
      if (this.error) this.hint(this.error, true)
    }.width('100%').padding(6).borderRadius(ComponentMetrics.popupRadius).backgroundColor($r('app.color.component_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
      .shadow({ radius: 14, color: $r('app.color.component_shadow'), offsetY: 3 })
      .onKeyPreIme((event: KeyEvent): boolean => this.handleEscape(event))
  }
  private handleEscape(event: KeyEvent): boolean {
    if (!this.menu || !plainEscape(event)) return false;
    if (event.type === KeyType.Down) this.close();
    return true;
  }
  private pillIcon(kind: string): string {
    return kind === 'machine' ? (this.globalSession ? 'device' : 'server') : kind === 'project' ? (this.globalSession ? 'globe' : 'folder') : 'branch';
  }
  private pillLabel(kind: string): string {
    return kind === 'machine' ? (this.globalSession ? this.localized($r('app.string.chat_phone')) : this.hostName) : kind === 'project' ? (this.globalSession ? this.localized($r('app.string.chat_global_chat')) : this.projectName) : this.branch;
  }
  private compactWorktree(): boolean { return this.availableWidth < 356; }
  private worktreeWidth(): number { return this.compactWorktree() ? ComponentMetrics.touchSize : 112; }

  private pillMaxWidth(kind: string): number {
    const count = !this.globalSession && this.branch ? 3 : 2;
    const gaps = (count - 1 + (this.showWorktree() ? 2 : 0)) * 6;
    const width = this.availableWidth - gaps - (this.showWorktree() ? this.worktreeWidth() : 0);
    const extra = Math.max(0, width - count * ComponentMetrics.touchSize);
    const share = kind === 'machine' ? (count === 3 ? 0.35 : 0.4) : kind === 'project' ? (count === 3 ? 0.4 : 0.6) : 0.25;
    return Math.min(kind === 'project' ? 320 : 200, ComponentMetrics.touchSize + extra * share);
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
      if (kind === 'machine' && this.connectionProgress) {
        LoadingProgress().id('composer-connection-progress').width(14).height(14).color($r('app.color.text_secondary'))
      } else {
        WorkbenchIcon({ name: this.pillIcon(kind), iconSize: ComponentMetrics.iconSmall, strokeWidth: 1.5, color: $r('app.color.workbench_muted') })
      }
      Text(this.pillLabel(kind)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.workbench_secondary')).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
        .constraintSize({ maxWidth: Math.max(24, this.pillMaxWidth(kind) - 33) })
    }.constraintSize({ minHeight: 30, maxWidth: this.pillMaxWidth(kind) }).padding({ left: 7, right: 7 }).borderRadius(15)
      .backgroundColor(this.menu === kind ? $r('app.color.component_highlight') : Color.Transparent)
      .opacity(this.selectionEnabled ? 1 : 0.6)
  }
  build() {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('machine') }
          .id('composer-machine').constraintSize({ minWidth: ComponentMetrics.touchSize, minHeight: ComponentMetrics.touchSize, maxWidth: this.pillMaxWidth('machine') }).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.machineAccessibilityLabel()).enabled(!this.changing).onClick(() => this.open('machine'))
        Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('project') }
          .id('composer-project').constraintSize({ minWidth: ComponentMetrics.touchSize, minHeight: ComponentMetrics.touchSize, maxWidth: this.pillMaxWidth('project') }).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.localized($r('app.string.chat_choose_project_label'), this.projectName, this.directory)).enabled(!this.changing).onClick(() => this.open('project'))
        if (!this.globalSession && this.branch) {
          Button({ type: ButtonType.Normal, stateEffect: false }) { this.pill('branch') }
            .id('composer-branch').constraintSize({ minWidth: ComponentMetrics.touchSize, minHeight: ComponentMetrics.touchSize, maxWidth: this.pillMaxWidth('branch') }).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText(this.localized($r('app.string.chat_choose_branch_label'), this.branch)).enabled(!this.changing).onClick(() => this.open('branch'))
        }
        if (this.showWorktree()) {
          Blank().layoutWeight(1)
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            Row({ space: 6 }) {
              if (this.worktreeChanging) {
                LoadingProgress().width(16).height(16)
              } else {
                WorkbenchIcon({ name: this.worktree ? 'check' : 'worktree', iconSize: ComponentMetrics.iconSmall,
                  color: this.worktree ? this.accent : $r('app.color.workbench_muted') })
              }
              if (!this.compactWorktree()) {
                Text(this.localized($r('app.string.chat_isolated_workspace_label'))).fontSize(ComponentMetrics.typeCaption)
                  .fontColor(this.worktree ? this.accent : $r('app.color.workbench_secondary'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
              }
            }.constraintSize({ minHeight: 30 }).padding({ left: 7, right: 7 }).borderRadius(15)
              .backgroundColor(this.worktree ? this.accentBackground : Color.Transparent)
              .hitTestBehavior(HitTestMode.None)
          }.id('composer-worktree').padding(0).backgroundColor(Color.Transparent)
            .constraintSize({ minWidth: ComponentMetrics.touchSize, minHeight: ComponentMetrics.touchSize, maxWidth: this.worktreeWidth() })
            .accessibilitySelected(this.worktree)
            .accessibilityText(this.worktree ? this.localized($r('app.string.chat_disable_worktree')) : this.localized($r('app.string.chat_enable_worktree')))
            .enabled(this.canToggleWorktree()).onClick(() => this.toggleWorktree())
        }
      }.id('composer-context').onKeyPreIme((event: KeyEvent): boolean => this.handleEscape(event))
        .width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
        .bindPopup(this.menu !== '', { builder: this.menuBody, placement: Placement.TopLeft, width: this.menuWidth(),
          popupColor: Color.Transparent, enableArrow: false, radius: ComponentMetrics.popupRadius, targetSpace: 4, autoCancel: true, focusable: true,
          onStateChange: (event) => { if (!event.isVisible) this.close(); } })
      if (this.worktreeError) {
        FormFeedback({ message: this.worktreeError, error: true }).id('composer-worktree-error')
      } else if (this.notice) {
        Text(this.noticeText()).id('composer-context-notice').fontSize(ComponentMetrics.typeCaption)
          .lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
