import { common } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import {
  AgentAccountInfo, AgentAccountInput, AgentAccountValidation, AgentProvider,
  agentProviderLabel, agentValidationLabel, defaultAgentBaseUrl, agentAccountDirty,
  DEFAULT_AGENT_PROVIDER, agentProviderHint,
  agentSupportsValidation, validAgentProvider
} from '../../../core/agent/AgentAccount';
import { AGENT_PROVIDER_PROFILES, AgentProviderProfile } from '../../../core/agent/AgentProviderCatalog';
import { EditorStatus, editorLeaveDecision } from '../../../shared/model/EditorStatus';
import { AgentAccountRuntime } from '../../../core/agent/AgentAccountRuntime';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

@Component
export struct AgentAccountsPage {
  @Prop viewportWidth: number = 700;
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  @Prop @Watch('onBackRequest') backRequest: number = 0;
  onClose: () => void = (): void => {};
  onChanged: () => void = (): void => {};
  onDeleted: (id: string) => void = (_id: string): void => {};
  onEditorState: (status: EditorStatus) => void = (_status: EditorStatus): void => {};
  onLeaveAllowed: (requestId: number) => void = (_requestId: number): void => {};
  onLeaveCancelled: (requestId: number) => void = (_requestId: number): void => {};
  onVerify: (account: AgentAccountInfo) => Promise<AgentAccountValidation> =
    async (_account: AgentAccountInfo): Promise<AgentAccountValidation> => {
      throw new Error('请先连接一台 SSH 机器，再验证模型配置');
    };

  @State private items: AgentAccountInfo[] = [];
  @State private loaded: boolean = false;
  @State @Watch('reportEditorState') private page: string = 'list';
  @State private selectedId: string = '';
  @State @Watch('reportEditorState') private provider: AgentProvider = DEFAULT_AGENT_PROVIDER;
  @State @Watch('reportEditorState') private baseUrl: string = defaultAgentBaseUrl(DEFAULT_AGENT_PROVIDER);
  @State @Watch('reportEditorState') private apiKey: string = '';
  @State @Watch('reportEditorState') private busy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private deleting: boolean = false;
  @State private leaveConfirm: boolean = false;
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  private active: boolean = true;
  private pendingLeave: number = 0;
  private pendingPage: string = '';

  aboutToAppear(): void {
    this.active = true;
    AgentAccountRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.initialize(); this.reportEditorState();
  }
  aboutToDisappear(): void {
    this.active = false; this.apiKey = ''; this.onEditorState({ dirty: false, busy: false });
  }
  private foregroundChanged(): void { if (!this.foreground) this.apiKey = ''; }
  private split(): boolean { return this.viewportWidth >= 640; }
  private configured(provider: string): AgentAccountInfo | undefined {
    return this.items.find((item: AgentAccountInfo) => item.provider === provider);
  }
  private providerStatus(provider: string): string {
    const account = this.configured(provider);
    return account ? (account.validation === 'failed' ? '验证未通过' : '已配置') : '未配置';
  }
  private selected(): AgentAccountInfo | undefined { return this.items.find((item: AgentAccountInfo) => item.id === this.selectedId); }
  private input(): AgentAccountInput {
    return { id: this.selectedId, provider: this.provider, baseUrl: this.baseUrl };
  }
  private editorStatus(): EditorStatus {
    return { dirty: this.page !== 'list' && agentAccountDirty(this.input(), this.selected(), this.apiKey.length > 0), busy: this.busy };
  }
  private reportEditorState(): void { if (this.active) this.onEditorState(this.editorStatus()); }
  private dismissKeyboard(): void {
    try { this.getUIContext().getFocusController().clearFocus(); inputMethod.getController().stopInputSession().catch(() => {}); } catch (_) {}
  }
  private requestLeave(): void { this.tryLeave(this.leaveRequest, ''); }
  private onBackRequest(): void { this.back(); }
  private back(): void {
    if (this.leaveConfirm) this.cancelLeave(); else this.tryLeave(0, '');
  }
  private tryLeave(requestId: number, target: string): void {
    const decision = editorLeaveDecision(this.editorStatus());
    if (decision === 'busy') { if (requestId > 0) this.onLeaveCancelled(requestId); return; }
    this.dismissKeyboard();
    if (decision === 'confirm') {
      this.pendingLeave = requestId; this.pendingPage = target; this.leaveConfirm = true; return;
    }
    if (requestId > 0) this.onLeaveAllowed(requestId);
    else if (target) this.open(target);
    else this.performBack();
  }
  private cancelLeave(): void {
    const request = this.pendingLeave; this.pendingLeave = 0; this.pendingPage = ''; this.leaveConfirm = false;
    if (request > 0) this.onLeaveCancelled(request);
  }
  private discardAndLeave(): void {
    const request = this.pendingLeave; const target = this.pendingPage;
    this.pendingLeave = 0; this.pendingPage = ''; this.leaveConfirm = false; this.apiKey = '';
    if (request > 0) this.onLeaveAllowed(request);
    else if (target) this.open(target);
    else this.performBack();
  }
  private performBack(): void {
    if (this.busy) return;
    if (this.page === 'list' || this.split()) { this.onClose(); return; }
    this.page = 'list'; this.selectedId = ''; this.apiKey = '';
    this.error = ''; this.notice = ''; this.deleting = false; this.reportEditorState();
  }
  private async initialize(): Promise<void> {
    this.busy = true; this.error = '';
    try {
      const items = await AgentAccountRuntime.store().list();
      if (!this.active) return;
      this.items = items; this.loaded = true;
      if (this.split() && this.page === 'list') this.open(items[0]?.provider ?? DEFAULT_AGENT_PROVIDER);
    } catch (error) {
      if (this.active) this.error = (error as Error).message || '模型配置暂时无法读取，请重试';
    } finally { this.busy = false; }
  }
  private open(target: string): void {
    if (!validAgentProvider(target)) return;
    const provider = target as AgentProvider;
    const item = this.configured(provider);
    this.apiKey = ''; this.error = ''; this.notice = ''; this.deleting = false;
    this.selectedId = item?.id ?? 'provider-' + provider;
    this.provider = provider;
    this.baseUrl = item?.baseUrl ?? defaultAgentBaseUrl(provider);
    this.page = 'detail'; this.reportEditorState();
  }
  private canKeepKey(): boolean {
    const saved = this.selected();
    return validAgentProvider(this.provider) && saved !== undefined && saved.provider === this.provider &&
      saved.baseUrl === this.baseUrl.trim().replace(/\/+$/, '');
  }
  private canSave(): boolean {
    return this.loaded && validAgentProvider(this.provider) &&
      (this.canKeepKey() || this.apiKey.trim().length > 0);
  }
  private async save(): Promise<void> {
    if (this.busy || this.leaveConfirm || !this.canSave()) return;
    const input = this.input(); let key = this.apiKey.trim();
    this.busy = true; this.error = ''; this.notice = ''; this.apiKey = ''; this.dismissKeyboard();
    try {
      const saved = await AgentAccountRuntime.store().save(input, key);
      if (!this.active) return;
      this.items = this.items.filter((item: AgentAccountInfo) => item.id !== saved.id).concat([saved]);
      this.open(saved.provider); this.notice = '配置已保存，Key 已加密。'; this.onChanged();
    } catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { key = ''; this.busy = false; }
  }
  private async verify(): Promise<void> {
    const account = this.selected();
    if (!account || this.busy || this.leaveConfirm || this.editorStatus().dirty ||
      !validAgentProvider(account.provider) || !agentSupportsValidation(account.provider)) return;
    this.busy = true; this.error = ''; this.notice = ''; this.dismissKeyboard();
    try {
      const result = await this.onVerify(account);
      if (result === 'unverified') throw new Error('验证尚未完成，请检查远端连接后重试');
      await AgentAccountRuntime.store().setValidation(account.id, account.updatedAt, result);
      if (!this.active) return;
      this.items = await AgentAccountRuntime.store().list(); this.onChanged();
      this.notice = result === 'verified' ? '已读取供应商模型列表。模型调用权限与额度以实际运行结果为准。' : '';
      this.error = result === 'failed' ? '验证未通过，请检查 API Key、服务地址与模型权限。' : '';
    } catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { this.busy = false; }
  }
  private async remove(): Promise<void> {
    if (this.busy) return;
    this.busy = true; this.error = ''; const id = this.selectedId;
    try {
      await AgentAccountRuntime.store().remove(id);
      if (!this.active) return;
      this.items = this.items.filter((item: AgentAccountInfo) => item.id !== id);
      this.open(this.provider); this.notice = '配置已清除，可以重新配置。'; this.onDeleted(id); this.onChanged();
    } catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { this.busy = false; }
  }

  // Read eligibility inside Button's observed update, not as a captured initial Boolean.
  @Builder private action(id: string, label: string, action: () => void, icon: string = '', enabled: () => boolean = (): boolean => true) {
    Button({ type: ButtonType.Normal }) {
      if (icon) ActionLabel({ label, icon, textSize: 13 })
      else Text(label).fontSize(14).fontColor($r('app.color.text_primary'))
    }.id(id).height(44).width('100%').borderRadius(8).accessibilityText(label)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .enabled(enabled() && !this.busy && !this.leaveConfirm).onClick(action)
  }
  @Builder private providerList() {
    Column({ space: 4 }) {
      if (!this.loaded && this.error) {
        Text(this.error).fontSize(12).fontColor($r('app.color.error_color'))
        this.action('agent-providers-retry', '重新读取', () => this.initialize(), 'refresh')
      }
      ForEach(AGENT_PROVIDER_PROFILES, (profile: AgentProviderProfile) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            WorkbenchIcon({ name: 'agent', iconSize: 18 })
            Column({ space: 3 }) {
              Text(profile.label).fontSize(13).lineHeight(18).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.providerStatus(profile.id)).fontSize(11)
                .fontColor(this.configured(profile.id) ? $r('app.color.text_secondary') : $r('app.color.text_muted'))
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
          }.width('100%').constraintSize({ minHeight: 56 }).padding(8)
        }.id('agent-provider-' + profile.id).width('100%').padding(0).borderRadius(8)
          .backgroundColor(this.page !== 'list' && profile.id === this.provider ? $r('app.color.raised_background') : Color.Transparent)
          .accessibilityText(profile.label + '，' + this.providerStatus(profile.id))
          .enabled(this.loaded && !this.busy && !this.leaveConfirm)
          .onClick(() => { if (this.page === 'list' || profile.id !== this.provider) this.tryLeave(0, profile.id); })
      }, (profile: AgentProviderProfile) => profile.id)
    }.width('100%').padding(8).alignItems(HorizontalAlign.Start)
  }
  @Builder private fieldLabel(label: string) {
    Text(label).fontSize(12).fontColor($r('app.color.text_secondary'))
  }
  @Builder private editor() {
    if (this.split()) {
      Text(agentProviderLabel(this.provider)).fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
    }
    this.fieldLabel('服务地址')
    TextInput({ text: this.baseUrl, placeholder: '供应商服务地址' }).id('agent-account-base-url').height(44).maxLength(2048)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .enabled(validAgentProvider(this.provider)).onChange((value: string) => { this.baseUrl = value; })
    Text(this.canKeepKey() ? 'API Key · 留空保留已有 Key' : 'API Key')
      .id('agent-provider-key-label').fontSize(12).fontColor($r('app.color.text_secondary'))
    TextInput({ text: this.apiKey, placeholder: !validAgentProvider(this.provider) ? '请先选择支持的供应商' :
      this.canKeepKey() ? '输入新 Key 以替换' : '输入对应供应商的 API Key' })
      .id('agent-account-key').height(44).type(InputType.Password).maxLength(16384)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .enabled(validAgentProvider(this.provider)).onChange((value: string) => { this.apiKey = value; })
    if (validAgentProvider(this.provider)) {
      Text(agentProviderHint(this.provider)).id('agent-account-key-hint')
        .fontSize(11).lineHeight(18).fontColor($r('app.color.text_secondary'))
      Text('Key 加密保存在手机。更换服务地址时，需要重新填写 Key。')
        .fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
    }
    Text('保存后，可在聊天中选择该供应商支持的模型。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
    this.action('agent-account-save', '保存配置', () => this.save(), 'lock', (): boolean => this.canSave())
    if (validAgentProvider(this.provider) && !agentSupportsValidation(this.provider)) {
      Text('无需先验证，保存后可直接用于任务。这里不会发送生成请求。')
        .id('agent-account-validation-unavailable').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
    }
    if (this.selected()) {
      Text(this.editorStatus().dirty ? '修改尚未保存' : agentValidationLabel(this.selected()!))
        .id('agent-account-validation').fontSize(12).fontColor($r('app.color.text_secondary'))
      if (!this.editorStatus().dirty && (this.selected()?.validatedAt ?? 0) > 0) {
        Text('上次验证：' + new Date(this.selected()!.validatedAt).toLocaleString()).fontSize(11).fontColor($r('app.color.text_muted'))
      }
      if (validAgentProvider(this.provider) && agentSupportsValidation(this.provider)) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '通过远端验证', icon: 'shield', textSize: 13 })
        }.id('agent-account-verify').height(44).width('100%').borderRadius(8).accessibilityText('通过当前 SSH 远端读取供应商模型列表')
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
          .enabled(!this.busy && !this.leaveConfirm && !this.editorStatus().dirty).onClick(() => this.verify())
        Text(this.editorStatus().dirty ? '先保存修改，再验证。' : '验证会将 Key 经 SSH 交给当前远端，只读取模型列表，不发送生成请求。')
          .fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
      }
      this.action('agent-account-delete', '清除配置', () => { this.deleting = !this.deleting; }, 'trash')
      if (this.deleting) {
        Text('清除该供应商的本地配置和 Key。供应商会保留在列表中，正在远端运行的任务不受影响。')
          .fontSize(12).lineHeight(19).fontColor($r('app.color.warning_color'))
        this.action('agent-account-delete-confirm', '确认清除', () => this.remove(), 'trash')
      }
    }
  }
  @Builder private content() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.page === 'list') {
          Text('选择供应商进行配置').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).margin({ top: 16 })
          Text('在左侧选择供应商，配置 API Key 和服务地址。模型在聊天输入框中切换。')
            .fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
        } else this.editor()
        if (this.busy) LoadingProgress().width(24).height(24)
        if (this.error) Text(this.error).id('agent-account-error').fontSize(12).lineHeight(19).fontColor($r('app.color.error_color'))
        if (this.notice) Text(this.notice).id('agent-account-notice').fontSize(12).lineHeight(19).fontColor($r('app.color.success_color'))
      }.width('100%').constraintSize({ maxWidth: 620 }).padding(16).alignItems(HorizontalAlign.Start).enabled(!this.busy && !this.leaveConfirm)
    }.layoutWeight(1).height('100%').align(Alignment.TopStart)
  }
  build() {
    Column() {
      Row() {
        if (this.rootBackVisible || (!this.split() && this.page !== 'list')) {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('agent-accounts-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent).enabled(!this.busy).onClick(() => this.back())
        }
        Text(!this.split() && this.page !== 'list' ? agentProviderLabel(this.provider) : '模型服务').fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1).padding({ left: this.rootBackVisible || (!this.split() && this.page !== 'list') ? 0 : 16 })
      }.height(44).width('100%').border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      if (this.leaveConfirm) {
        Column({ space: 8 }) {
          Text('尚有未保存的更改').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Row({ space: 8 }) {
            Button('继续编辑', { type: ButtonType.Normal }).id('agent-account-keep-editing').height(44).layoutWeight(1)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.cancelLeave())
            Button('放弃更改', { type: ButtonType.Normal }).id('agent-account-discard-editing').height(44).layoutWeight(1)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.error_color')).onClick(() => this.discardAndLeave())
          }.width('100%')
        }.padding(12).width('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.panel_background'))
      }
      Row() {
        Scroll() { this.providerList() }.id('agent-providers-list').width(this.split() ? 200 : '100%').height('100%')
          .visibility(this.split() || this.page === 'list' ? Visibility.Visible : Visibility.None)
          .border({ width: { right: this.split() ? 1 : 0 }, color: $r('app.color.divider_color') }).align(Alignment.TopStart)
        if (this.split() || this.page !== 'list') this.content()
      }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
    }.id('agent-accounts-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
