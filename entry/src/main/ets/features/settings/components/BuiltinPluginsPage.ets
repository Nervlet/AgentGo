import { CloudflarePluginPage } from './CloudflarePluginPage';
import { StatusBadge } from '../../../shared/components/StatusBadge';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SettingsSaveBar } from './SettingsSaveBar';
import { EditorStatus, editorLeaveDecision } from '../../../shared/model/EditorStatus';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { NetworkProxyPatch, NetworkProxyStatus, NetworkProxyNode } from '../../../core/network/NetworkProxyModels';
import { PluginService, PluginSnapshot, PluginOperationResult } from '../../../core/application/PluginService';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { PluginIcon } from '../../../shared/components/PluginIcon';

class ProxyEditorDraft {
  editingSubscription: boolean = false;
  subscriptionUrl: string = '';
  subscriptionContent: string = '';
  source: string = 'url';
  revision: string = '0';
  externalChanged: boolean = false;
  snapshot?: PluginSnapshot;
}

/** A stable settings subtree keeps drafts intact while folding or switching targets. */
@Component
export struct BuiltinPluginsPage {
  @Prop viewportWidth: number = 680;
  @Prop @Watch('hostsChanged') hosts: HostProfile[] = [];
  @Prop @Watch('networkVisibilityChanged') showNetwork: boolean = false;
  @Prop showCloudflare: boolean = false;
  @State private cloudflareEditor: EditorStatus = { dirty: false, busy: false };
  onOpenCloudflare: () => void = (): void => {};
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  @Prop @Watch('back') backRequest: number = 0;
  onClose: () => void = (): void => {};
  onEditorState: (state: EditorStatus) => void = (_state: EditorStatus): void => {};
  onLeaveAllowed: (id: number) => void = (_id: number): void => {};
  onLeaveCancelled: (id: number) => void = (_id: number): void => {};
  @State private namingEnabled: boolean = true;
  @State private namingRevision: string = '0';
  @State private namingLoaded: boolean = false;
  @State @Watch('reportEditorState') private namingBusy: boolean = false;
  @State private namingError: string = '';
  @State private catalogStates: PluginSnapshot[] = [];
  @State @Watch('reportEditorState') private catalogBusy: boolean = false;
  @State private catalogError: string = '';
  @State private leaveConfirm: boolean = false;
  private pendingLeave: number = 0;
  onOpenNetwork: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @State private editingSubscription: boolean = false;
  @State private subscriptionConfigured: boolean = false;
  @State private targetId: string = 'local';
  @State private proxyEnabled: boolean = false;
  @State @Watch('reportEditorState') private subscriptionUrl: string = '';
  @State @Watch('reportEditorState') private subscriptionContent: string = '';
  @State private source: string = 'url';
  @State private mode: 'rule' | 'global' = 'rule';
  @State private selectedNode: string = '';
  @State private revision: string = '0';
  @State private externalChanged: boolean = false;
  @State @Watch('reportEditorState') private loaded: boolean = false;
  @State @Watch('reportEditorState') private busy: boolean = false;
  @State private progress: string = '';
  @State private error: string = '';
  @State private notice: string = '';
  @State private currentStatus: NetworkProxyStatus = { state: 'disabled', message: '', node: '', version: '', updatedAt: 0, nodes: [] };
  private latestSnapshot?: PluginSnapshot;
  private drafts: Map<string, ProxyEditorDraft> = new Map<string, ProxyEditorDraft>();
  private active: boolean = true;
  private request: number = 0;
  private stopWatching: (() => void) | undefined = undefined;

  aboutToAppear(): void {
    this.active = true;
    this.stopWatching = PluginService.subscribe((snapshot: PluginSnapshot): void => { this.observe(snapshot); });
    this.loadNaming(); this.hostsChanged(); this.networkVisibilityChanged(); this.reportEditorState();
  }
  aboutToDisappear(): void {
    this.active = false; this.request += 1;
    this.stopWatching?.(); this.stopWatching = undefined; this.onEditorState({ dirty: false, busy: false });
  }
  private editorStatus(): EditorStatus {
    let dirty = this.dirty() || this.cloudflareEditor.dirty;
    this.drafts.forEach((draft: ProxyEditorDraft, target: string): void => {
      if (target !== this.targetId && (draft.subscriptionUrl.length > 0 || draft.subscriptionContent.length > 0)) dirty = true;
    });
    return { dirty, busy: this.busy || this.catalogBusy || this.namingBusy || this.cloudflareEditor.busy };
  }
  private reportEditorState(): void { if (this.active) this.onEditorState(this.editorStatus()); }
  private requestLeave(): void { this.tryLeave(this.leaveRequest); }
  private back(): void { if (this.leaveConfirm) this.cancelLeave(); else this.tryLeave(0); }
  private tryLeave(id: number): void {
    const decision = editorLeaveDecision(this.editorStatus());
    if (decision === 'busy') { if (id > 0) this.onLeaveCancelled(id); return; }
    if (decision === 'confirm') { this.pendingLeave = id; this.leaveConfirm = true; return; }
    if (id > 0) this.onLeaveAllowed(id); else this.onClose();
  }
  private cancelLeave(): void {
    const id = this.pendingLeave; this.pendingLeave = 0; this.leaveConfirm = false;
    if (id > 0) this.onLeaveCancelled(id);
  }
  private discardAndLeave(): void {
    const id = this.pendingLeave; this.pendingLeave = 0; this.leaveConfirm = false;
    this.drafts.clear(); this.subscriptionUrl = ''; this.subscriptionContent = ''; this.cloudflareEditor = { dirty: false, busy: false };
    if (this.latestSnapshot) this.applySnapshot(this.latestSnapshot);
    this.reportEditorState();
    if (id > 0) this.onLeaveAllowed(id); else this.onClose();
  }
  private networkVisibilityChanged(): void {
    if (this.showNetwork && !this.loaded && !this.busy && this.active) this.loadTarget();
  }
  private hostsChanged(): void {
    this.loadCatalog();
    if (this.targetId !== 'local' && !this.hosts.some((host: HostProfile): boolean => host.id === this.targetId && !host.removed) && !this.busy) {
      this.keepDraft(); this.targetId = 'local'; this.loaded = false; this.networkVisibilityChanged();
    }
  }
  private async loadCatalog(): Promise<void> {
    const targets = ['local'].concat(this.availableHosts().map((host: HostProfile): string => host.id));
    await Promise.all(targets.map(async (target: string): Promise<void> => {
      try { const snapshot = await PluginService.get('network-proxy', target); if (this.active) this.observeCatalog(snapshot); } catch (_) {}
    }));
  }
  private observeCatalog(snapshot: PluginSnapshot): void {
    const old = this.catalogStates.find((item: PluginSnapshot): boolean => item.targetId === snapshot.targetId);
    if (old && this.newerRevision(old.revision, snapshot.revision)) return;
    this.catalogStates = this.catalogStates.filter((item: PluginSnapshot): boolean => item.targetId !== snapshot.targetId).concat([snapshot]);
  }
  private localProxy(): PluginSnapshot | undefined {
    return this.catalogStates.find((item: PluginSnapshot): boolean => item.targetId === 'local');
  }
  private canChangeCatalogProxy(): boolean {
    const local = this.localProxy();
    const localDraft = this.targetId === 'local' ? this.editingSubscription || this.dirty() :
      this.drafts.get('local')?.editingSubscription === true;
    return !!local && !this.catalogBusy && !this.busy && !localDraft &&
      (local.config.enabled || local.config.hasSubscriptionUrl || local.config.hasSubscriptionContent);
  }
  private catalogHint(): string {
    const local = this.localProxy();
    if (!local) return '正在读取本机配置…';
    if (!local.config.hasSubscriptionUrl && !local.config.hasSubscriptionContent) return '请先添加订阅，再启用本机代理。';
    if (!this.busy && !this.catalogBusy && !this.canChangeCatalogProxy()) return '请进入配置，保存或取消本机订阅修改。';
    return '本机与 SSH 机器分别配置、独立启用。';
  }
  private async changeCatalogProxy(value: boolean): Promise<void> {
    const local = this.localProxy();
    if (!local || !this.canChangeCatalogProxy() || value === local.config.enabled) return;
    this.catalogBusy = true; this.catalogError = '';
    try {
      const result = await PluginService.setEnabled('network-proxy', 'local', value, local.revision);
      if (!this.active) return;
      const latest = this.localProxy();
      this.observe(latest && this.newerRevision(latest.revision, result.snapshot.revision) ? latest : result.snapshot);
      if (!result.applied) this.catalogError = this.safeMessage(result.message);
    } catch (error) {
      if (this.active) this.catalogError = this.safeMessage((error as Error).message || '操作未完成，请重试');
    } finally { if (this.active) this.catalogBusy = false; }
  }
  private catalogStatus(): string {
    const local = this.catalogStates.find((item: PluginSnapshot): boolean => item.targetId === 'local');
    if (!local) return '正在读取本机配置…';
    if (!local.config.hasSubscriptionUrl && !local.config.hasSubscriptionContent) return '本机未配置';
    if (local.status.state === 'error') return '本机需要检查';
    return local.config.enabled ? '本机已开启' : '本机已关闭';
  }
  private catalogTone(): string {
    const local = this.catalogStates.find((item: PluginSnapshot): boolean => item.targetId === 'local');
    if (local?.status.state === 'error') return 'warning';
    return local?.config.enabled && local?.status.state === 'running' ? 'success' : 'neutral';
  }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile) => host.removed !== true); }
  private targetOptions(): SelectOption[] {
    const options: SelectOption[] = [{ value: '本机 · AgentGo' }];
    return options.concat(this.availableHosts().map((host: HostProfile): SelectOption => ({ value: host.name + ' · SSH' })));
  }
  private targetIndex(): number { return this.targetId === 'local' ? 0 : this.availableHosts().findIndex((host: HostProfile) => host.id === this.targetId) + 1; }
  private targetName(): string { return this.targetId === 'local' ? '本机' : this.hosts.find((host: HostProfile) => host.id === this.targetId)?.name ?? 'SSH 机器'; }
  private scopeText(): string { return this.targetId === 'local' ? '只代理本机 AgentGo 的请求' : '只代理这台机器上 Pi 的请求'; }
  private dirty(): boolean { return this.loaded && (this.subscriptionUrl.length > 0 || this.subscriptionContent.length > 0); }
  private canSave(): boolean { return this.loaded && this.dirty() && !this.externalChanged; }
  private canOperate(): boolean { return this.loaded && this.proxyEnabled && !this.dirty() && !this.externalChanged; }
  private keepDraft(): void {
    if (!this.loaded) return;
    const draft = new ProxyEditorDraft();
    draft.editingSubscription = this.editingSubscription; draft.subscriptionUrl = this.subscriptionUrl;
    draft.subscriptionContent = this.subscriptionContent; draft.source = this.source; draft.revision = this.revision;
    draft.externalChanged = this.externalChanged; draft.snapshot = this.latestSnapshot;
    this.drafts.set(this.targetId, draft); this.reportEditorState();
  }
  private applyPublic(snapshot: PluginSnapshot): void {
    this.proxyEnabled = snapshot.config.enabled; this.mode = snapshot.config.mode; this.selectedNode = snapshot.config.selectedNode;
    this.subscriptionConfigured = snapshot.config.hasSubscriptionUrl || snapshot.config.hasSubscriptionContent;
    this.currentStatus = snapshot.status; this.latestSnapshot = snapshot;
  }
  private applySnapshot(snapshot: PluginSnapshot): void {
    this.applyPublic(snapshot); this.revision = snapshot.revision; this.externalChanged = false;
    this.subscriptionUrl = ''; this.subscriptionContent = '';
    this.source = snapshot.config.hasSubscriptionUrl || !snapshot.config.hasSubscriptionContent ? 'url' : 'content';
    this.editingSubscription = !this.subscriptionConfigured; this.loaded = true;
  }
  private async loadNaming(): Promise<void> {
    try { this.observe(await PluginService.get('session-naming', 'local')); }
    catch (_) { if (this.active) this.namingError = '自动命名设置暂时不可用'; }
  }
  private async changeNaming(value: boolean): Promise<void> {
    if (!this.namingLoaded || this.namingBusy || value === this.namingEnabled) return;
    this.namingBusy = true; this.namingError = '';
    try {
      const result = await PluginService.setEnabled('session-naming', 'local', value, this.namingRevision);
      if (!this.active) return;
      this.observe(result.snapshot); if (!result.applied) this.namingError = result.message;
    } catch (_) { if (this.active) this.namingError = '保存失败，请重试'; }
    finally { if (this.active) this.namingBusy = false; }
  }
  private observe(snapshot: PluginSnapshot): void {
    if (!this.active) return;
    if (snapshot.pluginId === 'session-naming') {
      if (this.newerRevision(this.namingRevision, snapshot.revision)) return;
      this.namingEnabled = snapshot.config.enabled; this.namingRevision = snapshot.revision; this.namingLoaded = true; return;
    }
    if (snapshot.pluginId !== 'network-proxy') return;
    this.observeCatalog(snapshot);
    if (snapshot.targetId !== this.targetId) {
      const draft = this.drafts.get(snapshot.targetId);
      if (draft) { draft.snapshot = snapshot; draft.externalChanged = draft.externalChanged || snapshot.revision !== draft.revision; }
      return;
    }
    this.currentStatus = snapshot.status; this.latestSnapshot = snapshot;
    if (this.busy) {
      if (this.loaded && snapshot.revision !== this.revision) this.applyPublic(snapshot);
      if (snapshot.status.state === 'starting') this.progress = this.safeMessage(snapshot.status.message);
      return;
    }
    if (!this.loaded || snapshot.revision === this.revision) return;
    if (this.editingSubscription || this.dirty()) {
      this.applyPublic(snapshot); this.externalChanged = true;
    } else this.applySnapshot(snapshot);
    this.keepDraft();
  }
  private async selectTarget(index: number): Promise<void> {
    if (this.busy) return;
    const id = index === 0 ? 'local' : this.availableHosts()[index - 1]?.id;
    if (!id || id === this.targetId) return;
    this.keepDraft(); this.targetId = id; this.error = ''; this.notice = '';
    const draft = this.drafts.get(id);
    if (draft?.snapshot) {
      this.applySnapshot(draft.snapshot); this.editingSubscription = draft.editingSubscription;
      this.subscriptionUrl = draft.subscriptionUrl; this.subscriptionContent = draft.subscriptionContent; this.source = draft.source;
      if (draft.editingSubscription || this.dirty()) { this.revision = draft.revision; this.externalChanged = draft.externalChanged; }
      return;
    }
    await this.loadTarget();
  }
  private changeSource(source: string): void { if (this.source !== source) { this.source = source; this.notice = ''; } }
  private changeUrl(value: string): void { this.subscriptionUrl = value; this.notice = ''; }
  private changeContent(value: string): void { this.subscriptionContent = value; this.notice = ''; }
  private safeMessage(message: string): string {
    let result = message;
    if (this.subscriptionUrl.length > 0) result = result.split(this.subscriptionUrl).join('订阅地址');
    return result.replace(/(?:https?|ss|ssr|vmess|vless|trojan|hysteria2|tuic):[/][/][^\s]+/gi, '[地址已隐藏]').slice(0, 500);
  }
  private async loadTarget(): Promise<void> {
    const request = ++this.request; const target = this.targetId;
    this.busy = true; this.loaded = false; this.error = ''; this.notice = ''; this.progress = '正在读取配置…';
    try {
      const snapshot = await PluginService.get('network-proxy', target);
      if (!this.active || this.request !== request) return;
      this.applySnapshot(snapshot); this.progress = target === 'local' ? '正在检查本机状态…' : '正在检查远端状态…';
      const refreshed = await PluginService.get('network-proxy', target, true);
      if (!this.active || this.request !== request) return;
      this.applySnapshot(refreshed); this.keepDraft();
    } catch (error) {
      if (this.active && this.request === request) this.error = this.safeMessage((error as Error).message || '读取失败，请重试');
    } finally {
      if (this.active && this.request === request) { this.busy = false; this.progress = ''; }
    }
  }
  private newerRevision(left: string, right: string): boolean {
    return left.length > right.length || (left.length === right.length && left > right);
  }
  private async perform(action: string, node: string = '', patch?: NetworkProxyPatch): Promise<boolean> {
    if (this.busy || !this.loaded || this.externalChanged ||
      (['update', 'node', 'test'].includes(action) && (!this.canOperate() || this.editingSubscription))) return false;
    const request = ++this.request; const target = this.targetId; const expected = this.revision;
    this.busy = true; this.error = ''; this.notice = '';
    this.progress = action === 'save' ? '正在保存订阅与配置…' : action === 'update' ? '正在更新订阅与节点…' :
      action === 'node' ? '正在切换节点…' : action === 'test' ? '正在测试实际连接…' : '正在应用配置…';
    try {
      let result: PluginOperationResult;
      if (action === 'save' || action === 'mode') result = await PluginService.configure('network-proxy', target, patch ?? {}, expected);
      else if (action === 'enabled') result = await PluginService.setEnabled('network-proxy', target, patch?.enabled ?? false, expected);
      else if (action === 'update') result = await PluginService.update('network-proxy', target, expected);
      else if (action === 'node') result = await PluginService.selectNode('network-proxy', target, node, expected);
      else result = await PluginService.test('network-proxy', target, expected);
      if (!this.active || this.request !== request) return false;
      if (!result.applied) {
        this.applyPublic(result.snapshot);
        if (result.errorCode === 'REVISION_CONFLICT') {
          if (this.editingSubscription || this.dirty()) this.externalChanged = true;
          else this.applySnapshot(result.snapshot);
        }
        this.error = this.safeMessage(result.message); this.keepDraft(); return false;
      }
      const newest = this.latestSnapshot && this.newerRevision(this.latestSnapshot.revision, result.snapshot.revision) ? this.latestSnapshot : result.snapshot;
      this.applySnapshot(newest); this.notice = this.safeMessage(result.message); this.keepDraft(); return true;
    } catch (error) {
      if (this.active && this.request === request) this.error = this.safeMessage((error as Error).message || '操作未完成，请重试');
      return false;
    } finally {
      if (this.active && this.request === request) { this.busy = false; this.progress = ''; }
    }
  }
  private async refreshStatus(): Promise<void> {
    if (this.busy || !this.loaded) return;
    const request = ++this.request; const target = this.targetId;
    this.busy = true; this.error = ''; this.notice = ''; this.progress = '正在刷新代理状态…';
    try {
      const snapshot = await PluginService.get('network-proxy', target, true);
      if (!this.active || this.request !== request) return;
      if (this.editingSubscription || this.dirty()) {
        this.applyPublic(snapshot); this.externalChanged = this.externalChanged || snapshot.revision !== this.revision;
      } else this.applySnapshot(snapshot);
      this.keepDraft();
    } catch (error) {
      if (this.active && this.request === request) this.error = this.safeMessage((error as Error).message || '状态暂时不可用，请重试');
    } finally {
      if (this.active && this.request === request) { this.busy = false; this.progress = ''; }
    }
  }
  private async reloadLatest(): Promise<void> {
    if (this.busy) return;
    this.drafts.delete(this.targetId); await this.loadTarget();
  }
  private stateColor(): ResourceColor {
    return this.currentStatus.state === 'running' ? $r('app.color.success_color') :
      this.currentStatus.state === 'error' ? $r('app.color.error_color') : $r('app.color.text_muted');
  }
  private nodeOptions(): SelectOption[] {
    return this.currentStatus.nodes.map((node: NetworkProxyNode): SelectOption => ({ value: node.name + (node.delay >= 0 ? ' · ' + Math.round(node.delay) + ' ms' : '') }));
  }
  private nodeIndex(): number { return this.currentStatus.nodes.findIndex((node: NetworkProxyNode) => node.name === (this.currentStatus.node || this.selectedNode)); }
  private canSubmitSubscription(): boolean {
    const value = this.source === 'url' ? this.subscriptionUrl.trim() : this.subscriptionContent.trim();
    return this.loaded && !this.busy && !this.externalChanged && value.length > 0;
  }
  private canReuseLocalSubscription(): boolean {
    return this.targetId !== 'local' && this.loaded && !this.busy && !this.dirty() && !this.externalChanged &&
      this.catalogStates.some((snapshot: PluginSnapshot): boolean => snapshot.targetId === 'local' && snapshot.config.hasSubscriptionUrl);
  }
  private async reuseLocalSubscription(): Promise<void> {
    if (!this.canReuseLocalSubscription()) return;
    await this.perform('save', '', { reuseLocalSubscription: true, enabled: true });
  }
  private async saveSubscription(): Promise<void> {
    if (!this.canSubmitSubscription()) return;
    const patch: NetworkProxyPatch = { subscriptionUrl: this.source === 'url' ? this.subscriptionUrl.trim() : '',
      subscriptionContent: this.source === 'content' ? this.subscriptionContent.trim() : '', selectedNode: '' };
    if (!this.subscriptionConfigured) patch.enabled = true;
    await this.perform('save', '', patch);
  }
  private cancelSubscription(): void {
    if (this.busy || !this.latestSnapshot) return;
    this.applySnapshot(this.latestSnapshot); this.error = ''; this.notice = ''; this.keepDraft();
  }
  private canChangeEnabled(): boolean {
    return this.loaded && !this.busy && !this.catalogBusy && !this.editingSubscription && !this.externalChanged &&
      (this.subscriptionConfigured || this.proxyEnabled);
  }
  private connectionHint(): string {
    if (!this.loaded) return '正在读取配置…';
    if (!this.subscriptionConfigured) return '请先添加订阅，保存后即可启用。';
    if (this.editingSubscription) return '请先保存或取消订阅修改。';
    if (this.externalChanged) return '请先重新读取最新配置。';
    return this.scopeText();
  }
  private async changeEnabled(value: boolean): Promise<void> {
    if (!this.canChangeEnabled() || value === this.proxyEnabled) return;
    await this.perform('enabled', '', { enabled: value });
  }
  private async changeMode(index: number): Promise<void> {
    const value = index === 0 ? 'rule' : 'global';
    if (this.busy || this.editingSubscription || !this.loaded || value === this.mode) return;
    await this.perform('mode', '', { mode: value });
  }
  private displayState(): string {
    if (!this.loaded) return '正在读取';
    if (this.busy) return '处理中';
    if (!this.subscriptionConfigured) return '未配置订阅';
    if (this.currentStatus.state === 'error') return '需要检查';
    if (!this.proxyEnabled) return '已关闭';
    return this.currentStatus.state === 'running' ? '代理已启用' : '等待连接';
  }
  private nodeName(): string { return this.currentStatus.node || this.selectedNode || '启用后选择节点'; }
  private feedbackText(): string {
    if (this.busy) return this.progress;
    return this.error || (this.currentStatus.state === 'error' ? this.safeMessage(this.currentStatus.message) : this.notice);
  }

  @Builder private textAction(id: string, label: string, action: () => void, available: () => boolean = (): boolean => true) {
    Button(label, { type: ButtonType.Normal }).id(id).height(44).padding({ left: 10, right: 10 }).borderRadius(8)
      .fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accent).backgroundColor(Color.Transparent)
      .enabled(available() && !this.busy).onClick(action)
  }
  @Builder private iconAction(id: string, name: string, label: string, action: () => void, available: () => boolean = (): boolean => true) {
    Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name, iconSize: 17, color: $r('app.color.text_secondary') }) }
      .id(id).width(44).height(44).padding(0).borderRadius(8).backgroundColor(Color.Transparent)
      .enabled(available() && !this.busy).accessibilityText(label).onClick(action)
  }
  @Builder private pluginCatalog() {
    Column({ space: 16 }) {
      Text('按需配置 Agent 的能力').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      GridRow({ columns: this.viewportWidth >= 580 ? 2 : 1, gutter: 12 }) {
        GridCol() { this.networkPluginCard() }
        GridCol() { this.namingPluginCard() }
        GridCol() { this.cloudflarePluginCard() }
      }.id('builtin-plugin-cards').width('100%')
    }.id('builtin-plugins-catalog').width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private cloudflarePluginCard() {
    Column({ space: ComponentMetrics.spaceMd }) {
      Row({ space: ComponentMetrics.spaceMd }) {
        PluginIcon({ pluginId: 'cloudflare-tunnel' })
        Text('Cloudflare Tunnel').fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
      }.width('100%')
      Text('为指定 SSH 连接配置 Access 隧道；无需手机 VPN，不影响其他网络请求。')
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      Button('按 SSH 连接配置', { type: ButtonType.Normal }).id('cloudflare-open-config').height(ComponentMetrics.touchSize)
        .backgroundColor(Color.Transparent).fontColor(this.accent).onClick(() => this.onOpenCloudflare())
    }.width('100%').padding(ComponentMetrics.surfaceInset).alignItems(HorizontalAlign.Start)
      .borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.component_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
  }
  @Builder private namingPluginCard() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Row() { PluginIcon({ pluginId: 'session-naming' }) }
          .width(36).height(36).justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_inset'))
        Column({ space: 3 }) {
          Text('会话自动命名').fontSize(15).lineHeight(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text('全局与项目会话').fontSize(12).fontColor($r('app.color.text_muted'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.namingEnabled }).id('session-naming-enabled').width(44).height(28)
          .responseRegion({ x: -6, y: -8, width: 56, height: 44 }).selectedColor(this.accent)
          .enabled(this.namingLoaded && !this.namingBusy).accessibilityText('会话自动命名，默认开启')
          .onChange((value: boolean) => { this.changeNaming(value); })
      }.width('100%').constraintSize({ minHeight: 40 })
      Text('首轮回复后生成简短标题，手动名称保留。').fontSize(12).lineHeight(18)
        .fontColor($r('app.color.text_secondary')).width('100%')
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      Row({ space: 8 }) {
        StatusBadge({ label: this.namingEnabled ? '已开启' : '已关闭', tone: this.namingEnabled ? 'success' : 'neutral' })
        Text('复用当前模型 · 一次简短请求').fontSize(11).fontColor($r('app.color.text_muted')).layoutWeight(1).textAlign(TextAlign.End)
      }.width('100%').constraintSize({ minHeight: 24 })
      if (this.namingError) Text(this.namingError).fontSize(12).fontColor($r('app.color.error_color')).width('100%')
    }.id('builtin-plugin-session-naming').width('100%').padding(14).alignItems(HorizontalAlign.Start)
      .borderRadius(ComponentMetrics.surfaceRadius)
      .border({ width: 0.5, radius: ComponentMetrics.surfaceRadius, color: $r('app.color.component_border') })
      .backgroundColor($r('app.color.component_surface'))
  }
  @Builder private networkPluginCard() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Row() { PluginIcon({ pluginId: 'network-proxy' }) }
          .width(36).height(36).justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_inset'))
        Column({ space: 3 }) {
          Text('网络代理').fontSize(15).lineHeight(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text('仅控制本机').fontSize(12).fontColor($r('app.color.text_muted'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.localProxy()?.config.enabled ?? false }).id('proxy-catalog-enabled').width(44).height(28)
          .responseRegion({ x: -6, y: -8, width: 56, height: 44 }).selectedColor(this.accent)
          .enabled(this.canChangeCatalogProxy()).accessibilityText('启用本机网络代理，SSH 机器请进入按机器配置')
          .onChange((value: boolean) => { this.changeCatalogProxy(value); })
      }.width('100%').constraintSize({ minHeight: 40 })
      Text(this.catalogHint()).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      Row({ space: 4 }) {
        StatusBadge({ label: this.catalogBusy ? '正在应用' : this.catalogStatus(), tone: this.catalogTone() })
        Blank()
        Button({ type: ButtonType.Normal }) {
          Row({ space: 4 }) {
            Text('按机器配置').fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accent)
            WorkbenchIcon({ name: 'chevron-right', iconSize: 12, color: this.accent })
          }
        }.id('proxy-open-config').height(44).padding({ left: 8, right: 0 }).borderRadius(8).backgroundColor(Color.Transparent)
          .enabled(!this.catalogBusy && !this.busy).accessibilityText('配置本机或 SSH 机器的网络代理')
          .onClick(() => { this.onOpenNetwork(); })
      }.width('100%').constraintSize({ minHeight: 44 }).margin({ top: -8, bottom: -8 })
      if (this.catalogError) Text(this.catalogError).fontSize(12).fontColor($r('app.color.error_color')).width('100%')
    }.id('builtin-plugin-mihomo').width('100%').padding(14).alignItems(HorizontalAlign.Start)
      .borderRadius(ComponentMetrics.surfaceRadius)
      .border({ width: 0.5, radius: ComponentMetrics.surfaceRadius, color: $r('app.color.component_border') })
      .backgroundColor($r('app.color.component_surface'))
  }
  @Builder private targetBar() {
    Column({ space: 2 }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: this.targetId === 'local' ? 'phone' : 'server', iconSize: 17, color: $r('app.color.text_secondary') })
        Text('配置位置').fontSize(12).fontColor($r('app.color.text_secondary'))
        Select(this.targetOptions()).id('proxy-target').layoutWeight(1).height(44)
          .selected(this.targetIndex()).value(this.targetOptions()[this.targetIndex()]?.value ?? '选择机器')
          .font({ size: 13, weight: FontWeight.Medium }).fontColor($r('app.color.text_primary'))
          .backgroundColor(Color.Transparent).enabled(!this.busy).onSelect((index: number) => { this.selectTarget(index); })
      }.width('100%')
      Text(this.scopeText() + ' · 开关、节点和策略即时应用').fontSize(11).fontColor($r('app.color.text_muted')).width('100%')
    }.width('100%').padding({ bottom: 4 }).alignItems(HorizontalAlign.Start)
  }
  @Builder private subscriptionEditor() {
    Column({ space: 12 }) {
      Row() {
        Column({ space: 5 }) {
          Text(this.subscriptionConfigured ? '更换订阅' : '添加订阅').fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text(this.subscriptionConfigured ? '保存后应用到当前机器' : '添加一次，即可选择节点并开启代理')
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.subscriptionConfigured) this.iconAction('proxy-cancel-edit', 'close', '取消更换订阅', () => { this.cancelSubscription(); })
      }.width('100%')
      if (this.targetId !== 'local') {
        this.textAction('proxy-reuse-local', '复用本机订阅并启用', () => { this.reuseLocalSubscription(); }, () => this.canReuseLocalSubscription())
      }
      if (this.source === 'url') {
        TextInput({ text: this.subscriptionUrl, placeholder: '粘贴订阅链接' }).id('proxy-subscription-url')
          .height(48).fontSize(14).type(InputType.Password).maxLength(4096).borderRadius(9)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
          .enabled(this.loaded && !this.busy).onChange((value: string) => { this.changeUrl(value); })
      } else {
        TextArea({ text: this.subscriptionContent, placeholder: '粘贴 Clash / Mihomo YAML 配置' }).id('proxy-subscription-content')
          .height(144).fontSize(13).maxLength(524288).borderRadius(9)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
          .enabled(this.loaded && !this.busy).onChange((value: string) => { this.changeContent(value); })
      }
      Row() {
        Text('Clash / Mihomo YAML').fontSize(11).fontColor($r('app.color.text_muted')).layoutWeight(1)
        Button(this.source === 'url' ? '使用配置文本' : '使用订阅链接', { type: ButtonType.Normal })
          .id('proxy-change-source').height(44).padding({ left: 10, right: 10 }).borderRadius(8)
          .fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accent).backgroundColor(Color.Transparent)
          .enabled(this.loaded && !this.busy).onClick(() => { this.changeSource(this.source === 'url' ? 'content' : 'url'); })
      }.width('100%').margin({ top: -8, bottom: -4 })
      SettingsSaveBar({ actionId: 'proxy-save', label: this.subscriptionConfigured ? '保存更改' : '保存并启用',
        status: this.dirty() ? '订阅尚未保存' : '填写订阅后保存', actionEnabled: this.canSubmitSubscription(), busy: this.busy,
        onSave: () => { this.saveSubscription(); } })
    }.id('proxy-subscription-editor').width('100%').padding(14).borderRadius(ComponentMetrics.surfaceRadius)
      .border({ width: 0.5, radius: ComponentMetrics.surfaceRadius, color: $r('app.color.component_border') })
      .backgroundColor($r('app.color.component_surface')).alignItems(HorizontalAlign.Start)
  }
  @Builder private connectionCard() {
    Column({ space: 0 }) {
      Row({ space: 12 }) {
        Column({ space: 7 }) {
          Row({ space: 7 }) {
            Circle().width(7).height(7).fill(this.stateColor())
            Text(this.displayState()).fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          }
          Text(this.connectionHint())
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.loaded && this.proxyEnabled }).id('proxy-enabled').width(44).height(28)
          .responseRegion({ x: -6, y: -8, width: 56, height: 44 }).selectedColor(this.accent)
          .enabled(this.canChangeEnabled()).accessibilityText('启用网络代理，' + this.connectionHint())
          .onChange((value: boolean) => { this.changeEnabled(value); })
      }.width('100%').constraintSize({ minHeight: 56 }).padding({ top: 4, bottom: 14 })
      if (this.loaded && this.subscriptionConfigured) {
        Divider().strokeWidth(0.5).color($r('app.color.component_border'))
        Row({ space: 4 }) {
          Text('当前节点').fontSize(12).fontColor($r('app.color.text_secondary'))
          if (this.currentStatus.nodes.length > 0) {
            Select(this.nodeOptions()).id('proxy-node').height(44).layoutWeight(1).selected(this.nodeIndex()).value(this.nodeName())
              .font({ size: 13 }).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
              .enabled(!this.busy && this.canOperate() && !this.editingSubscription).onSelect((index: number) => {
                const node = this.currentStatus.nodes[index];
                if (node && node.name !== this.currentStatus.node) this.perform('node', node.name);
              })
          } else {
            Text(this.nodeName()).fontSize(12).fontColor($r('app.color.text_muted')).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).textAlign(TextAlign.End)
          }
        }.width('100%').constraintSize({ minHeight: 50 }).padding({ top: 4 })
        Row() {
          Text(this.currentStatus.nodes.length > 0 ? this.currentStatus.nodes.length + ' 个节点可用' : '节点选择将在启用后显示')
            .fontSize(11).fontColor($r('app.color.text_muted')).layoutWeight(1)
          this.textAction('proxy-test', '测试连接', () => { this.perform('test'); }, () => this.canOperate() && !this.editingSubscription)
          this.iconAction('proxy-refresh-status', 'refresh', '刷新连接状态', () => { this.refreshStatus(); })
        }.width('100%').margin({ bottom: -6 })
      }
    }.id('proxy-connection-card').width('100%').padding({ left: 14, right: 14, top: 12, bottom: 10 }).borderRadius(ComponentMetrics.surfaceRadius)
      .border({ width: 0.5, radius: ComponentMetrics.surfaceRadius, color: $r('app.color.component_border') })
      .backgroundColor($r('app.color.component_surface')).alignItems(HorizontalAlign.Start)
  }
  @Builder private preferencesCard() {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        WorkbenchIcon({ name: 'link', iconSize: 17, color: $r('app.color.text_secondary') })
        Column({ space: 4 }) {
          Text('订阅').fontSize(13).fontColor($r('app.color.text_primary'))
          Text(this.source === 'url' ? '订阅链接已保存' : '使用配置文本').fontSize(11).fontColor($r('app.color.text_muted'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.source === 'url') this.iconAction('proxy-update', 'refresh', '更新订阅', () => { this.perform('update'); }, () => this.canOperate())
        this.textAction('proxy-edit-subscription', '更换', () => { this.editingSubscription = true; this.notice = ''; this.error = ''; })
      }.width('100%').constraintSize({ minHeight: 62 })
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      Row({ space: 8 }) {
        Text('连接策略').fontSize(13).fontColor($r('app.color.text_primary'))
        Select([{ value: '规则分流' }, { value: '全部代理' }]).id('proxy-mode').layoutWeight(1).height(44)
          .selected(this.mode === 'rule' ? 0 : 1).value(this.mode === 'rule' ? '规则分流' : '全部代理')
          .font({ size: 13 }).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onSelect((index: number) => { this.changeMode(index); })
      }.width('100%').constraintSize({ minHeight: 56 })
      Text(this.mode === 'rule' ? '国内常用服务直连，其余 Agent 请求走代理' : '全部 Agent 请求走代理，内网仍然直连')
        .fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%').padding({ bottom: 12 })
    }.id('proxy-preferences-card').width('100%').padding({ left: 14, right: 12 }).borderRadius(ComponentMetrics.surfaceRadius)
      .border({ width: 0.5, radius: ComponentMetrics.surfaceRadius, color: $r('app.color.component_border') })
      .backgroundColor($r('app.color.component_surface')).alignItems(HorizontalAlign.Start)
  }
  @Builder private feedback() {
    if (this.externalChanged) {
      Column({ space: 6 }) {
        Text('配置已在其他位置更新，当前订阅草稿已保留。重新读取后再保存。').id('proxy-external-change')
          .fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
        this.textAction('proxy-reload-latest', '放弃草稿并重新读取', () => { this.reloadLatest(); })
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    if (this.feedbackText().length > 0) {
      Row({ space: 8 }) {
        if (this.busy) LoadingProgress().width(16).height(16).color(this.accent)
        Text(this.feedbackText()).id('proxy-feedback').fontSize(12).lineHeight(18)
          .fontColor(this.error || this.currentStatus.state === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
          .layoutWeight(1)
      }.width('100%').padding({ left: 2, right: 2 })
    }
  }
  @Builder private networkDetail() {
    Column({ space: 12 }) {
      this.targetBar()
      this.connectionCard()
      if (!this.loaded) {
        Column({ space: 12 }) {
          if (this.busy) LoadingProgress().width(24).height(24).color(this.accent)
          else this.textAction('proxy-retry', '重新读取', () => { this.loadTarget(); })
        }.width('100%').padding({ top: 20, bottom: 12 })
      } else {
        if (this.editingSubscription) this.subscriptionEditor()
        else if (this.subscriptionConfigured) this.preferencesCard()
      }
      this.feedback()
    }.id('network-proxy-detail').width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column({ space: 16 }) {
      if (this.leaveConfirm) {
        Column({ space: 10 }) {
          Text('还有未保存的插件配置').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text('离开会放弃当前及其他机器的插件草稿。已保存的设置和现有 SSH 会话会保留。').fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary'))
          Row({ space: 8 }) {
            Button('继续编辑', { type: ButtonType.Normal }).id('proxy-keep-editing').height(44).layoutWeight(1).borderRadius(10)
              .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary')).onClick(() => this.cancelLeave())
            Button('放弃并离开', { type: ButtonType.Normal }).id('proxy-discard-editing').height(44).layoutWeight(1).borderRadius(10)
              .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.error_color')).onClick(() => this.discardAndLeave())
          }.width('100%')
        }.width('100%').padding(16).borderRadius(14).backgroundColor($r('app.color.panel_background')).alignItems(HorizontalAlign.Start)
      }
      Scroll() {
        Column() {
          if (this.showCloudflare) {
            CloudflarePluginPage({ hosts: this.hosts, viewportWidth: this.viewportWidth - 40,
              onEditorState: (value: EditorStatus): void => { this.cloudflareEditor = value; this.reportEditorState(); } })
          } else if (this.showNetwork) this.networkDetail()
          else this.pluginCatalog()
        }.width('100%').constraintSize({ maxWidth: this.showNetwork ? 760 : 1100 })
          .padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start).enabled(!this.leaveConfirm)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('builtin-plugins-page').width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
