import { CloudflarePluginPage } from './CloudflarePluginPage';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SettingsSaveBar } from './SettingsSaveBar';
import { EditorStatus, editorLeaveDecision } from '../../../shared/model/EditorStatus';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { NetworkProxyStatus, NetworkProxyNode } from '../../../core/network/NetworkProxyModels';
import { PluginService, PluginConfigurationPatch, PluginSnapshot, PluginOperationResult, PluginOperationError } from '../../../core/application/PluginService';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { BuiltinPluginCard } from './BuiltinPluginCard';
import { CuratedPluginsPanel } from './CuratedPluginsPanel';
import { TaskSession } from '../../../core/workspace/WorkbenchModels';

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
  @Prop @Watch('viewportChanged') viewportWidth: number = 680;
  @Prop tasks: TaskSession[] = [];
  onOpenTask: (target: string, sessionId: string) => void = (_target: string, _sessionId: string): void => {};
  @Prop @Watch('hostsChanged') hosts: HostProfile[] = [];
  @Prop @Watch('networkVisibilityChanged') showNetwork: boolean = false;
  @Prop @Watch('cloudflareVisibilityChanged') showCloudflare: boolean = false;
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
  @State private cloudflareStates: PluginSnapshot[] = [];
  @State private catalogReadFailures: string[] = [];
  @State private cloudflareCatalogLoading: boolean = true;
  private catalogRequest: number = 0;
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
  private pageScroller: Scroller = new Scroller();
  private pageOffsets: Map<string, number> = new Map<string, number>();
  private scrollPage: string = 'catalog';
  private scrollTimer: number = -1;
  private watchedWidth: number = 0;
  private scrollWidth: number = 0;
  private scrollHeight: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.stopWatching = PluginService.subscribe((snapshot: PluginSnapshot): void => { this.observe(snapshot); });
    this.loadNaming(); this.hostsChanged();
    if (this.showNetwork) this.networkVisibilityChanged();
    this.restorePageScroll();
    this.reportEditorState();
  }
  aboutToDisappear(): void {
    this.active = false; this.request += 1; this.catalogRequest += 1;
    if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer);
    this.scrollTimer = -1;
    this.stopWatching?.(); this.stopWatching = undefined; this.onEditorState({ dirty: false, busy: false });
  }
  private pageScrollKey(): string { return this.showCloudflare ? 'cloudflare' : this.showNetwork ? 'network' : 'catalog'; }
  private viewportChanged(): void {
    if (this.watchedWidth === this.viewportWidth) return;
    this.watchedWidth = this.viewportWidth;
    this.restorePageScroll();
  }
  private pageSizeChanged(size: SizeOptions): void {
    const width = Number(size.width), height = Number(size.height);
    if (!Number.isFinite(width) || !Number.isFinite(height) || (width === this.scrollWidth && height === this.scrollHeight)) return;
    this.scrollWidth = width; this.scrollHeight = height;
    this.restorePageScroll();
  }
  private recordPageScroll(): void {
    if (!this.active || this.scrollTimer !== -1 || this.pageScrollKey() !== this.scrollPage) return;
    this.pageOffsets.set(this.scrollPage, this.pageScroller.currentOffset().yOffset);
  }
  private restorePageScroll(): void {
    if (!this.active) return;
    if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer);
    this.scrollPage = this.pageScrollKey();
    // Resize can emit a temporary zero offset before the new layout is ready.
    // Keep the saved offset until the next layout has been applied.
    this.scrollTimer = setTimeout((): void => {
      this.pageScroller.scrollTo({ xOffset: 0, yOffset: this.pageOffsets.get(this.scrollPage) ?? 0 });
      this.scrollTimer = -1;
    }, 40);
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
    if (!this.active) return;
    this.restorePageScroll();
    if (!this.showNetwork) this.loadCatalog();
    else if (!this.loaded && !this.busy) this.loadTarget();
  }
  private cloudflareVisibilityChanged(): void {
    if (!this.active) return;
    this.restorePageScroll();
    if (!this.showCloudflare) this.loadCatalog();
  }
  private hostsChanged(): void {
    this.loadCatalog();
    if (this.targetId !== 'local' && !this.hosts.some((host: HostProfile): boolean => host.id === this.targetId && !host.removed) && !this.busy) {
      this.keepDraft(); this.targetId = 'local'; this.loaded = false; this.networkVisibilityChanged();
    }
  }
  private async loadCatalog(): Promise<void> {
    const request = ++this.catalogRequest;
    const hosts = this.availableHosts().map((host: HostProfile): string => host.id);
    this.catalogStates = this.catalogStates.filter((item: PluginSnapshot): boolean => item.targetId === 'local' || hosts.includes(item.targetId));
    this.cloudflareStates = this.cloudflareStates.filter((item: PluginSnapshot): boolean => hosts.includes(item.targetId));
    const keys = new Set<string>(['network-proxy:local']);
    hosts.forEach((target: string): void => { keys.add('network-proxy:' + target); keys.add('cloudflare-tunnel:' + target); });
    this.catalogReadFailures = this.catalogReadFailures.filter((key: string): boolean => keys.has(key));
    this.cloudflareCatalogLoading = true;
    const reads = ['local'].concat(hosts).map((target: string): Promise<void> => this.readCatalog('network-proxy', target, request));
    await Promise.all(hosts.map((target: string): Promise<void> => this.readCatalog('cloudflare-tunnel', target, request)));
    if (this.active && request === this.catalogRequest) this.cloudflareCatalogLoading = false;
    // An unrelated proxy mutation can hold its read queue; don't delay the Tunnel summary behind it.
    await Promise.all(reads);
  }
  private catalogSnapshot(plugin: string, target: string): PluginSnapshot | undefined {
    const states = plugin === 'cloudflare-tunnel' ? this.cloudflareStates : this.catalogStates;
    return states.find((item: PluginSnapshot): boolean => item.targetId === target);
  }
  private catalogFailed(plugin: string, target: string): boolean { return this.catalogReadFailures.includes(plugin + ':' + target); }
  private async readCatalog(plugin: string, target: string, request: number): Promise<void> {
    const before = this.catalogSnapshot(plugin, target);
    try {
      const snapshot = await PluginService.get(plugin, target);
      if (this.active && request === this.catalogRequest) this.observeCatalog(snapshot);
    } catch (_) {
      // A successful newer event takes precedence over an older read failure. Never display raw storage errors.
      if (this.active && request === this.catalogRequest && before === this.catalogSnapshot(plugin, target))
        this.catalogReadFailures = this.catalogReadFailures.filter((key: string): boolean => key !== plugin + ':' + target).concat([plugin + ':' + target]);
    }
  }
  private observeCatalog(snapshot: PluginSnapshot): void {
    const cloudflare = snapshot.pluginId === 'cloudflare-tunnel';
    if (!cloudflare && snapshot.pluginId !== 'network-proxy') return;
    if ((cloudflare || snapshot.targetId !== 'local') && !this.availableHosts().some((host: HostProfile): boolean => host.id === snapshot.targetId)) return;
    const old = this.catalogSnapshot(snapshot.pluginId, snapshot.targetId);
    if (old && this.newerRevision(old.revision, snapshot.revision)) return;
    this.catalogReadFailures = this.catalogReadFailures.filter((key: string): boolean => key !== snapshot.pluginId + ':' + snapshot.targetId);
    const next = (cloudflare ? this.cloudflareStates : this.catalogStates)
      .filter((item: PluginSnapshot): boolean => item.targetId !== snapshot.targetId).concat([snapshot]);
    if (cloudflare) this.cloudflareStates = next; else this.catalogStates = next;
  }
  private cloudflareEnabledCount(): number {
    return this.cloudflareStates.filter((item: PluginSnapshot): boolean => !this.catalogFailed('cloudflare-tunnel', item.targetId) && item.cloudflare?.enabled === true).length;
  }
  private cloudflareConfiguredCount(): number {
    return this.cloudflareStates.filter((item: PluginSnapshot): boolean => !this.catalogFailed('cloudflare-tunnel', item.targetId) &&
      !!item.cloudflare?.hostname && item.cloudflare?.hasServiceToken === true).length;
  }
  private cloudflareFailureCount(): number {
    return this.availableHosts().filter((host: HostProfile): boolean => this.catalogFailed('cloudflare-tunnel', host.id)).length;
  }
  private cloudflareCatalogStatus(): string {
    if (!this.availableHosts().length) return '未添加 SSH 连接';
    if (this.cloudflareCatalogLoading) return '正在读取';
    const failed = this.cloudflareFailureCount();
    if (failed) return failed === this.availableHosts().length ? '读取失败' : '部分读取失败';
    const enabled = this.cloudflareEnabledCount();
    if (enabled) return '已启用 ' + enabled + ' 台';
    return this.cloudflareConfiguredCount() ? '均未启用' : '待配置';
  }
  private cloudflareCatalogHint(): string {
    const total = this.availableHosts().length;
    if (!total) return '请先保存 SSH 连接，再分别配置 Tunnel。';
    if (this.cloudflareCatalogLoading) return '正在读取已保存配置，不会发起连接测试。';
    const failed = this.cloudflareFailureCount();
    if (failed) return failed + ' / ' + total + ' 台配置读取失败；已读取配置中有 ' + this.cloudflareEnabledCount() + ' 台启用。请进入配置重试。';
    if (!this.cloudflareConfiguredCount()) return '请先配置域名和 Service Token，再按连接启用。';
    return this.cloudflareConfiguredCount() + ' / ' + total + ' 台已配置；启用仅影响新连接，不代表通路已验证。';
  }
  private localProxy(): PluginSnapshot | undefined {
    return this.catalogStates.find((item: PluginSnapshot): boolean => item.targetId === 'local');
  }
  private canChangeCatalogProxy(): boolean {
    const local = this.localProxy();
    const localDraft = this.targetId === 'local' ? this.editingSubscription || this.dirty() :
      this.drafts.get('local')?.editingSubscription === true;
    return !!local && !this.catalogFailed('network-proxy', 'local') && !this.catalogBusy && !this.busy && !localDraft &&
      (local.config.enabled || local.config.hasSubscriptionUrl || local.config.hasSubscriptionContent);
  }
  private catalogHint(): string {
    if (this.catalogFailed('network-proxy', 'local')) return '本机配置读取失败，请进入配置重新读取；未更改已保存设置。';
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
    } catch (error) {
      if (this.active) {
        if (error instanceof PluginOperationError && error.snapshot) this.observe(error.snapshot);
        this.catalogError = this.safeMessage((error as Error).message || '操作未完成，请重试');
      }
    } finally { if (this.active) this.catalogBusy = false; }
  }
  private catalogStatus(): string {
    if (this.catalogFailed('network-proxy', 'local')) return '本机读取失败';
    const local = this.catalogStates.find((item: PluginSnapshot): boolean => item.targetId === 'local');
    if (!local) return '正在读取本机配置…';
    if (!local.config.hasSubscriptionUrl && !local.config.hasSubscriptionContent) return '本机未配置';
    if (local.status.state === 'error') return '本机需要检查';
    return local.config.enabled ? '本机已开启' : '本机已关闭';
  }
  private catalogTone(): string {
    if (this.catalogFailed('network-proxy', 'local')) return 'warning';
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
  private scopeText(): string { return this.targetId === 'local' ? '只代理本机 AgentGo 的请求' : '只代理这台机器上 Pi 的请求'; }
  private dirty(): boolean { return this.loaded && (this.subscriptionUrl.length > 0 || this.subscriptionContent.length > 0); }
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
    this.namingError = '';
    try { this.observe(await PluginService.get('session-naming', 'local')); }
    catch (_) { if (this.active) this.namingError = '自动命名设置暂时不可用'; }
  }
  private async changeNaming(value: boolean): Promise<void> {
    if (!this.namingLoaded || this.namingBusy || value === this.namingEnabled) return;
    this.namingBusy = true; this.namingError = '';
    try {
      const result = await PluginService.setEnabled('session-naming', 'local', value, this.namingRevision);
      if (!this.active) return;
      this.observe(result.snapshot);
    } catch (error) {
      if (this.active) {
        if (error instanceof PluginOperationError && error.snapshot) this.observe(error.snapshot);
        this.namingError = this.safeMessage((error as Error).message || '保存失败，请重试');
      }
    }
    finally { if (this.active) this.namingBusy = false; }
  }
  private observe(snapshot: PluginSnapshot): void {
    if (!this.active) return;
    if (snapshot.pluginId === 'session-naming') {
      if (this.newerRevision(this.namingRevision, snapshot.revision)) return;
      this.namingEnabled = snapshot.config.enabled; this.namingRevision = snapshot.revision; this.namingLoaded = true; return;
    }
    if (snapshot.pluginId === 'cloudflare-tunnel') { this.observeCatalog(snapshot); return; }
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
  private async perform(action: string, node: string = '', patch?: PluginConfigurationPatch): Promise<boolean> {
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
      const newest = this.latestSnapshot && this.newerRevision(this.latestSnapshot.revision, result.snapshot.revision) ? this.latestSnapshot : result.snapshot;
      this.applySnapshot(newest); this.notice = this.safeMessage(result.message); this.keepDraft(); return true;
    } catch (error) {
      if (this.active && this.request === request) {
        if (error instanceof PluginOperationError && error.snapshot) {
          this.applyPublic(error.snapshot);
          if (error.code === 'REVISION_CONFLICT') {
            if (this.editingSubscription || this.dirty()) this.externalChanged = true;
            else this.applySnapshot(error.snapshot);
          }
        }
        this.error = this.safeMessage((error as Error).message || '操作未完成，请重试'); this.keepDraft();
      }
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
    const patch: PluginConfigurationPatch = { subscriptionUrl: this.source === 'url' ? this.subscriptionUrl.trim() : '',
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
    Column({ space: ComponentMetrics.spaceLg }) {
      Text('按需配置功能，开关作用范围见各插件说明').fontSize(ComponentMetrics.typeCaption)
        .fontColor($r('app.color.text_secondary')).width('100%')
      GridRow({ columns: this.viewportWidth >= 680 ? 2 : 1, gutter: ComponentMetrics.spaceMd }) {
        GridCol() { this.networkPluginCard() }
        GridCol() { this.namingPluginCard() }
        GridCol() { this.cloudflarePluginCard() }
      }.id('builtin-plugin-cards').width('100%')
      CuratedPluginsPanel({ hosts: this.hosts, tasks: this.tasks, viewportWidth: this.viewportWidth,
        onOpenTask: (target: string, sessionId: string): void => this.onOpenTask(target, sessionId) })
    }.id('builtin-plugins-catalog').width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private cloudflarePluginCard() {
    BuiltinPluginCard({ pluginId: 'cloudflare-tunnel', cardId: 'builtin-plugin-cloudflare', title: 'Cloudflare Tunnel',
      scope: '按 SSH 连接独立启用', description: this.cloudflareCatalogHint(), status: this.cloudflareCatalogStatus(),
      tone: this.cloudflareFailureCount() ? 'warning' : 'neutral',
      actionId: 'cloudflare-open-config', actionLabel: '按连接配置', actionDescription: '选择 SSH 连接，配置并启停 Cloudflare Tunnel',
      onAction: () => this.onOpenCloudflare() })
  }
  @Builder private namingPluginCard() {
    BuiltinPluginCard({ pluginId: 'session-naming', cardId: 'builtin-plugin-session-naming', title: '会话自动命名',
      scope: '全局与项目会话', description: '首轮回复后用一次简短请求生成标题，手动名称保留。', footnote: '复用当前模型',
      showSwitch: true, switchOn: this.namingLoaded && this.namingEnabled, canToggle: this.namingLoaded && !this.namingBusy,
      toggleId: 'session-naming-enabled', toggleLabel: '启用全局与项目会话自动命名', onToggle: (value: boolean) => { this.changeNaming(value); },
      status: this.namingBusy ? '正在保存' : !this.namingLoaded ? (this.namingError ? '读取失败' : '正在读取') : this.namingEnabled ? '已开启' : '已关闭',
      tone: this.namingError ? 'warning' : this.namingLoaded && this.namingEnabled ? 'success' : 'neutral', error: this.namingError,
      actionId: 'naming-reload', actionLabel: this.namingError ? '重读配置' : '', canAct: !this.namingBusy,
      onAction: () => { this.loadNaming(); } })
  }
  @Builder private networkPluginCard() {
    BuiltinPluginCard({ pluginId: 'network-proxy', cardId: 'builtin-plugin-mihomo', title: '网络代理',
      scope: '开关仅作用于本机', description: this.catalogHint(),
      showSwitch: true, switchOn: this.localProxy()?.config.enabled ?? false, canToggle: this.canChangeCatalogProxy(),
      toggleId: 'proxy-catalog-enabled', toggleLabel: '启用本机网络代理，SSH 机器请进入按机器配置',
      onToggle: (value: boolean) => { this.changeCatalogProxy(value); },
      status: this.catalogBusy ? '正在应用' : this.catalogStatus(), tone: this.catalogTone(), error: this.catalogError,
      actionId: 'proxy-open-config', actionLabel: '按机器配置', actionDescription: '配置本机或 SSH 机器的网络代理',
      canAct: !this.catalogBusy && !this.busy, onAction: () => this.onOpenNetwork() })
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
      Scroll(this.pageScroller) {
        Column() {
          if (this.showCloudflare) {
            CloudflarePluginPage({ hosts: this.hosts, viewportWidth: this.viewportWidth - 40,
              onEditorState: (value: EditorStatus): void => { this.cloudflareEditor = value; this.reportEditorState(); } })
          } else if (this.showNetwork) this.networkDetail()
          else this.pluginCatalog()
        }.width('100%').constraintSize({ maxWidth: this.showNetwork ? 760 : 1100 })
          .padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start).enabled(!this.leaveConfirm)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
        .onDidScroll((): void => this.recordPageScroll())
        .onSizeChange((_old: SizeOptions, size: SizeOptions): void => this.pageSizeChanged(size))
    }.id('builtin-plugins-page').width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
