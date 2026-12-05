import { localized } from '../../../shared/i18n/Localization';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { writeLocalPlainText } from '../../../shared/components/LocalSelectionCopy';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** Native read-only values. Secrets are hidden until revealed; `secret: false` is only for values that carry no credential. */
@Component
export struct SavedSecretView {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop viewId: string = '';
  @Prop label: string = '';
  @Prop secret: boolean = true;
  /** Only the saved subscription URL opts into an explicit copy action. */
  @Prop allowLinkCopy: boolean = false;
  @Prop @Watch('identityChanged') identity: string = '';
  @Prop @Watch('availabilityChanged') available: boolean = true;
  load: () => Promise<string> = async (): Promise<string> => '';
  @State private content: string = '';
  @State private truncated: boolean = false;
  @State private reading: boolean = false;
  @State private error: string = '';
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  private active: boolean = false;
  private request: number = 0;
  private authenticating: number = -1;
  private lockTimer: number = -1;
  aboutToAppear(): void {
    this.active = true;
    if (!this.secret) { this.readValue(); return; }
    this.lockTimer = setInterval((): void => {
      if (this.content && !CredentialRuntime.vault().isUnlocked()) this.hide();
    }, 1000);
  }
  aboutToDisappear(): void { this.active = false; this.hide(); if (this.lockTimer !== -1) clearInterval(this.lockTimer); this.lockTimer = -1; }
  private hide(): void { this.request++; this.content = ''; this.truncated = false; this.error = ''; this.reading = false; }
  private identityChanged(): void { this.hide(); if (!this.secret) this.readValue(); }
  private availabilityChanged(): void { if (!this.available) this.hide(); else if (!this.secret && !this.content) this.readValue(); }
  private foregroundChanged(): void {
    if (!this.secret) { if (this.foreground && !this.content) this.readValue(); return; }
    if (this.foreground) return;
    // The system authentication sheet may briefly background the app. It contains no plaintext yet.
    if (this.authenticating === this.request) { this.content = ''; this.truncated = false; this.error = ''; }
    else this.hide();
  }
  private current(request: number, identity: string): boolean {
    return this.active && this.foreground && this.available && request === this.request && identity === this.identity;
  }
  private copyLink(): void {
    if (!this.allowLinkCopy || !this.content || this.truncated || !this.active || !this.foreground || !this.available ||
      !CredentialRuntime.vault().isUnlocked()) return;
    try { writeLocalPlainText(this.content); }
    catch (_) { this.error = this.localized($r('app.string.workspace_could_not_copy_try_again')); return; }
    this.error = '';
    try { this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.chat_copied')) }); } catch (_) {}
  }
  private async toggle(): Promise<void> {
    if (this.content) { this.hide(); return; }
    await this.readValue();
  }
  private async readValue(): Promise<void> {
    if (this.reading || !this.active || !this.foreground || !this.available) return;
    const request = ++this.request, identity = this.identity;
    this.reading = true; this.error = ''; this.authenticating = this.secret ? request : -1;
    try {
      if (this.secret) await CredentialRuntime.vault().unlock();
      if (this.authenticating === request) this.authenticating = -1;
      if (!this.current(request, identity)) return;
      let value = await this.load();
      try {
        if (!this.current(request, identity) || (this.secret && !CredentialRuntime.vault().isUnlocked())) return;
        if (typeof value !== 'string' || !value) { this.error = this.localized($r('app.string.settings_no_saved_content_available_to_view_593')); return; }
        this.content = value.slice(0, 65536); this.truncated = value.length > 65536;
      } finally { value = ''; }
    } catch (_) {
      if (this.current(request, identity)) this.error = this.secret ? this.localized($r('app.string.settings_could_not_view_verify_your_identity_or_reload_the_latest_configur_594')) : this.localized($r('app.string.settings_configuration_read_failed'));
    } finally {
      if (this.authenticating === request) this.authenticating = -1;
      if (request === this.request) this.reading = false;
    }
  }
  build() {
    Column({ space: M.spaceSm }) {
      if (this.secret) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: M.spaceSm }) {
          WorkbenchIcon({ name: this.content ? 'eye-off' : 'eye', iconSize: M.iconAction, color: this.accent })
          Text(this.reading ? this.localized($r('app.string.settings_reading_595')) : (this.content ? this.localized($r('app.string.settings_hide_saved_named'), this.label) : this.localized($r('app.string.settings_view_saved_named'), this.label)))
            .fontSize(M.typeBody).fontColor(this.accent).layoutWeight(1)
        }.width('100%')
      }.id(this.viewId).constraintSize({ minHeight: M.touchSize }).width('100%').padding(M.spaceSm)
        .backgroundColor(Color.Transparent).accessibilityText((this.content ? this.localized($r('app.string.settings_hide_saved_named'), this.label) : this.localized($r('app.string.settings_view_saved_named'), this.label)))
        .enabled(this.available && !this.reading).onClick((): void => { this.toggle(); })
      } else {
        Text(this.label).fontSize(M.typeLabel).fontColor($r('app.color.text_secondary'))
        if (this.reading) LoadingProgress().width(M.iconAction).height(M.iconAction).color(this.accent)
      }
      if (this.content) {
        Row({ space: M.spaceXs }) {
          Scroll() {
            Text(this.content).id(this.viewId + '-content').width('100%').fontSize(M.typeBody).lineHeight(M.lineBody)
              .fontColor($r('app.color.text_primary')).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL)
              .copyOption(this.secret ? CopyOptions.None : CopyOptions.LocalDevice)
          }.constraintSize({ maxHeight: 240 }).layoutWeight(1).padding(M.spaceMd)
          if (this.allowLinkCopy && !this.truncated) {
            IconButton({ buttonId: this.viewId + '-copy', icon: 'copy', label: this.localized($r('app.string.workspace_copy_link')),
              onAction: (): void => this.copyLink() })
          }
        }.width('100%').alignItems(VerticalAlign.Top).backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
        if (this.secret || this.truncated) Text(this.truncated ? this.localized($r('app.string.settings_large_content_only_the_first_65_536_characters_are_shown_saved_co_598')) : this.localized($r('app.string.settings_read_only_does_not_change_configuration_hidden_automatically_when_599')))
          .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
      }
      if (!this.secret && this.error) FormAction({ actionId: this.viewId + '-retry', label: this.localized($r('app.string.settings_reload_148')), quiet: true, available: this.available && !this.reading, onAction: (): void => { this.readValue(); } })
      if (this.error) Text(this.error).id(this.viewId + '-error').fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.error_color'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
