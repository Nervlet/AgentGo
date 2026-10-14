import { remoteWorkspaceMessage } from '../../../core/agent/RemoteAgentMessages';
import { localized } from '../../../shared/i18n/Localization';
import { AgentRuntime } from '../../../core/agent/AgentRuntime';
import { AgentGitPreview, AgentWorkspace, AgentWorkspaceInfo } from '../../../core/agent/AgentProtocol';
import { workspacePhase } from '../../../core/agent/AgentWorkspace';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

@Component
export struct SessionWorktreePanel {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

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
      if (!result.gitPreview) throw new Error(this.localized($r('app.string.chat_could_not_load_file_preview')));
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
    if (!this.preview || this.ignoreText !== this.preview.ignoreText) { this.error = this.localized($r('app.string.chat_ignore_rules_changed_refresh_the_file_preview_first')); return; }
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
  private workspaceMessage(): string { this.appLanguageRevision; return this.workspace ? remoteWorkspaceMessage(this.workspace) : ''; }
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
          if (['attention', 'queued'].includes(this.workspace.state)) this.hint(this.workspaceMessage())
          Text(this.workspace.root).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).copyOption(CopyOptions.LocalDevice).width('100%')
        } else {
          this.hint(this.localized($r('app.string.chat_create_an_isolated_directory_so_multiple_chats_can_edit_the_same_')))
          if (!this.configurable) this.hint(this.localized($r('app.string.chat_this_chat_already_has_messages_or_attachments_create_a_worktree_i')))
          else if (this.info?.git) this.hint(this.localized($r('app.string.chat_merge_target_description'), this.info.branch || this.localized($r('app.string.chat_no_branch_selected')), this.info.dirty ? this.localized($r('app.string.chat_merge_dirty')) : ''))
        }
        if (!this.connected) {
          Button($r('app.string.chat_connect_to_configure')).height(ComponentMetrics.touchSize).onClick(() => { this.onClose(); this.onConnect(); })
        } else if (this.running) this.hint(this.localized($r('app.string.chat_a_task_is_running_change_settings_or_revert_the_merge_after_it_fi')))
        if (this.workspace || (this.configurable && this.info?.git && !!this.info.head && !!this.info.branch)) {
          Row({ space: ComponentMetrics.spaceMd }) {
            Text($r('app.string.chat_merge_automatically_after_task_completion')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.autoMerge }).enabled(this.canOperate()).accessibilityText(this.localized($r('app.string.chat_merge_automatically_after_task_completion')))
              .onChange((value: boolean) => this.autoMerge = value)
          }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
          this.hint(this.localized($r('app.string.chat_merge_into_the_target_branch_after_validation_conflicts_are_resol')))
          Button(this.workspace ? this.localized($r('app.string.chat_save_settings')) : this.localized($r('app.string.chat_create_isolated_worktree'))).id('worktree-configure').height(ComponentMetrics.touchSize)
            .enabled(this.canOperate()).onClick(() => this.configure())
        }
        if (!this.workspace && this.configurable && this.info?.git && (!this.info.head || !this.info.branch)) {
          this.hint(this.localized($r('app.string.chat_create_an_initial_commit_and_choose_a_target_branch_first')))
        }
        if (!this.workspace && this.configurable && this.info && !this.info.git) {
          this.hint(this.localized($r('app.string.chat_git_is_not_enabled_in_this_directory_review_files_and_ignore_rule')))
          Button(this.preview ? this.localized($r('app.string.chat_refresh_file_preview')) : this.localized($r('app.string.chat_review_files_for_git_setup'))).height(ComponentMetrics.touchSize).enabled(this.canOperate()).onClick(() => this.previewGit())
          if (this.preview) {
            Text($r('app.string.chat_ignore_rules_gitignore')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
            TextArea({ text: this.ignoreText }).height(140).fontSize(ComponentMetrics.typeBody).enabled(this.canOperate())
              .onChange((value: string) => this.ignoreText = value)
            Text(this.localized($r('app.string.chat_initial_commit_selection'), this.selected.length, this.preview.files.length))
              .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
            ForEach(this.preview.files, (file: string) => {
              Row({ space: ComponentMetrics.spaceSm }) {
                Checkbox({ name: file }).select(this.selected.includes(file)).enabled(this.canOperate()).accessibilityText(file)
                  .onChange((checked: boolean) => { this.selected = checked ? this.selected.concat([file]) : this.selected.filter((item: string) => item !== file); })
                Text(file).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary')).layoutWeight(1)
              }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
            }, (file: string) => file)
            this.hint(this.localized($r('app.string.chat_confirm_to_create_a_git_repository_and_commit_selected_files_and_')))
            Button($r('app.string.chat_enable_git_and_create_initial_commit')).height(ComponentMetrics.touchSize)
              .enabled(this.canOperate() && this.selected.length > 0 && this.ignoreText === this.preview.ignoreText).onClick(() => this.initialize())
          }
        }
        if (this.workspace && ['review', 'attention'].includes(this.workspace.state)) {
          Button(this.workspace.state === 'review' ? this.localized($r('app.string.chat_confirm_merge')) : this.localized($r('app.string.chat_validate_again_and_merge'))).height(ComponentMetrics.touchSize)
            .enabled(this.canOperate()).onClick(() => this.action('integrate'))
        }
        if (this.workspace?.lastCommit && this.workspace.lastAction !== 'revert') {
          this.hint(this.localized($r('app.string.chat_reverting_creates_a_new_commit_and_validates_it_preserving_later_')))
          Button($r('app.string.chat_revert_last_merge')).height(ComponentMetrics.touchSize).enabled(this.canOperate()).onClick(() => this.action('revert'))
        }
        if (this.busy) LoadingProgress().width(24).height(24)
        if (this.error) Text(this.error).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
        if (this.connected && (!this.info || !!this.error) && !this.busy && !this.running) Button($r('app.string.chat_refresh_status')).height(ComponentMetrics.touchSize).onClick(() => this.inspect())
      }.width('100%').padding(ComponentMetrics.pageInset).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').scrollBar(BarState.Auto)
  }
}
