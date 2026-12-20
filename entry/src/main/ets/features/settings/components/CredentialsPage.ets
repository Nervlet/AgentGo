import { localized } from '../../../shared/i18n/Localization';
import { SavedSecretView } from './SavedSecretView';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { SettingsRow } from './SettingsRow';
import { FormField } from '../../../shared/components/FormField';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { settingsContentMaxWidth } from '../model/SettingsLayout';
import { SettingsSection } from './SettingsSection';
import { SettingsSaveBar } from './SettingsSaveBar';
import { PageHeader } from '../../../shared/components/PageHeader';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { common } from '@kit.AbilityKit';
import { writeLocalPlainText } from '../../../shared/components/LocalSelectionCopy';
import { inputMethod } from '@kit.IMEKit';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { ApplicationConfiguration, ConfigurationInteraction } from '../../../core/application/ApplicationConfiguration';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { SshKeyService } from '../../../core/credentials/SshKeyService';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { EditorStatus, credentialEditorDirty } from '../../../shared/model/EditorStatus';

interface CredentialDraft {
  page: string; selectedId: string; name: string; secret: string; passphrase: string; updating: boolean; original?: CredentialInfo;
}
interface CredentialDraftLocation { page: string; selectedId: string; }

@Component
export struct CredentialsPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 700;
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  @Prop selectionMode: boolean = false;
  @Prop selectionKind: string = '';
  @Prop deviceOnlySelection: boolean = false;
  @Prop @Watch('applyConfigurationRequest') configurationRequest: string = '';
  onConfigurationApplied: (request: string) => void = (_request: string): void => {};
  onEditorState: (status: EditorStatus) => void = (_status: EditorStatus): void => {};
  onLeaveAllowed: (requestId: number) => void = (_requestId: number): void => {};
  onLeaveCancelled: (requestId: number) => void = (_requestId: number): void => {};
  onSelected: (credential: CredentialInfo) => void = (_credential: CredentialInfo): void => {};
  @Prop @Watch('onBackRequest') backRequest: number = 0;
  onClose: () => void = (): void => {};
  onChanged: () => void = (): void => {};
  onDeleted: (id: string) => void = (_id: string): void => {};
  @State private items: CredentialInfo[] = [];
  private loaded: boolean = false;
  private appliedConfigurationRequest: string = '';
  @State @Watch('reportEditorState') private page: string = 'list';
  @State private selectedId: string = '';
  @State @Watch('reportEditorState') private name: string = '';
  @State @Watch('reportEditorState') private secret: string = '';
  @State @Watch('reportEditorState') private passphrase: string = '';
  @State private error: string = '';
  @State private notice: string = '';
  @State @Watch('reportEditorState') private busy: boolean = false;
  @State private unlocked: boolean = false;
  @State private deleting: boolean = false;
  @State private emptyAddMenuOpen: boolean = false;
  @State @Watch('reportEditorState') private updating: boolean = false;
  private active: boolean = true;
  private restoringDraft: boolean = false;
  private original?: CredentialInfo;
  private lockTimer: number = -1;
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  aboutToAppear(): void {
    this.active = true; this.refresh(); this.reportEditorState();
    this.lockTimer = setInterval(() => { this.unlocked = CredentialRuntime.vault().isUnlocked(); }, 1000);
  }
  aboutToDisappear(): void { this.keepDraft(); SettingsDrafts.flush(); this.active = false; this.clearSecrets(); if (this.lockTimer !== -1) clearInterval(this.lockTimer); this.onEditorState({ dirty: false, busy: false }); }
  private editorStatus(): EditorStatus {
    return { dirty: credentialEditorDirty(this.page, this.name, this.original?.name ?? '',
      this.secret.length > 0, this.passphrase.length > 0, this.updating), busy: this.busy };
  }
  private reportEditorState(): void { if (this.active) { this.keepDraft(); this.onEditorState(this.editorStatus()); } }
  private localCreation(): boolean { return this.selectionMode && this.deviceOnlySelection; }
  private locationKey(): string {
    return 'credentials/location/' + (this.selectionMode ? (this.localCreation() ? 'local-' : '') + this.selectionKind : 'manage');
  }
  private draftKey(): string {
    return 'credentials/draft/' + (this.page === 'detail' ? this.selectedId : (this.localCreation() ? 'local-' : '') + this.page);
  }
  private keepDraft(): void {
    if (!this.active || !this.loaded || this.busy || !this.foreground || this.restoringDraft) return;
    SettingsDrafts.put(this.locationKey(), JSON.stringify({ page: this.page, selectedId: this.selectedId } as CredentialDraftLocation));
    if (this.page === 'list') return;
    if (!this.editorStatus().dirty) { SettingsDrafts.remove(this.draftKey()); return; }
    const draft: CredentialDraft = { page: this.page, selectedId: this.selectedId, name: this.name, secret: this.secret,
      passphrase: this.passphrase, updating: this.updating, original: this.original };
    SettingsDrafts.put(this.draftKey(), JSON.stringify(draft));
  }
  private restoreDraft(): void {
    const draft = SettingsDrafts.read<CredentialDraft>(this.draftKey());
    if (!draft) return;
    this.restoringDraft = true; this.name = draft.name; this.secret = draft.secret; this.passphrase = draft.passphrase;
    this.updating = draft.updating; this.original = draft.original; this.restoringDraft = false;
  }
  private restoreLocation(): void {
    const location = SettingsDrafts.read<CredentialDraftLocation>(this.locationKey());
    if (!location || this.configurationRequest) return;
    if (location.page === 'detail') {
      const item = this.visibleItems().find((info: CredentialInfo): boolean => info.id === location.selectedId);
      if (item) this.detail(item);
    } else if (['generate', 'import', 'password'].includes(location.page)) this.open(location.page);
  }
  private discardDraft(): void {
    SettingsDrafts.remove(this.draftKey()); this.restoringDraft = true;
    const item = this.selected(); if (item) this.detail(item); else this.open(this.page);
    this.restoringDraft = false;
  }
  private requestLeave(): void { this.tryLeave(this.leaveRequest); }
  private tryLeave(requestId: number): void {
    if (this.busy) { if (requestId > 0) this.onLeaveCancelled(requestId); return; }
    this.dismissKeyboard(); this.keepDraft(); SettingsDrafts.flush();
    if (requestId > 0) this.onLeaveAllowed(requestId); else this.performBack();
  }
  private onBackRequest(): void { this.back(); }
  private foregroundChanged(): void {
    this.unlocked = CredentialRuntime.vault().isUnlocked();
    if (!this.foreground) { this.restoringDraft = true; this.clearSecrets(); this.restoringDraft = false; SettingsDrafts.flush(); }
    else { if (!this.busy) this.restoreDraft(); this.applyConfigurationRequest(); }
  }
  private applyConfigurationRequest(): void {
    if (!this.configurationRequest) { this.appliedConfigurationRequest = ''; return; }
    if (!this.active || !this.foreground || !this.loaded || this.busy) return;
    const payload = this.configurationRequest;
    if (payload === this.appliedConfigurationRequest) return;
    try {
      const request = JSON.parse(payload) as ConfigurationInteraction;
      if (!request.kind.startsWith('credential')) return;
      const item = request.credentialId ? this.items.find((info: CredentialInfo) => info.id === request.credentialId) : undefined;
      if (request.credentialId && !item) throw new Error(this.localized($r('app.string.settings_credentials_changed_select_them_again_342')));
      if (item) {
        if (request.kind === 'credentialImport' && item.kind !== 'privateKey' || request.kind === 'credentialPassword' && item.kind !== 'password')
          throw new Error(this.localized($r('app.string.settings_credential_type_does_not_match_the_configuration_request_343')));
        this.detail(item); if (request.kind !== 'credentialUnlock') this.updating = true;
      } else if (request.kind === 'credentialImport' || request.kind === 'credentialPassword') this.open(request.kind === 'credentialImport' ? 'import' : 'password');
      else this.open('list');
      if (request.name !== undefined && request.kind !== 'credentialUnlock') this.name = request.name;
      if (request.kind === 'credentialUnlock') this.notice = this.localized($r('app.string.settings_select_unlock_then_return_to_the_session_to_continue_344'));
      this.reportEditorState();
    } catch (error) { this.error = (error as Error).message || this.localized($r('app.string.settings_invalid_configuration_request_select_again_127')); }
    this.appliedConfigurationRequest = payload; this.onConfigurationApplied(payload);
  }
  private clearSecrets(): void { this.secret = ''; this.passphrase = ''; }
  private dismissKeyboard(): void {
    try { this.getUIContext().getFocusController().clearFocus(); inputMethod.getController().stopInputSession().catch(() => {}); } catch (_) {}
  }
  private async refresh(): Promise<void> {
    const wasLoaded = this.loaded;
    try { this.items = await ApplicationConfiguration.manager().listCredentials(); this.loaded = true; this.unlocked = CredentialRuntime.vault().isUnlocked(); }
    catch (_) { this.error = this.localized($r('app.string.settings_cannot_read_the_credential_store_check_app_storage_345')); return; }
    if (!wasLoaded) this.restoreLocation();
    this.applyConfigurationRequest();
  }
  private selected(): CredentialInfo | undefined { return this.items.find((item: CredentialInfo) => item.id === this.selectedId); }
  private references(): HostProfile[] { return this.hosts.filter((host: HostProfile) => host.credentialId === this.selectedId); }
  private back(): void { this.tryLeave(0); }
  private performBack(): void {
    if (this.busy) return;
    this.dismissKeyboard(); this.keepDraft(); this.restoringDraft = true;
    this.clearSecrets(); this.error = ''; this.notice = ''; this.deleting = false; this.updating = false;
    if (this.page === 'list') this.onClose(); else { this.page = 'list'; this.selectedId = ''; this.name = ''; }
    this.restoringDraft = false; this.reportEditorState();
  }
  private title(): string {
    if (this.page === 'generate') return this.localized($r('app.string.settings_generate_ssh_key_346'));
    if (this.page === 'import') return this.localized($r('app.string.settings_import_ssh_key_347'));
    if (this.page === 'password') return this.localized($r('app.string.settings_add_login_password_348'));
    if (this.page === 'detail') return this.selected()?.kind === 'privateKey' ? this.localized($r('app.string.settings_key_details_349')) : this.localized($r('app.string.settings_password_details_350'));
    return this.localized($r('app.string.settings_keys_passwords_50'));
  }
  private open(page: string): void {
    this.keepDraft(); this.restoringDraft = true; this.original = undefined;
    this.clearSecrets(); this.name = ''; this.selectedId = ''; this.error = ''; this.notice = ''; this.page = page; this.updating = false;
    this.restoreDraft(); this.restoringDraft = false; this.reportEditorState();
  }
  private detail(item: CredentialInfo): void {
    this.keepDraft(); this.restoringDraft = true; this.original = item;
    this.clearSecrets(); this.name = item.name; this.selectedId = item.id; this.error = ''; this.notice = '';
    this.deleting = false; this.updating = false; this.page = 'detail';
    this.restoreDraft(); this.restoringDraft = false; this.reportEditorState();
  }
  private async readSavedCredential(passphrase: boolean = false): Promise<string> {
    const item = this.selected();
    if (!item) throw new Error(this.localized($r('app.string.settings_credentials_removed_select_again_351')));
    const value = await CredentialRuntime.vault().read(item.id, item.kind, false);
    try { return passphrase ? value.passphrase : value.secret; }
    finally { value.secret = ''; value.passphrase = ''; }
  }
  private async unlock(): Promise<void> {
    this.busy = true; this.error = '';
    try { await CredentialRuntime.vault().unlock(); this.unlocked = true; }
    catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }
  private async chooseFile(): Promise<void> {
    this.error = '';
    try {
      const text = await SshKeyService.chooseFile(this.getUIContext().getHostContext() as common.UIAbilityContext);
      if (text && this.active) this.secret = text;
    } catch (error) { this.error = (error as Error).message; }
  }
  private async saveNew(): Promise<void> {
    if (!this.name.trim()) { this.error = this.localized($r('app.string.settings_give_this_credential_a_name_352')); return; }
    if (this.page !== 'generate' && !this.secret) { this.error = this.localized($r('app.string.settings_enter_the_credential_content_353')); return; }
    this.keepDraft(); this.busy = true; this.error = '';
    // Capture before the system authentication widget temporarily backgrounds the page.
    const name = this.name.trim(); const mode = this.page;
    let secret = this.secret.trim(); let passphrase = this.passphrase;
    if (mode === 'password') secret = this.secret;
    this.dismissKeyboard();
    this.clearSecrets();
    try {
      const info = await ApplicationConfiguration.manager().saveCredential(mode, name, secret, passphrase,
        (): boolean => this.active, this.localCreation());
      if (!info || !this.active) return;
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      await this.refresh(); this.onChanged(); this.detail(info);
      this.notice = mode === 'generate' ? this.localized($r('app.string.settings_key_generated_and_saved_securely_add_the_public_key_below_to_your_354')) : this.localized($r('app.string.settings_credentials_saved_securely_select_them_in_ssh_connections_355'));
    } catch (error) {
      if (this.active) {
        this.error = (error as Error).message;
        if (this.foreground) { this.secret = mode === 'generate' ? '' : secret; this.passphrase = passphrase; }
      }
    }
    finally { secret = ''; passphrase = ''; this.busy = false; }
  }
  private async saveDetail(): Promise<void> {
    const info = this.original; if (!info) return;
    const name = this.name.trim(); let replacement = this.secret; let phrase = this.passphrase;
    if (!name) { this.error = this.localized($r('app.string.settings_enter_a_credential_name_356')); return; }
    if (this.updating && info.kind === 'password' && !replacement) { this.error = this.localized($r('app.string.settings_enter_a_new_password_357')); return; }
    this.keepDraft(); this.busy = true; this.error = ''; this.clearSecrets();
    this.dismissKeyboard();
    try {
      await ApplicationConfiguration.manager().updateCredential(info, name, replacement, phrase, this.updating);
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      await this.refresh(); this.onChanged(); this.original = this.selected(); this.updating = false; this.notice = this.localized($r('app.string.settings_saved_225'));
    } catch (error) {
      if (this.active) {
        this.error = (error as Error).message;
        if (this.foreground && this.updating) { this.secret = replacement; this.passphrase = phrase; }
      }
    }
    finally { replacement = ''; phrase = ''; this.busy = false; }
  }
  private async remove(): Promise<void> {
    this.busy = true; this.error = '';
    try {
      const id = this.selectedId; await ApplicationConfiguration.manager().removeCredential(id, this.selected()?.name); this.onDeleted(id); SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      await this.refresh(); this.onChanged(); this.page = 'list'; this.selectedId = ''; this.deleting = false;
    } catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }
  private copyPublic(): void {
    const key = this.selected()?.publicKey; if (!key) return;
    try {
      writeLocalPlainText(key);
      this.error = ''; this.notice = this.localized($r('app.string.settings_public_key_copied_358'));
    } catch (_) { this.error = this.localized($r('app.string.settings_could_not_copy_public_key_359')); }
  }
  @Builder private action(id: string, label: string, action: () => void, icon: string = '') {
    FormAction({ actionId: id, label, icon, available: !this.busy, onAction: action })
  }
  @Builder private nameField() {
    FormField({ fieldId: 'credential-name', label: this.localized($r('app.string.settings_name_360')), value: this.name, placeholder: this.localized($r('app.string.settings_for_example_development_machine_key_361')), limit: 80,
      horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, editable: !this.busy,
      onChange: (value: string): void => { this.name = value; } })
  }
  private visibleItems(): CredentialInfo[] {
    return this.items.filter((item: CredentialInfo) => !this.selectionMode ||
      ((!item.deviceOnly || this.deviceOnlySelection) && (!this.selectionKind || item.kind === this.selectionKind)));
  }
  private connectionCount(id: string): number {
    return this.hosts.filter((host: HostProfile) => host.credentialId === id).length;
  }
  @Builder private credentialRow(item: CredentialInfo) {
    SettingsRow({ rowId: 'credential-item-' + item.id, icon: item.kind === 'password' ? 'lock' : 'key', title: item.name,
      description: item.deviceOnly ? this.localized($r('app.string.settings_only_this_device')) :
         this.connectionCount(item.id) > 0 ? '' : this.localized($r('app.string.settings_no_linked_connections_363')),
      status: item.kind === 'password' ? this.localized($r('app.string.settings_password_364')) : item.algorithm || this.localized($r('app.string.settings_ssh_key_365')), available: !this.busy,
      onOpen: (): void => this.detail(item) })
  }
  @Builder private list() {
    Row({ space: ComponentMetrics.spaceSm }) {
      // The lock state only needs explaining while it blocks management.
      if (!this.unlocked) WorkbenchIcon({ name: 'lock', iconSize: ComponentMetrics.iconInline, color: $r('app.color.text_secondary') })
      Text(this.unlocked ? '' : this.localized($r('app.string.settings_credential_management_locked_367'))).fontSize(ComponentMetrics.typeCaption)
        .lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      FormAction({ actionId: 'vault-lock-toggle', quiet: true, icon: this.unlocked ? 'lock' : 'key', available: !this.busy,
        label: this.unlocked ? this.localized($r('app.string.settings_lock_now_368')) : this.localized($r('app.string.settings_unlock_369')),
        accessibilityLabel: this.unlocked ? this.localized($r('app.string.settings_lock_credential_management_now_370')) : this.localized($r('app.string.settings_unlock_credential_management_371')),
        onAction: (): void => { if (CredentialRuntime.vault().isUnlocked()) { CredentialRuntime.vault().lock(); this.unlocked = false; } else this.unlock(); } })
    }.width('100%')
    Text(this.localized($r('app.string.settings_saved_credentials_375'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      .width('100%').padding({ top: ComponentMetrics.spaceXs })
    if (!this.visibleItems().length) {
      Column({ space: ComponentMetrics.spaceXs }) {
        Text(this.localized($r('app.string.settings_save_once_reuse_for_connections_377'))).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(this.localized($r('app.string.settings_keys_and_passwords_are_encrypted_on_this_device_and_used_automati_378')))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        FormAction({ actionId: 'credentials-empty-add', label: this.localized($r('app.string.settings_add_185')), icon: 'plus', primary: true,
          available: !this.busy, onAction: (): void => this.addFromEmpty() })
          .bindMenu(this.emptyAddMenuOpen && !this.busy, this.creationMenu(), { placement: Placement.BottomLeft,
            onDisappear: (): void => { this.emptyAddMenuOpen = false; } })
      }.id('credentials-empty').width('100%').padding({ top: ComponentMetrics.spaceXl, bottom: ComponentMetrics.spaceXl }).alignItems(HorizontalAlign.Start)
    } else {
      Column() {
        ForEach(this.visibleItems(), (item: CredentialInfo) => {
          this.credentialRow(item)
        }, (item: CredentialInfo) => item.id)
      }.id('credential-list').width('100%')
        .padding(ComponentMetrics.spaceXs).backgroundColor($r('app.color.settings_group')).borderRadius(ComponentMetrics.surfaceRadius)
        .border({ width: 0.5, color: $r('app.color.settings_divider') })
    }
  }
  @Builder private fieldLabel(label: string) {
    Text(label).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
  }
  private openCreation(page: string): void {
    this.emptyAddMenuOpen = false;
    const kind = page === 'password' ? 'password' : 'privateKey';
    if (this.busy || this.page !== 'list' || (this.selectionKind && this.selectionKind !== kind)) return;
    this.open(page);
  }
  private addFromEmpty(): void {
    if (this.busy) return;
    if (this.selectionKind === 'password') this.openCreation('password');
    else this.emptyAddMenuOpen = true;
  }
  /** A password-only picker goes straight to its form; both menu anchors share the other choices. */
  private creationMenu(): MenuElement[] {
    if (this.selectionKind && this.selectionKind !== 'privateKey') return [];
    const items: MenuElement[] = [
      { value: this.localized($r('app.string.settings_generate_key_372')), action: (): void => this.openCreation('generate') },
      { value: this.localized($r('app.string.settings_import_private_key_373')), action: (): void => this.openCreation('import') }
    ];
    if (!this.selectionKind) {
      items.push({ value: this.localized($r('app.string.settings_add_password_374')), action: (): void => this.openCreation('password') });
    }
    return items;
  }
  @Builder private editor() {
    this.nameField()
    if (this.page === 'generate') {
      this.fieldLabel(this.localized($r('app.string.settings_key_type')))
      Text('Ed25519').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
      Text(this.localized($r('app.string.settings_generate_a_new_ssh_key_on_your_phone_the_private_key_is_encrypted_380'))).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
    } else if (this.page === 'import') {
      this.action('credential-choose-file', this.localized($r('app.string.settings_choose_private_key_file_381')), () => this.chooseFile(), 'upload')
      this.fieldLabel(this.localized($r('app.string.settings_private_key_389')))
      TextArea({ text: this.secret, placeholder: this.localized($r('app.string.settings_or_paste_the_complete_openssh_pem_private_key_382')) }).id('credential-private-key').height(136)
        .fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').maxLength(65536).borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.component_inset'))
        .fontColor($r('app.color.text_primary')).onChange((value: string) => { this.secret = value; })
      this.fieldLabel(this.localized($r('app.string.settings_private_key_passphrase_optional')))
      TextInput({ text: this.passphrase }).id('credential-passphrase').constraintSize({ minHeight: ComponentMetrics.touchSize }).type(InputType.Password)
        .borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
        .accessibilityText(this.localized($r('app.string.settings_private_key_passphrase_optional'))).onChange((value: string) => { this.passphrase = value; })
      Text(this.localized($r('app.string.settings_supports_ed25519_and_rsa_passphrases_for_encrypted_openssh_keys_a_384'))).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_muted'))
    } else {
      this.fieldLabel(this.localized($r('app.string.settings_ssh_login_password_385')))
      TextInput({ text: this.secret }).id('credential-password').accessibilityText(this.localized($r('app.string.settings_ssh_login_password_385'))).constraintSize({ minHeight: ComponentMetrics.touchSize }).type(InputType.Password)
        .maxLength(4096).borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary')).onChange((value: string) => { this.secret = value; })
    }
    SettingsSaveBar({ actionId: 'credential-save-new', label: this.page === 'generate' ? this.localized($r('app.string.settings_generate_and_save_386')) : this.localized($r('app.string.settings_save_credentials_387')),
      status: this.localized($r('app.string.settings_credentials_are_encrypted_on_this_device_388')), actionEnabled: true, busy: this.busy, onSave: () => this.saveNew() })
  }
  @Builder private details() {
    this.nameField()
    SavedSecretView({ viewId: 'credential-saved-secret', label: this.selected()?.kind === 'privateKey' ? this.localized($r('app.string.settings_private_key_389')) : this.localized($r('app.string.settings_password_364')),
      identity: JSON.stringify([this.selectedId, this.selected()]), available: !this.busy,
      load: (): Promise<string> => this.readSavedCredential() })
    if (this.selected()?.encryptedKey) {
      SavedSecretView({ viewId: 'credential-saved-passphrase', label: this.localized($r('app.string.settings_private_key_passphrase_390')), identity: JSON.stringify([this.selectedId, this.selected()]),
        available: !this.busy, load: (): Promise<string> => this.readSavedCredential(true) })
    }
    if (this.selected()?.kind === 'privateKey') {
      this.fieldLabel(this.localized($r('app.string.settings_key_type')))
      Text(this.selected()?.algorithm ?? '').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
      this.fieldLabel(this.localized($r('app.string.settings_key_fingerprint')))
      Text(this.selected()?.fingerprint ?? '').id('credential-fingerprint').fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary'))
      Text(this.localized($r('app.string.settings_public_key_391'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      Text(this.selected()?.publicKey ?? '').id('credential-public-key').fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL)
        .padding(ComponentMetrics.spaceMd).width('100%').backgroundColor($r('app.color.component_inset')).borderRadius(ComponentMetrics.controlRadius).fontColor($r('app.color.text_primary'))
      this.action('credential-copy-public', this.localized($r('app.string.settings_copy_public_key_392')), () => this.copyPublic(), 'copy')
      Text(this.localized($r('app.string.settings_add_the_public_key_to_ssh_authorized_keys_on_the_remote_account_t_393'))).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
    }
    if (this.selected()?.kind === 'password' || this.selected()?.encryptedKey) {
      this.action('credential-update-secret', this.selected()?.kind === 'password' ? this.localized($r('app.string.settings_update_saved_password_394')) : this.localized($r('app.string.settings_update_private_key_passphrase_395')), () => { this.updating = !this.updating; this.clearSecrets(); }, 'edit')
      if (this.updating) {
        this.fieldLabel(this.selected()?.kind === 'password' ? this.localized($r('app.string.settings_new_password')) : this.localized($r('app.string.settings_new_passphrase')))
        TextInput({ text: this.selected()?.kind === 'password' ? this.secret : this.passphrase })
          .id('credential-replacement').accessibilityText(this.selected()?.kind === 'password' ? this.localized($r('app.string.settings_new_password')) : this.localized($r('app.string.settings_new_passphrase'))).constraintSize({ minHeight: ComponentMetrics.touchSize }).type(InputType.Password).maxLength(4096)
          .borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
          .onChange((value: string) => { if (this.selected()?.kind === 'password') this.secret = value; else this.passphrase = value; })
      }
    }
    SettingsSaveBar({ actionId: 'credential-save-detail', status: this.editorStatus().dirty ? this.localized($r('app.string.settings_unsaved_changes_397')) : this.localized($r('app.string.settings_saved_225')),
      actionEnabled: this.editorStatus().dirty, busy: this.busy, onSave: () => this.saveDetail() })
    if (this.selectionMode && this.visibleItems().some((item: CredentialInfo) => item.id === this.selectedId)) {
      FormAction({ actionId: 'credential-use-selected', label: this.localized($r('app.string.settings_use_this_credential_398')), primary: true,
        available: !this.busy && !this.editorStatus().dirty, onAction: (): void => { const item = this.selected(); if (item) this.onSelected(item); } })
      if (this.editorStatus().dirty) Text(this.localized($r('app.string.settings_save_changes_before_using_this_credential_399'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
    }
    Text(this.localized($r('app.string.settings_references_count'), this.references().length)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
    ForEach(this.references(), (host: HostProfile) => {
      Text(host.name + ' · ' + host.username + '@' + host.hostname).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary'))
    }, (host: HostProfile) => host.id)
    if (!this.references().length) Text(this.localized($r('app.string.settings_not_linked_yet_select_it_in_the_authentication_settings_of_an_ssh_401'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
    FormAction({ actionId: 'credential-delete', label: this.localized($r('app.string.settings_delete_local_credentials_402')), icon: 'trash', quiet: true, destructive: true,
      available: !this.busy, onAction: (): void => { this.deleting = !this.deleting; } })
    if (this.deleting) {
      Text(this.localized($r('app.string.settings_delete_credential_explanation'), this.references().length))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.warning_color'))
      FormAction({ actionId: 'credential-delete-confirm', label: this.localized($r('app.string.settings_confirm_delete_405')), destructive: true,
        available: !this.busy, onAction: (): void => { this.remove(); } })
    }
  }
  build() {
    Column() {
      PageHeader({ settingsStyle: true,
        title: this.title(), level: this.page === 'list' ? 2 : 3, backLabel: this.page === 'list' ? this.localized($r('app.string.settings_settings_184')) : this.localized($r('app.string.settings_keys_passwords_50')),
        backVisible: this.rootBackVisible || this.page !== 'list', actionEnabled: !this.busy,
        actionLabel: this.page === 'list' ? this.localized($r('app.string.settings_add_185')) : '', actionId: 'credential-add',
        actionMenu: this.page === 'list' ? this.creationMenu() : [],
        onBack: () => this.back(), onAction: (): void => this.openCreation('password') }).margin({ bottom: ComponentMetrics.spaceLg })

      Scroll() {
        Column({ space: ComponentMetrics.spaceMd }) {
          if (this.page === 'list') this.list()
          else if (this.page === 'detail') SettingsSection({ title: this.localized($r('app.string.settings_credential_information_406')), body: () => { this.details(); } })
          else SettingsSection({ title: this.page === 'generate' ? this.localized($r('app.string.settings_generate_new_key_407')) : this.localized($r('app.string.settings_login_credentials_408')), body: () => { this.editor(); } })
          if (this.editorStatus().dirty) {
            FormAction({ actionId: 'credential-discard-draft', label: this.localized($r('app.string.settings_discard_draft_174')), quiet: true, onAction: (): void => this.discardDraft() })
          }
          if (this.busy) LoadingProgress().width(ComponentMetrics.spaceXl).height(ComponentMetrics.spaceXl)
          if (this.error) FormFeedback({ message: this.error, error: true }).id('credential-error')
          if (this.notice) FormFeedback({ message: this.notice }).id('credential-notice')
        }.padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl }).width('100%').alignItems(HorizontalAlign.Start).enabled(!this.busy)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.id('credentials-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
      .constraintSize({ maxWidth: settingsContentMaxWidth(this.page === 'list' && !this.selectionMode ? 'list' : 'form') })
  }
}
