import { common } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import {
  AgentAccountInfo, AgentAccountInput, AgentAccountValidation, AgentProvider,
  agentProviderLabel, agentValidationLabel, defaultAgentBaseUrl, agentAccountDirty,
  DEFAULT_AGENT_PROVIDER, defaultAgentModel, agentProviderModels, agentProviderHint,
  agentSupportsValidation, validAgentProvider
} from '../model/AgentAccount';
import { AGENT_PROVIDER_PROFILES, AgentProviderProfile, AgentProviderModel } from '../model/AgentProviderCatalog';
import { EditorStatus, editorLeaveDecision } from '../model/EditorStatus';
import { AgentAccountRuntime } from '../service/agent/AgentAccountRuntime';
import { WorkbenchIcon } from './WorkbenchIcon';
import { ActionLabel } from './ActionLabel';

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
      throw new Error('请先连接一台 SSH 机器，再验证模型账号');
    };

  @State private items: AgentAccountInfo[] = [];
  @State @Watch('reportEditorState') private page: string = 'list';
  @State private selectedId: string = '';
  @State @Watch('reportEditorState') private name: string = '';
  @State @Watch('reportEditorState') private provider: AgentProvider = DEFAULT_AGENT_PROVIDER;
  @State @Watch('reportEditorState') private baseUrl: string = defaultAgentBaseUrl(DEFAULT_AGENT_PROVIDER);
  @State @Watch('reportEditorState') private model: string = defaultAgentModel(DEFAULT_AGENT_PROVIDER);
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
    this.refresh(); this.reportEditorState();
  }
  aboutToDisappear(): void {
    this.active = false; this.apiKey = ''; this.onEditorState({ dirty: false, busy: false });
  }
  private foregroundChanged(): void { if (!this.foreground) this.apiKey = ''; }
  private split(): boolean { return this.viewportWidth >= 700; }
  private selected(): AgentAccountInfo | undefined { return this.items.find((item: AgentAccountInfo) => item.id === this.selectedId); }
  private input(): AgentAccountInput {
    return { id: this.selectedId, name: this.name, provider: this.provider, baseUrl: this.baseUrl, model: this.model };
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
    if (this.page === 'list') { this.onClose(); return; }
    this.page = 'list'; this.selectedId = ''; this.name = ''; this.model = ''; this.apiKey = '';
    this.error = ''; this.notice = ''; this.deleting = false; this.reportEditorState();
  }
  private async refresh(): Promise<void> {
    try { const items = await AgentAccountRuntime.store().list(); if (this.active) this.items = items; }
    catch (_) { if (this.active) this.error = '模型账号暂时无法读取，请检查应用存储'; }
  }
  private open(target: string): void {
    const item = this.items.find((account: AgentAccountInfo) => account.id === target);
    this.apiKey = ''; this.error = ''; this.notice = ''; this.deleting = false;
    this.selectedId = item?.id ?? AgentAccountRuntime.newId();
    this.name = item?.name ?? ''; this.provider = item?.provider ?? DEFAULT_AGENT_PROVIDER;
    this.baseUrl = item?.baseUrl ?? defaultAgentBaseUrl(DEFAULT_AGENT_PROVIDER);
    this.model = item?.model ?? defaultAgentModel(DEFAULT_AGENT_PROVIDER);
    this.page = item ? 'detail' : 'new'; this.reportEditorState();
  }
  private providerOptions(): SelectOption[] {
    return AGENT_PROVIDER_PROFILES.map((profile: AgentProviderProfile): SelectOption => ({ value: profile.label }));
  }
  private providerIndex(): number {
    return AGENT_PROVIDER_PROFILES.findIndex((profile: AgentProviderProfile) => profile.id === this.provider);
  }
  private modelOptions(): SelectOption[] {
    return agentProviderModels(this.provider).map((model: AgentProviderModel): SelectOption => ({ value: model.id }));
  }
  private modelIndex(): number {
    return agentProviderModels(this.provider).findIndex((model: AgentProviderModel) => model.id === this.model);
  }
  private canKeepKey(): boolean {
    const saved = this.selected();
    return validAgentProvider(this.provider) && saved !== undefined && saved.provider === this.provider &&
      saved.baseUrl === this.baseUrl.trim().replace(/\/+$/, '');
  }
  private canSave(): boolean {
    return validAgentProvider(this.provider) && this.modelIndex() >= 0 && this.name.trim().length > 0 &&
      (this.canKeepKey() || this.apiKey.trim().length > 0);
  }
  private selectProvider(provider: AgentProvider): void {
    if (this.busy || this.leaveConfirm || provider === this.provider || !validAgentProvider(provider)) return;
    this.provider = provider; this.baseUrl = defaultAgentBaseUrl(provider); this.model = defaultAgentModel(provider);
    this.apiKey = ''; this.error = ''; this.notice = '';
  }
  private selectProviderIndex(index: number): void {
    const profile = AGENT_PROVIDER_PROFILES[index];
    if (profile) this.selectProvider(profile.id as AgentProvider);
  }
  private selectModelIndex(index: number): void {
    if (this.busy || this.leaveConfirm) return;
    const model = agentProviderModels(this.provider)[index];
    if (model) { this.model = model.id; this.error = ''; this.notice = ''; }
  }
  private async save(): Promise<void> {
    if (this.busy || this.leaveConfirm || !this.canSave()) return;
    const input = this.input(); let key = this.apiKey.trim();
    this.busy = true; this.error = ''; this.notice = ''; this.apiKey = ''; this.dismissKeyboard();
    try {
      const saved = await AgentAccountRuntime.store().save(input, key);
      if (!this.active) return;
      await this.refresh(); this.open(saved.id); this.notice = '已加密保存，可在任务中选择使用。'; this.onChanged();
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
      await this.refresh(); this.onChanged();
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
      await this.refresh(); this.onDeleted(id); this.onChanged(); this.busy = false; this.performBack();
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
  @Builder private accountList() {
    Column({ space: 8 }) {
      this.action('agent-account-add', '添加模型账号', () => this.tryLeave(0, 'new'), 'plus')
      if (!this.items.length) {
        Text('先添加一个模型账号').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).margin({ top: 8 })
        Text('API Key 加密保存在手机。远端只在你授权的任务中使用。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
      }
      ForEach(this.items, (item: AgentAccountInfo) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            Column({ space: 4 }) {
              Text(item.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(agentProviderLabel(item.provider)).fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1)
              Text(agentValidationLabel(item)).fontSize(11).fontColor($r('app.color.text_muted'))
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            WorkbenchIcon({ name: 'chevron-right', iconSize: 16 })
          }.width('100%').padding(12)
        }.id('agent-account-' + item.id).width('100%').padding(0).borderRadius(8)
          .backgroundColor(item.id === this.selectedId ? $r('app.color.raised_background') : Color.Transparent)
          .enabled(!this.busy && !this.leaveConfirm).onClick(() => { if (item.id !== this.selectedId) this.tryLeave(0, item.id); })
      }, (item: AgentAccountInfo) => item.id)
    }.width('100%').padding(12).alignItems(HorizontalAlign.Start)
  }
  @Builder private fieldLabel(label: string) {
    Text(label).fontSize(12).fontColor($r('app.color.text_secondary'))
  }
  @Builder private editor() {
    this.fieldLabel('账号名称')
    TextInput({ text: this.name, placeholder: '例如：我的开发账号' }).id('agent-account-name').height(44).maxLength(80)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .onChange((value: string) => { this.name = value; })
    this.fieldLabel('模型服务')
    Select(this.providerOptions())
      .id('agent-account-provider').selected(this.providerIndex())
      .value(agentProviderLabel(this.provider) + (validAgentProvider(this.provider) ? '' : ' · 暂不支持'))
      .height(44).width('100%').font({ size: 14 })
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .onSelect((index: number) => this.selectProviderIndex(index))
    if (!validAgentProvider(this.provider)) {
      Text('该供应商暂不支持。你可以删除此账号，或改选国内供应商并重新填写 Key。')
        .id('agent-account-unsupported').fontSize(12).lineHeight(19).fontColor($r('app.color.warning_color'))
    }
    this.fieldLabel('服务地址')
    TextInput({ text: this.baseUrl, placeholder: '供应商服务地址' }).id('agent-account-base-url').height(44).maxLength(2048)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .enabled(validAgentProvider(this.provider)).onChange((value: string) => { this.baseUrl = value; })
    this.fieldLabel('模型')
    if (validAgentProvider(this.provider)) {
      Select(this.modelOptions()).id('agent-account-model').selected(this.modelIndex()).value(this.model)
        .height(44).width('100%').font({ size: 14 })
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .onSelect((index: number) => this.selectModelIndex(index))
      if (this.modelIndex() < 0) {
        Text('已保存的模型不在当前目录中，请重新选择。').fontSize(11).lineHeight(18).fontColor($r('app.color.warning_color'))
      }
    } else {
      Text(this.model).id('agent-account-model').fontSize(14).fontColor($r('app.color.text_secondary'))
        .width('100%').constraintSize({ minHeight: 44 }).padding(12).borderRadius(8)
        .backgroundColor($r('app.color.raised_background'))
    }
    this.fieldLabel(this.canKeepKey() ? 'API Key · 留空保留已有 Key' : 'API Key')
    TextInput({ text: this.apiKey, placeholder: !validAgentProvider(this.provider) ? '请先选择支持的供应商' :
      this.canKeepKey() ? '输入新 Key 以替换' : '输入对应供应商的 API Key' })
      .id('agent-account-key').height(44).type(InputType.Password).maxLength(16384)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .enabled(validAgentProvider(this.provider)).onChange((value: string) => { this.apiKey = value; })
    if (validAgentProvider(this.provider)) {
      Text(agentProviderHint(this.provider)).id('agent-account-key-hint')
        .fontSize(11).lineHeight(18).fontColor($r('app.color.text_secondary'))
      Text('Key 不会出现在聊天记录中。更换服务商或服务地址时，需要重新填写 Key。')
        .fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
    }
    this.action('agent-account-save', this.selected() ? '保存修改' : '加密保存', () => this.save(), '', (): boolean => this.canSave())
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
      this.action('agent-account-delete', '删除账号', () => { this.deleting = !this.deleting; }, 'trash')
      if (this.deleting) {
        Text('将删除手机上的账号与未被其他账号引用的 Key。已离线的远端可能仍持有本次任务授权；立即使 Key 失效需在服务商处撤销。')
          .fontSize(12).lineHeight(19).fontColor($r('app.color.warning_color'))
        this.action('agent-account-delete-confirm', '确认删除', () => this.remove())
      }
    }
  }
  @Builder private content() {
    Scroll() {
      Column({ space: 10 }) {
        if (this.page === 'list') {
          Text('选择账号查看配置').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).margin({ top: 16 })
          Text('模型账号由手机统一管理。服务器已有的登录文件和环境变量不会被自动使用。')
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
        if (this.rootBackVisible || this.page !== 'list') {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('agent-accounts-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent).enabled(!this.busy).onClick(() => this.back())
        }
        Text(this.page === 'new' ? '添加模型账号' : this.page === 'detail' ? '账号配置' : '模型与账号').fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1).padding({ left: this.rootBackVisible || this.page !== 'list' ? 0 : 16 })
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
        if (this.split() || this.page === 'list') {
          Scroll() { this.accountList() }.width(this.split() ? 210 : '100%').height('100%')
            .border({ width: { right: this.split() ? 1 : 0 }, color: $r('app.color.divider_color') }).align(Alignment.TopStart)
        }
        if (this.split() || this.page !== 'list') this.content()
      }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
    }.id('agent-accounts-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
