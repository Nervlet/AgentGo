import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { AppBrand } from '../../../shared/components/AppBrand';
import { RemoteDirectoryPicker } from '../../projects/components/RemoteDirectoryPicker';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { SetupDraft, emptySetup, directoryProjectName } from '../../../core/workspace/Onboarding';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { IconButton } from '../../../shared/components/IconButton';
import { windowSupportsSplit } from '../../../shared/model/WindowLayout';

/** Diameter of the numbered step marker. */
const STEP_MARKER_SIZE: number = 22;

@Component
export struct SetupPane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @StorageProp('appAccentColor') private appAccent: string = '#355ADB';
  @StorageProp('appAccentContent') private appAccentContent: string = '#FFFFFF';
  @Prop @Watch('onDraftChanged') draft: SetupDraft = emptySetup();
  @Prop @Watch('closeDirectoryPicker') directoryBackRequest: number = 0;
  onDirectoryState: (open: boolean) => void = (_open: boolean): void => {};
  @State private directoryPickerOpen: boolean = false;
  @State private pickedDirectory: string = '';
  @Prop hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 700;
  @Prop error: string = '';
  @Prop credentials: CredentialInfo[] = [];
  @Prop selectedCredentialId: string = '';
  onChange: (field: string, value: string) => void = (_field: string, _value: string): void => {};
  onHost: (id: string) => void = (_id: string): void => {};
  onCredential: (id: string) => void = (_id: string): void => {};
  onNext: () => void = (): void => {};
  onBack: () => void = (): void => {};
  onLater: () => void = (): void => {};
  private pageScroller: Scroller = new Scroller();
  private lastStep: number = 1;

  aboutToAppear(): void { this.lastStep = this.draft.step; }
  private onDraftChanged(): void {
    if (this.lastStep !== this.draft.step) {
      this.closeDirectoryPicker(); this.lastStep = this.draft.step;
      this.pageScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    }
  }
  aboutToDisappear(): void { this.onDirectoryState(false); }
  private closeDirectoryPicker(): void { this.directoryPickerOpen = false; this.pickedDirectory = ''; this.onDirectoryState(false); }
  private openDirectoryPicker(): void {
    this.getUIContext().getFocusController().clearFocus();
    this.pickedDirectory = ''; this.directoryPickerOpen = true; this.onDirectoryState(true);
  }
  private useDirectory(): void { if (!this.pickedDirectory) return; this.onChange('directory', this.pickedDirectory); this.closeDirectoryPicker(); }
  private wide(): boolean { return windowSupportsSplit(this.viewportWidth); }
  private sidebarWidth(): number { return this.wide() ? Math.max(176, Math.min(208, Math.round(this.viewportWidth * 0.23))) : 0; }
  private contentWidth(): number { return Math.min(680, this.viewportWidth - this.sidebarWidth()); }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile) => !host.removed); }
  private isHiShell(): boolean {
    return this.hosts.some((host: HostProfile) => host.id === this.draft.hostId && host.localEnvironment === 'hishell');
  }
  private hostName(): string {
    return this.hosts.find((host: HostProfile) => host.id === this.draft.hostId)?.name ?? this.draft.hostname;
  }
  private credentialName(): string {
    if (!this.selectedCredentialId) return this.localized($r('app.string.settings_enter_a_password_or_private_key_when_connecting_615'));
    return this.credentials.find((credential: CredentialInfo) => credential.id === this.selectedCredentialId)?.name ?? this.localized($r('app.string.settings_credentials_unavailable_select_again_502'));
  }
  @Builder private credentialMenu() {
    Menu() {
      MenuItem({ content: this.localized($r('app.string.settings_enter_a_password_or_private_key_when_connecting_615')) }).onClick(() => this.onCredential(''))
      ForEach(this.credentials, (credential: CredentialInfo) => {
        MenuItem({ content: credential.name + ' · ' + (credential.kind === 'privateKey' ? credential.algorithm : this.localized($r('app.string.settings_password_364'))) })
          .onClick(() => this.onCredential(credential.id))
      }, (credential: CredentialInfo) => credential.id)
    }
  }
  @Builder private input(label: string, field: string, value: string, placeholder: string) {
    Column({ space: ComponentMetrics.spaceXs }) {
      Text(label).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: value, placeholder }).id('setup-' + field).constraintSize({ minHeight: 46 }).fontSize(ComponentMetrics.typeLabel).borderRadius(ComponentMetrics.controlRadius)
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
        .backgroundColor($r('app.color.raised_background'))
        .type(field === 'port' ? InputType.Number : InputType.Normal)
        .onChange((text: string): void => this.onChange(field, text))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private stepLabel(number: number, title: string) {
    Row({ space: ComponentMetrics.spaceSm }) {
      Text(number.toString()).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        .width(STEP_MARKER_SIZE).height(STEP_MARKER_SIZE).borderRadius(STEP_MARKER_SIZE / 2)
        .backgroundColor(this.draft.step === number ? $r('app.color.text_primary') : $r('app.color.raised_background'))
        .fontColor(this.draft.step === number ? $r('app.color.app_background') : $r('app.color.text_secondary'))
      Text(title).fontSize(ComponentMetrics.typeCaption).fontColor(this.draft.step === number ? $r('app.color.text_primary') : $r('app.color.text_muted'))
    }.constraintSize({ minHeight: 36 })
  }
  @Builder private sidebar() {
    Stack() {
      SafeAreaPaint({ coverTop: false })
      Scroll() {
        Column({ space: ComponentMetrics.spaceMd }) {
          Text(this.localized($r('app.string.settings_start_remote_work_616'))).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
          this.stepLabel(1, this.localized($r('app.string.settings_connect_verify_617')))
          this.stepLabel(2, this.localized($r('app.string.settings_link_project_optional_618')))
          Divider().color($r('app.color.divider_color'))
          Text(this.draft.step > 1 ? this.localized($r('app.string.settings_connected_machine_619')) : this.localized($r('app.string.settings_connection_information_620'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).width('100%')
          Text(this.hostName() || this.localized($r('app.string.settings_no_machine_entered_621'))).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
            .width('100%').wordBreak(WordBreak.BREAK_ALL)
          if (!this.isHiShell() && this.draft.username) Text(this.draft.username + '@' + this.draft.hostname + ':' + this.draft.port)
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
          if (!this.isHiShell()) Text(this.localized($r('app.string.settings_connect_over_ssh_to_use_the_terminal_projects_organize_machines_a_622')))
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
        }.width('100%').padding(ComponentMetrics.spaceLg).alignItems(HorizontalAlign.Start)
      }.id('setup-sidebar').width(this.sidebarWidth()).height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
        .backgroundColor($r('app.color.panel_background')).border({ width: { right: 1 }, color: $r('app.color.divider_color') })
    }.width(this.sidebarWidth()).height('100%')
  }
  @Builder private machine() {
    Column({ space: ComponentMetrics.surfaceInset }) {
      AppBrand({ iconSize: 40, textSize: 20, subtitle: this.localized(this.isHiShell() ?
        $r('app.string.settings_hishell_title') : $r('app.string.settings_ssh_connection_remote_agent_623')) })
        .id('setup-brand').padding({ bottom: ComponentMetrics.spaceXs })
      Text(this.localized($r('app.string.settings_which_machine_will_you_work_on_624'))).fontSize(ComponentMetrics.pageTitle).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      if (!this.isHiShell()) Text(this.localized($r('app.string.settings_enter_the_address_and_login_username_next_verify_the_host_fingerp_625')))
        .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
      if (this.availableHosts().length > 0) {
        ForEach(this.availableHosts(), (host: HostProfile) => {
          Button({ type: ButtonType.Normal }) {
            Row({ space: ComponentMetrics.spaceSm }) {
              WorkbenchIcon({ name: 'server', iconSize: ComponentMetrics.iconAction })
              Column({ space: ComponentMetrics.spaceXs }) {
                Text(host.name).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
                Text(host.localEnvironment === 'hishell' ? this.localized($r('app.string.settings_hishell_title')) :
                  host.username + '@' + host.hostname + ':' + host.port).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if (this.draft.hostId === host.id) WorkbenchIcon({ name: 'check', iconSize: ComponentMetrics.iconInline })
            }.width('100%').padding(ComponentMetrics.spaceMd)
          }.id('setup-select-' + host.id).width('100%').constraintSize({ minHeight: 60 }).padding(0).borderRadius(ComponentMetrics.controlRadius)
            .backgroundColor(this.draft.hostId === host.id ? $r('app.color.selected_background') : $r('app.color.raised_background'))
            .onClick((): void => this.onHost(host.id))
        }, (host: HostProfile) => host.id)
        if (this.draft.hostId) {
          FormAction({ actionId: 'setup-another-host', label: this.localized($r('app.string.settings_add_machine_626')), icon: 'plus', quiet: true,
            onAction: (): void => this.onHost('') })
        }
      }
      if (!this.draft.hostId) {
        this.input(this.localized($r('app.string.settings_host_address_497')), 'hostname', this.draft.hostname, this.localized($r('app.string.settings_for_example_192_168_1_10_or_dev_example_com_627')))
        Row({ space: ComponentMetrics.spaceMd }) {
          Column() { this.input(this.localized($r('app.string.settings_login_username_628')), 'username', this.draft.username, this.localized($r('app.string.settings_for_example_dev_501'))) }.layoutWeight(1)
          Column() { this.input(this.localized($r('app.string.settings_port_499')), 'port', this.draft.port, '22') }.width(90)
        }.width('100%')
      }
      if (!this.isHiShell()) Column({ space: ComponentMetrics.spaceXs }) {
        Text(this.localized($r('app.string.settings_login_credentials_optional_629'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
        Button({ type: ButtonType.Normal }) {
          Row({ space: ComponentMetrics.spaceSm }) {
            Text(this.credentialName()).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            WorkbenchIcon({ name: 'chevron-down', iconSize: ComponentMetrics.iconInline })
          }.width('100%')
        }.id('setup-credential-select').width('100%').constraintSize({ minHeight: 46 })
          .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
          .borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.raised_background')).bindMenu(this.credentialMenu)
      }.width('100%')
      Text(this.localized($r('app.string.settings_no_project_required_first_after_connecting_use_a_temporary_termin_630')))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private directory() {
    Column({ space: ComponentMetrics.surfaceInset }) {
      Text(this.localized($r('app.string.settings_link_a_project_after_connecting_631'))).fontSize(ComponentMetrics.pageTitle).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Row({ space: ComponentMetrics.spaceSm }) {
        WorkbenchIcon({ name: 'server', iconSize: ComponentMetrics.iconInline })
        Text(this.localized($r('app.string.settings_verified_host'), this.hostName())).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.success_color'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }.width('100%')
      Button({ type: ButtonType.Normal }) {
        Row({ space: ComponentMetrics.spaceSm }) {
          WorkbenchIcon({ name: 'folder', iconSize: ComponentMetrics.iconAction })
          Text(this.draft.directory || this.localized($r('app.string.settings_choose_remote_folder_633'))).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          WorkbenchIcon({ name: 'chevron-right', iconSize: ComponentMetrics.iconInline })
        }.width('100%')
      }.id('setup-directory').width('100%').constraintSize({ minHeight: 46 }).padding(ComponentMetrics.spaceMd).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor($r('app.color.raised_background')).onClick(() => this.openDirectoryPicker())
      Text(this.localized($r('app.string.settings_a_project_is_linked_to_one_working_directory_used_by_new_sessions_634')))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      Row({ space: ComponentMetrics.spaceMd }) {
        WorkbenchIcon({ name: 'folder', iconSize: ComponentMetrics.iconAction })
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(this.draft.directory.trim() ? directoryProjectName(this.draft.directory) : this.localized($r('app.string.settings_project_name_comes_from_the_directory_635')))
            .fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(this.localized($r('app.string.settings_save_as_a_project_to_return_to_this_directory_easily_you_can_rena_636')))
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding(ComponentMetrics.surfaceInset).borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.raised_background'))
      Text(this.localized($r('app.string.settings_you_can_also_return_to_the_connected_temporary_terminal_without_c_637'))).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      Row() {
        IconButton({ buttonId: 'setup-back', icon: 'chevron-left',
          label: this.directoryPickerOpen ? this.localized($r('app.string.settings_back_to_link_project_638')) : this.draft.step > 1 ? this.localized($r('app.string.settings_back_to_temporary_terminal_639')) : this.localized($r('app.string.settings_back_to_workspace_640')),
          onAction: (): void => this.onBack() })
        Text(this.directoryPickerOpen ? this.localized($r('app.string.settings_choose_working_directory_641')) : this.draft.step > 1 ? this.localized($r('app.string.settings_link_project_642')) : this.localized($r('app.string.settings_connect_my_machine_643'))).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        FormAction({ actionId: 'setup-later', quiet: true,
          label: this.draft.step > 1 ? this.localized($r('app.string.settings_link_later_644')) : this.localized($r('app.string.settings_continue_later_645')),
          onAction: (): void => this.onLater() }).margin({ right: ComponentMetrics.spaceLg })
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Row() {
        if (this.wide()) this.sidebar()
        // A single form subtree and scroller survive fold and window-width changes.
        Column() {
          if (this.directoryPickerOpen) {
            Column() {
              ForEach(this.availableHosts().filter((host: HostProfile) => host.id === this.draft.hostId), (host: HostProfile) => {
                RemoteDirectoryPicker({ host, initialDirectory: this.draft.directory || '~', onSelection: (path: string) => { this.pickedDirectory = path; } }).layoutWeight(1)
              }, (host: HostProfile) => host.id)
              // Full-width call to action; FormAction keeps its content width.
              Button(this.localized($r('app.string.settings_use_this_directory_646')), { type: ButtonType.Normal }).id('setup-directory-use').constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%')
                .fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).borderRadius(ComponentMetrics.controlRadius)
                .backgroundColor(this.appAccent).fontColor(this.appAccentContent).enabled(!!this.pickedDirectory)
                .onClick(() => this.useDirectory())
            }.width('100%').height('100%').padding(ComponentMetrics.spaceMd)
          } else {
          Scroll(this.pageScroller) {
            Column({ space: 20 }) {
              if (!this.wide()) {
                Row() {
                  this.stepLabel(1, this.localized($r('app.string.settings_connect_verify_617')))
                  Blank().layoutWeight(1)
                  this.stepLabel(2, this.localized($r('app.string.settings_project_optional_647')))
                }.width('100%')
              }
              if (this.draft.step === 1) this.machine()
              else this.directory()
              Column({ space: ComponentMetrics.spaceSm }) {
                if (this.error) FormFeedback({ message: this.error, error: true }).id('setup-error')
                // Full-width call to action; FormAction keeps its content width.
                Button({ type: ButtonType.Normal }) {
                  ActionLabel({ label: this.draft.step === 1 ? this.localized($r('app.string.settings_connect_and_verify_648')) : this.localized($r('app.string.settings_enter_workspace_649')),
                    icon: this.draft.step === 1 ? 'link' : 'folder', color: $r('app.color.app_background'), textSize: ComponentMetrics.typeBody })
                }
                  .id('setup-next').width('100%').constraintSize({ minHeight: 46 })
                  .padding({ left: ComponentMetrics.spaceLg, right: ComponentMetrics.spaceLg, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
                  .borderRadius(ComponentMetrics.controlRadius)
                  .backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background')).onClick(this.onNext)
              }.width('100%')
            }.width(this.contentWidth()).padding(ComponentMetrics.pageInset).alignItems(HorizontalAlign.Start)
          }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
          }
        }.id('setup-content').layoutWeight(1).height('100%')
      }.width('100%').layoutWeight(1)
    }.id('setup-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
