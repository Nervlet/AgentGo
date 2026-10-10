import { SavedSecretView } from './SavedSecretView';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { SettingsRow } from './SettingsRow';
import { FormField } from '../../../shared/components/FormField';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SettingsSection } from './SettingsSection';
import { SettingsSaveBar } from './SettingsSaveBar';
import { SettingsHeader } from './SettingsHeader';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { inputMethod } from '@kit.IMEKit';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { ApplicationConfiguration, ConfigurationInteraction } from '../../../core/application/ApplicationConfiguration';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { SshKeyService } from '../../../core/credentials/SshKeyService';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { EditorStatus, credentialEditorDirty } from '../../../shared/model/EditorStatus';

interface CredentialDraft {
  page: string; selectedId: string; name: string; secret: string; passphrase: string; updating: boolean; original?: CredentialInfo;
}
interface CredentialDraftLocation { page: string; selectedId: string; }

@Component
export struct CredentialsPage {
  @Prop hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 700;
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  @Prop selectionMode: boolean = false;
  @Prop selectionKind: string = '';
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
  @State private showCreate: boolean = false;
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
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
  private locationKey(): string { return 'credentials/location/' + (this.selectionMode ? this.selectionKind : 'manage'); }
  private draftKey(): string { return 'credentials/draft/' + (this.page === 'detail' ? this.selectedId : this.page); }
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
      const item = this.items.find((info: CredentialInfo): boolean => info.id === location.selectedId);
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
      if (request.credentialId && !item) throw new Error('凭据已变化，请重新选择');
      if (item) {
        if (request.kind === 'credentialImport' && item.kind !== 'privateKey' || request.kind === 'credentialPassword' && item.kind !== 'password')
          throw new Error('凭据类型与配置请求不一致');
        this.detail(item); if (request.kind !== 'credentialUnlock') this.updating = true;
      } else if (request.kind === 'credentialImport' || request.kind === 'credentialPassword') this.open(request.kind === 'credentialImport' ? 'import' : 'password');
      else this.open('list');
      if (request.name !== undefined && request.kind !== 'credentialUnlock') this.name = request.name;
      if (request.kind === 'credentialUnlock') this.notice = '请点击解锁，完成后返回会话继续任务。';
      this.reportEditorState();
    } catch (error) { this.error = (error as Error).message || '配置请求无效，请重新选择'; }
    this.appliedConfigurationRequest = payload; this.onConfigurationApplied(payload);
  }
  private clearSecrets(): void { this.secret = ''; this.passphrase = ''; }
  private dismissKeyboard(): void {
    try { this.getUIContext().getFocusController().clearFocus(); inputMethod.getController().stopInputSession().catch(() => {}); } catch (_) {}
  }
  private async refresh(): Promise<void> {
    const wasLoaded = this.loaded;
    try { this.items = await ApplicationConfiguration.manager().listCredentials(); this.loaded = true; this.unlocked = CredentialRuntime.vault().isUnlocked(); }
    catch (_) { this.error = '凭据库暂时无法读取，请检查应用存储'; return; }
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
    if (this.page === 'generate') return '生成 SSH 密钥';
    if (this.page === 'import') return '导入 SSH 密钥';
    if (this.page === 'password') return '添加登录密码';
    if (this.page === 'detail') return this.selected()?.kind === 'privateKey' ? '密钥详情' : '密码详情';
    return '密钥与密码';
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
    if (!item) throw new Error('凭据已移除，请重新选择');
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
    if (!this.name.trim()) { this.error = '请给这份凭据起个名称'; return; }
    if (this.page !== 'generate' && !this.secret) { this.error = '请填写凭据内容'; return; }
    this.keepDraft(); this.busy = true; this.error = '';
    // Capture before the system authentication widget temporarily backgrounds the page.
    const name = this.name.trim(); const mode = this.page;
    let secret = this.secret.trim(); let passphrase = this.passphrase;
    if (mode === 'password') secret = this.secret;
    this.dismissKeyboard();
    this.clearSecrets();
    try {
      const info = await ApplicationConfiguration.manager().saveCredential(mode, name, secret, passphrase, (): boolean => this.active);
      if (!info || !this.active) return;
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      await this.refresh(); this.onChanged(); this.detail(info);
      this.notice = mode === 'generate' ? '密钥已生成并安全保存。将下面的公钥添加到远程机器后即可使用。' : '凭据已安全保存，可在 SSH 连接中选择。';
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
    if (!name) { this.error = '请输入凭据名称'; return; }
    if (this.updating && info.kind === 'password' && !replacement) { this.error = '请输入新密码'; return; }
    this.keepDraft(); this.busy = true; this.error = ''; this.clearSecrets();
    this.dismissKeyboard();
    try {
      await ApplicationConfiguration.manager().updateCredential(info, name, replacement, phrase, this.updating);
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      await this.refresh(); this.onChanged(); this.original = this.selected(); this.updating = false; this.notice = '已保存';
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
  private async copyPublic(): Promise<void> {
    const key = this.selected()?.publicKey; if (!key) return;
    try { await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, key)); this.notice = '公钥已复制'; }
    catch (_) { this.error = '公钥复制失败'; }
  }
  @Builder private action(id: string, label: string, action: () => void, icon: string = '') {
    Button({ type: ButtonType.Normal }) {
      if (icon) ActionLabel({ label, icon, textSize: 13, color: id.startsWith('credential-save') ? this.accentContent : $r('app.color.text_primary') })
      else Text(label).fontSize(13).fontColor(id.startsWith('credential-delete') ? $r('app.color.error_color') : $r('app.color.text_primary'))
    }.id(id).height(44).width('100%').padding({ left: 8, right: 8 }).borderRadius(8).accessibilityText(label)
      .backgroundColor(id.startsWith('credential-delete') ? Color.Transparent : $r('app.color.raised_background')).fontColor($r('app.color.text_primary')).enabled(!this.busy).onClick(action)
  }
  @Builder private nameField() {
    FormField({ fieldId: 'credential-name', label: '名称', value: this.name, placeholder: '例如开发机密钥', limit: 80,
      horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, editable: !this.busy,
      onChange: (value: string): void => { this.name = value; } })
  }
  private visibleItems(): CredentialInfo[] {
    return this.items.filter((item: CredentialInfo) => !this.selectionMode || !this.selectionKind || item.kind === this.selectionKind);
  }
  private connectionCount(id: string): number {
    return this.hosts.filter((host: HostProfile) => host.credentialId === id).length;
  }
  private createColumns(): number {
    if (this.viewportWidth < 600) return 1;
    return this.selectionKind === 'privateKey' ? 2 : this.selectionKind === 'password' ? 1 : 3;
  }
  @Builder private credentialRow(item: CredentialInfo) {
    SettingsRow({ rowId: 'credential-item-' + item.id, icon: item.kind === 'password' ? 'lock' : 'key', title: item.name,
      description: this.connectionCount(item.id) > 0 ? this.connectionCount(item.id) + ' 个关联连接' : '尚未绑定连接',
      status: item.kind === 'password' ? '密码' : item.algorithm || 'SSH 密钥', available: !this.busy,
      onOpen: (): void => this.detail(item) })
  }
  @Builder private list() {
    Row({ space: 8 }) {
      WorkbenchIcon({ name: this.unlocked ? 'shield' : 'lock', iconSize: 16, color: $r('app.color.text_secondary') })
      Text(this.unlocked ? '管理已解锁' : '凭据管理已锁定').fontSize(12)
        .fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: this.unlocked ? '立即锁定' : '解锁', icon: this.unlocked ? 'lock' : 'key', textSize: 13 })
      }.id('vault-lock-toggle').height(44).accessibilityText(this.unlocked ? '立即锁定凭据管理' : '解锁凭据管理')
        .padding({ left: 8, right: 8 }).backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.busy)
        .onClick(() => { if (CredentialRuntime.vault().isUnlocked()) { CredentialRuntime.vault().lock(); this.unlocked = false; } else this.unlock(); })
    }.width('100%')
    if (this.showCreate) {
    GridRow({ columns: this.createColumns(), gutter: 8 }) {
      if (!this.selectionKind || this.selectionKind === 'privateKey') {
        GridCol() { this.action('credential-generate', '生成密钥', () => this.open('generate'), 'key') }
        GridCol() { this.action('credential-import', '导入私钥', () => this.open('import'), 'upload') }
      }
      if (!this.selectionKind || this.selectionKind === 'password') {
        GridCol() { this.action('credential-add-password', '添加密码', () => this.open('password'), 'plus') }
      }
    }.id('credential-create-actions').width('100%')
    }
    Row() {
      Text('已保存的凭据').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Text(this.visibleItems().length + ' 项').fontSize(11).fontColor($r('app.color.text_muted'))
    }.width('100%').padding({ top: 4 })
    if (!this.visibleItems().length) {
      Column({ space: 6 }) {
        Text('保存一次，连接时直接使用').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text('密钥和密码在这台设备上加密保存，连接时自动使用；管理凭据时验证身份。')
          .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
      }.id('credentials-empty').width('100%').padding({ top: 24, bottom: 24 }).alignItems(HorizontalAlign.Start)
    } else {
      Column() {
        ForEach(this.visibleItems(), (item: CredentialInfo) => {
          this.credentialRow(item)
        }, (item: CredentialInfo) => item.id)
      }.id('credential-list').width('100%').border({ width: { top: 0.5 }, color: $r('app.color.settings_divider') })
    }
    Text('锁定不影响现有连接。离开 App 超过 30 秒后，管理凭据需重新验证。')
      .fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
  }
  @Builder private editor() {
    this.nameField()
    if (this.page === 'generate') {
      Text('Ed25519').fontSize(14).fontColor($r('app.color.text_primary'))
      Text('在手机上生成新的 SSH 密钥。私钥加密保存在本机，生成后可复制公钥。').fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
    } else if (this.page === 'import') {
      this.action('credential-choose-file', '选择私钥文件', () => this.chooseFile(), 'upload')
      TextArea({ text: this.secret, placeholder: '也可以粘贴完整的 OpenSSH / PEM 私钥' }).id('credential-private-key').height(136)
        .fontSize(12).fontFamily('monospace').maxLength(65536).backgroundColor($r('app.color.component_inset'))
        .fontColor($r('app.color.text_primary')).onChange((value: string) => { this.secret = value; })
      TextInput({ text: this.passphrase, placeholder: '私钥口令（如有）' }).id('credential-passphrase').height(44).type(InputType.Password)
        .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary')).onChange((value: string) => { this.passphrase = value; })
      Text('支持 Ed25519、RSA。加密 OpenSSH 私钥的口令将在 SSH 连接时验证。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
    } else {
      TextInput({ text: this.secret, placeholder: 'SSH 登录密码' }).id('credential-password').height(44).type(InputType.Password)
        .maxLength(4096).backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary')).onChange((value: string) => { this.secret = value; })
    }
    SettingsSaveBar({ actionId: 'credential-save-new', label: this.page === 'generate' ? '生成并保存' : '保存凭据',
      status: '凭据加密保存在本机', actionEnabled: true, busy: this.busy, onSave: () => this.saveNew() })
  }
  @Builder private details() {
    this.nameField()
    SavedSecretView({ viewId: 'credential-saved-secret', label: this.selected()?.kind === 'privateKey' ? '私钥' : '密码',
      identity: JSON.stringify([this.selectedId, this.selected()]), available: !this.busy,
      load: (): Promise<string> => this.readSavedCredential() })
    if (this.selected()?.encryptedKey) {
      SavedSecretView({ viewId: 'credential-saved-passphrase', label: '私钥口令', identity: JSON.stringify([this.selectedId, this.selected()]),
        available: !this.busy, load: (): Promise<string> => this.readSavedCredential(true) })
    }
    if (this.selected()?.kind === 'privateKey') {
      Text(this.selected()?.algorithm ?? '').fontSize(13).fontColor($r('app.color.text_primary'))
      Text(this.selected()?.fingerprint ?? '').id('credential-fingerprint').fontSize(12).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary'))
      Text('公钥').fontSize(12).fontColor($r('app.color.text_secondary'))
      Text(this.selected()?.publicKey ?? '').id('credential-public-key').fontSize(11).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL)
        .padding(12).width('100%').backgroundColor($r('app.color.component_inset')).borderRadius(8).fontColor($r('app.color.text_primary'))
      this.action('credential-copy-public', '复制公钥', () => this.copyPublic(), 'copy')
      Text('将公钥添加到远程账户的 ~/.ssh/authorized_keys，然后在 SSH 连接中选择这把密钥。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
    }
    if (this.selected()?.kind === 'password' || this.selected()?.encryptedKey) {
      this.action('credential-update-secret', this.selected()?.kind === 'password' ? '更新保存的密码' : '更新私钥口令', () => { this.updating = !this.updating; this.clearSecrets(); }, 'edit')
      if (this.updating) {
        TextInput({ text: this.selected()?.kind === 'password' ? this.secret : this.passphrase, placeholder: '输入新的密码或口令' })
          .id('credential-replacement').height(44).type(InputType.Password).maxLength(4096)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
          .onChange((value: string) => { if (this.selected()?.kind === 'password') this.secret = value; else this.passphrase = value; })
      }
    }
    SettingsSaveBar({ actionId: 'credential-save-detail', status: this.editorStatus().dirty ? '有未保存的更改' : '已保存',
      actionEnabled: this.editorStatus().dirty, busy: this.busy, onSave: () => this.saveDetail() })
    if (this.selectionMode && (!this.selectionKind || this.selected()?.kind === this.selectionKind)) {
      Button('使用此凭据', { type: ButtonType.Normal }).id('credential-use-selected').height(44).width('100%').fontSize(14).borderRadius(8)
        .backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
        .enabled(!this.busy && !this.editorStatus().dirty).onClick(() => { const item = this.selected(); if (item) this.onSelected(item); })
      if (this.editorStatus().dirty) Text('先保存修改，再使用此凭据。').fontSize(12).fontColor($r('app.color.text_secondary'))
    }
    Text('关联连接 · ' + this.references().length).fontSize(12).fontColor($r('app.color.text_secondary'))
    ForEach(this.references(), (host: HostProfile) => {
      Text(host.name + ' · ' + host.username + '@' + host.hostname).fontSize(12).fontColor($r('app.color.text_primary'))
    }, (host: HostProfile) => host.id)
    if (!this.references().length) Text('尚未绑定，可在 SSH 连接的认证设置中选择。').fontSize(12).fontColor($r('app.color.text_muted'))
    this.action('credential-delete', '删除本机凭据', () => { this.deleting = !this.deleting; }, 'trash')
    if (this.deleting) {
      Text('将删除本机保存的凭据，并解除 ' + this.references().length + ' 个连接的绑定。远程机器上的公钥和已连接的终端保持不变。')
        .fontSize(12).lineHeight(19).fontColor($r('app.color.warning_color'))
      this.action('credential-delete-confirm', '确认删除', () => this.remove())
    }
  }
  build() {
    Column() {
      SettingsHeader({ title: this.title(), backLabel: this.page === 'list' ? '设置' : '密钥与密码',
        backVisible: this.rootBackVisible || this.page !== 'list', actionEnabled: !this.busy,
        actionLabel: this.page === 'list' ? '添加' : '', actionId: 'credential-add',
        onBack: () => this.back(), onAction: () => { this.showCreate = !this.showCreate; } })

      Scroll() {
        Column({ space: 12 }) {
          if (this.page === 'list') this.list()
          else if (this.page === 'detail') SettingsSection({ title: '凭据信息', body: () => { this.details(); } })
          else SettingsSection({ title: this.page === 'generate' ? '生成新密钥' : '登录凭据', body: () => { this.editor(); } })
          if (this.editorStatus().dirty) {
            Text('草稿自动保留，保存后生效').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
            Button('放弃草稿', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).backgroundColor(Color.Transparent).onClick((): void => this.discardDraft())
          }
          if (this.busy) LoadingProgress().width(24).height(24)
          if (this.error) Text(this.error).id('credential-error').fontSize(12).lineHeight(19).fontColor($r('app.color.error_color'))
          if (this.notice) Text(this.notice).id('credential-notice').fontSize(12).lineHeight(19).fontColor($r('app.color.success_color'))
        }.padding({ left: 20, right: 20, bottom: 24 }).width('100%').alignItems(HorizontalAlign.Start).enabled(!this.busy)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart)
    }.id('credentials-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
