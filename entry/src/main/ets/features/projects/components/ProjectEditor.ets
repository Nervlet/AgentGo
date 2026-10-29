import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, ProjectLocation, bindProjectLocation } from '../../../core/workspace/WorkbenchModels';
import { EditorStatus, editorLeaveDecision } from '../../../shared/model/EditorStatus';
import { RemoteDirectoryPicker } from './RemoteDirectoryPicker';
import { directoryProjectName } from '../../../core/workspace/Onboarding';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct ProjectEditor {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @StorageProp('appAccentColor') private appAccent: string = '#355ADB';
  @StorageProp('appAccentContent') private appAccentContent: string = '#FFFFFF';
  @Prop @Watch('loadProject') project: ProjectProfile;
  @Prop hosts: HostProfile[];
  @Prop compact: boolean = false;
  @Prop initialHostId: string = '';
  @Prop directoryPickerHeight: number = 360;
  @Prop @Watch('closeDirectoryPicker') directoryBackRequest: number = 0;
  @Prop @Watch('useDirectory') directoryUseRequest: number = 0;
  onDirectoryState: (open: boolean, ready: boolean) => void = (_open: boolean, _ready: boolean): void => {};
  @State private directoryPickerOpen: boolean = false;
  @State private pickedDirectory: string = '';
  @Prop showSaveButton: boolean = true;
  @Prop @Watch('saveRequested') saveRequest: number = 0;
  @Prop @Watch('reportEditorState') saving: boolean = false;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  onSave: (project: ProjectProfile) => void = (_project: ProjectProfile): void => {};
  onEditorState: (status: EditorStatus) => void = (_status: EditorStatus): void => {};
  onLeaveAllowed: (requestId: number) => void = (_requestId: number): void => {};
  onLeaveCancelled: (requestId: number) => void = (_requestId: number): void => {};
  onValidationError: () => void = (): void => {};
  @State @Watch('reportEditorState') private name: string = '';
  @State @Watch('reportEditorState') private hostId: string = '';
  @State @Watch('reportEditorState') private directory: string = '';
  @State private error: string = '';
  @State private leaveConfirm: boolean = false;
  private pendingLeave: number = 0;
  private baseline: string = '';
  private projectSignature: string = '';
  private active: boolean = false;

  aboutToAppear(): void { this.loadProject(); this.active = true; this.reportEditorState(); }
  private loadProject(): void {
    // Width changes must never reset the draft or its leave confirmation.
    const signature = JSON.stringify(this.project);
    if (signature === this.projectSignature) return;
    this.projectSignature = signature;
    this.closeDirectoryPicker();
    this.name = this.project.name;
    this.hostId = this.binding()?.hostId ?? this.availableHosts().find((host: HostProfile) => host.id === this.initialHostId)?.id ??
      this.availableHosts()[0]?.id ?? '';
    this.directory = this.binding()?.directory ?? '';
    this.error = ''; this.pendingLeave = 0; this.leaveConfirm = false;
    this.baseline = this.draftSignature(); this.reportEditorState();
  }
  aboutToDisappear(): void { this.onDirectoryState(false, false); this.active = false; this.onEditorState({ dirty: false, busy: false }); }
  private binding(): ProjectLocation | undefined { return this.project.locations[0]; }
  private availableHosts(): HostProfile[] {
    return this.hosts.filter((host: HostProfile) => !host.removed);
  }
  private hostName(id: string): string {
    return this.hosts.find((host: HostProfile) => host.id === id)?.name ?? (this.binding() ? this.localized($r('app.string.chat_connection_removed_420')) : this.localized($r('app.string.chat_choose_ssh_connection')));
  }
  private draftSignature(): string {
    return JSON.stringify({ name: this.name.trim(), hostId: this.hostId, directory: this.directory.trim() });
  }
  private draft(): ProjectProfile { return { id: this.project.id, name: this.name.trim(),
    locations: this.project.locations.slice(), defaultLocationId: this.project.defaultLocationId }; }
  private editorStatus(): EditorStatus { return { dirty: this.baseline !== this.draftSignature(), busy: this.saving }; }
  private reportEditorState(): void { if (this.active) this.onEditorState(this.editorStatus()); }
  private requestLeave(): void {
    if (this.directoryPickerOpen) { this.closeDirectoryPicker(); this.onLeaveCancelled(this.leaveRequest); return; }
    const decision = editorLeaveDecision(this.editorStatus());
    if (decision === 'busy') { this.onLeaveCancelled(this.leaveRequest); return; }
    if (decision === 'confirm') { this.pendingLeave = this.leaveRequest; this.leaveConfirm = true; }
    else this.onLeaveAllowed(this.leaveRequest);
  }
  private cancelLeave(): void {
    const request = this.pendingLeave; this.pendingLeave = 0; this.leaveConfirm = false; this.onLeaveCancelled(request);
  }
  private discardAndLeave(): void {
    const request = this.pendingLeave; this.pendingLeave = 0; this.leaveConfirm = false;
    this.onEditorState({ dirty: false, busy: false }); this.onLeaveAllowed(request);
  }
  private save(): void {
    if (this.saving || this.leaveConfirm || this.directoryPickerOpen) return;
    if (!this.name.trim()) { this.error = this.localized($r('app.string.chat_enter_a_project_name')); this.onValidationError(); return; }
    try {
      let project = this.draft();
      const binding = this.binding();
      if (binding) {
        if (project.locations.length !== 1 || this.hostId !== binding.hostId || this.directory !== binding.directory)
          throw new Error(this.localized($r('app.string.chat_create_a_new_project_to_change_the_host_or_directory')));
      } else {
        const host = this.availableHosts().find((item: HostProfile) => item.id === this.hostId);
        if (!host) throw new Error(this.localized($r('app.string.chat_choose_an_available_ssh_connection')));
        if (!this.directory.trim()) throw new Error(this.localized($r('app.string.chat_choose_a_remote_working_directory')));
        project = bindProjectLocation(project, host, this.directory);
      }
      this.error = ''; this.onSave(project);
    } catch (error) { this.error = (error as Error).message; this.onValidationError(); }
  }
  private selectHost(host: HostProfile): void {
    if (this.hostId !== host.id) { this.hostId = host.id; this.directory = ''; this.closeDirectoryPicker(); }
    this.error = '';
  }
  private openDirectoryPicker(): void {
    if (!this.availableHosts().some((host: HostProfile) => host.id === this.hostId)) { this.error = this.localized($r('app.string.chat_choose_an_ssh_connection_first')); return; }
    this.getUIContext().getFocusController().clearFocus();
    this.pickedDirectory = ''; this.directoryPickerOpen = true; this.onDirectoryState(true, false);
  }
  private closeDirectoryPicker(): void { this.directoryPickerOpen = false; this.pickedDirectory = ''; this.onDirectoryState(false, false); }
  private useDirectory(): void {
    if (!this.directoryPickerOpen || !this.pickedDirectory) return;
    if (!this.name.trim() || this.name === this.localized($r('app.string.chat_new_project_427')) || this.name === directoryProjectName(this.directory)) this.name = directoryProjectName(this.pickedDirectory);
    this.directory = this.pickedDirectory; this.error = ''; this.closeDirectoryPicker();
  }
  private saveRequested(): void { if (this.saveRequest > 0) this.save(); }
  @Builder private hostsMenu() {
    Menu() {
      ForEach(this.availableHosts(), (host: HostProfile) => {
        MenuItem({ content: host.name }).onClick((): void => { this.selectHost(host); })
      }, (host: HostProfile) => host.id)
    }
  }
  @Builder private field(id: string, label: string, value: string, placeholder: string, changed: (value: string) => void) {
    Column({ space: 4 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: value, placeholder }).id(id).height(44).fontSize(14).borderRadius(8)
        .width('100%').padding({ left: this.compact ? 8 : 12, right: this.compact ? 8 : 12 })
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_muted')).onChange(changed)
    }.width('100%')
  }
  @Builder private address() {
    Column({ space: 10 }) {
      Text($r('app.string.chat_ssh_connection')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.binding()) {
        Row({ space: 8 }) {
          WorkbenchIcon({ name: 'server', iconSize: 17 })
          Text(this.hostName(this.hostId)).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.id('project-bound-host').width('100%').constraintSize({ minHeight: 44 })
        Text($r('app.string.chat_working_directory')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        Text(this.directory).id('project-bound-directory').fontSize(13).fontColor($r('app.color.text_primary'))
          .width('100%').wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
        Text(this.binding()?.retired === true ? this.localized($r('app.string.chat_the_connection_was_removed_chat_history_is_preserved_create_a_new')) : this.localized($r('app.string.chat_all_chats_in_this_project_run_here_create_a_new_project_to_change')))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(18).fontColor($r('app.color.text_muted')).width('100%')
      } else {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            WorkbenchIcon({ name: 'server', iconSize: 17 })
            Text(this.hostName(this.hostId)).fontSize(this.compact ? 13 : 14).fontColor($r('app.color.text_primary')).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            WorkbenchIcon({ name: 'chevron-down', iconSize: 14 })
          }.width('100%').padding(this.compact ? 8 : 10)
        }.id('project-host').height(44).width('100%').padding(0).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).bindMenu(this.hostsMenu)
        Text($r('app.string.chat_working_directory')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            WorkbenchIcon({ name: 'folder', iconSize: 18 })
            Text(this.directory || this.localized($r('app.string.chat_choose_remote_folder'))).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).wordBreak(WordBreak.BREAK_ALL)
            WorkbenchIcon({ name: 'chevron-right', iconSize: 15 })
          }.width('100%')
        }.id('project-directory').width('100%').constraintSize({ minHeight: 44 }).padding(10).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).onClick(() => this.openDirectoryPicker())
        Text($r('app.string.chat_all_new_chats_will_use_this_directory')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      if (this.directoryPickerOpen) {
        Column() {
          if (this.showSaveButton) Button(this.localized($r('app.string.chat_back_to_project_settings')), { type: ButtonType.Normal }).height(44).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_primary')).onClick(() => this.closeDirectoryPicker())
          ForEach(this.availableHosts().filter((host: HostProfile) => host.id === this.hostId), (host: HostProfile) => {
            RemoteDirectoryPicker({ host, initialDirectory: this.directory || '~', onSelection: (path: string) => {
              this.pickedDirectory = path; this.onDirectoryState(true, !!path);
            } }).layoutWeight(1)
          }, (host: HostProfile) => host.id)
          if (this.showSaveButton) Button(this.localized($r('app.string.chat_use_this_directory')), { type: ButtonType.Normal }).height(44).width('100%')
            .backgroundColor(this.appAccent).fontColor(this.appAccentContent).enabled(!!this.pickedDirectory)
            .onClick(() => this.useDirectory())
        }.width('100%').height(this.directoryPickerHeight)
      } else {
    Column({ space: 10 }) {
      if (this.leaveConfirm) {
        Column({ space: 8 }) {
          Text($r('app.string.chat_project_changes_are_not_saved')).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          if (this.compact) {
            Column({ space: 8 }) {
              Button(this.localized($r('app.string.chat_keep_editing')), { type: ButtonType.Normal }).id('project-keep-editing').height(44).width('100%').fontSize(13)
                .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.cancelLeave())
              Button(this.localized($r('app.string.chat_discard_changes')), { type: ButtonType.Normal }).id('project-discard-editing').height(44).width('100%').fontSize(13)
                .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.error_color')).onClick(() => this.discardAndLeave())
            }.width('100%')
          } else {
            Row({ space: 8 }) {
              Button(this.localized($r('app.string.chat_keep_editing')), { type: ButtonType.Normal }).id('project-keep-editing').height(44).layoutWeight(1)
                .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.cancelLeave())
              Button(this.localized($r('app.string.chat_discard_changes')), { type: ButtonType.Normal }).id('project-discard-editing').height(44).layoutWeight(1)
                .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.error_color')).onClick(() => this.discardAndLeave())
            }.width('100%')
          }
        }.id('project-leave-confirm').width('100%').alignItems(HorizontalAlign.Start)
      }
      Column({ space: 10 }) {
        this.field('project-name', this.localized($r('app.string.chat_project_name')), this.name, this.localized($r('app.string.chat_e_g_agentgo')), (value: string): void => { this.name = value; this.error = ''; })
        this.address()
        if (this.error) Text(this.error).id('project-error').fontSize(12).fontColor($r('app.color.error_color')).width('100%').wordBreak(WordBreak.BREAK_ALL)
        if (this.showSaveButton) {
          Button(this.saving ? this.localized($r('app.string.chat_saving')) : this.localized($r('app.string.chat_save_project')), { type: ButtonType.Normal }).id('project-save').width('100%').height(44).borderRadius(8)
            .backgroundColor(this.appAccent).fontColor(this.appAccentContent).onClick(() => this.save())
        }
      }.width('100%').alignItems(HorizontalAlign.Start).enabled(!this.saving && !this.leaveConfirm)
    }.width('100%').padding(this.compact ? 8 : 16).alignItems(HorizontalAlign.Start)
      }
    }.width('100%')
  }
}
