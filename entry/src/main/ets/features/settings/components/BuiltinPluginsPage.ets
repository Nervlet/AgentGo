import { localized } from '../../../shared/i18n/Localization';
import { SavedSecretView } from './SavedSecretView';
import { NetworkProxyRuntime } from '../../../core/network/NetworkProxyRuntime';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SettingsSaveBar } from './SettingsSaveBar';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SubscriptionDownloadMode, NetworkProxyStatus, NetworkProxyNode } from '../../../core/network/NetworkProxyModels';
import { PluginService, PluginConfigurationPatch, PluginSnapshot, PluginOperationResult, PluginOperationError } from '../../../core/application/PluginService';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SettingsRow } from './SettingsRow';
import { PageHeader } from '../../../shared/components/PageHeader';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { SettingsDevicePicker } from './SettingsDevicePicker';
import { CuratedPluginsPanel } from './CuratedPluginsPanel';
import { LocalLinuxPlugin } from './LocalLinuxPlugin';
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
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('viewportChanged') viewportWidth: number = 680;
  @Prop tasks: TaskSession[] = [];
  onOpenTask: (target: string, sessionId: string) => void = (_target: string, _sessionId: string): void => {};
  @Prop @Watch('hostsChanged') hosts: HostProfile[] = [];
  @Prop @Watch('networkVisibilityChanged') showNetwork: boolean = false;
  @Prop rootBackVisible: boolean = true;
  @State private pluginDetail: string = '';
  @State private linuxBusy: boolean = false;
  @State private curatedBusy: boolean = false;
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
  @State private catalogReadFailures: string[] = [];
  private catalogRequest: number = 0;
  onOpenNetwork: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @State private editingSubscription: boolean = false;
  @State private subscriptionConfigured: boolean = false;
  @State private targetId: string = 'local';
  @State private proxyEnabled: boolean = false;
  @State @Watch('reportEditorState') private subscriptionUrl: string = '';
  @State @Watch('reportEditorState') private subscriptionContent: string = '';
  @State private source: string = 'url';
  @State private subscriptionDownloadMode: SubscriptionDownloadMode = 'current';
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
  private restoringDraft: boolean = false;
  private targetKey: string = 'local';
  private request: number = 0;
  private stopWatching: (() => void) | undefined = undefined;
  private pageScroller: Scroller = new Scroller();
  private pageOffsets: Map<string, number> = new Map<string, number>();
  private scrollPage: string = 'catalog:local';
  private scrollTimer: number = -1;
  private watchedWidth: number = 0;
  private scrollWidth: number = 0;
  private scrollHeight: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.targetId = SettingsDrafts.get('proxy/target') ?? 'local';
    this.targetKey = SettingsDrafts.get('proxy/target-key') ?? this.deviceKey(this.targetId);
    this.restoreDraft();
    this.stopWatching = PluginService.subscribe((snapshot: PluginSnapshot): void => { this.observe(snapshot); });
    this.loadNaming(); this.hostsChanged();
    if (this.showNetwork) this.networkVisibilityChanged();
    this.restorePageScroll();
    this.reportEditorState();
  }
  aboutToDisappear(): void {
    this.keepDraft(); SettingsDrafts.flush();
    this.active = false; this.request += 1; this.catalogRequest += 1;
    if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer);
    this.scrollTimer = -1;
    this.stopWatching?.(); this.stopWatching = undefined; this.onEditorState({ dirty: false, busy: false });
  }
  private pageScrollKey(): string { return (this.showNetwork ? 'network' : this.pluginDetail || 'catalog') + ':' + this.targetId; }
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
    let dirty = this.dirty();
    this.drafts.forEach((draft: ProxyEditorDraft, target: string): void => {
      if (target !== this.targetId && (draft.subscriptionUrl.length > 0 || draft.subscriptionContent.length > 0)) dirty = true;
    });
    return { dirty, busy: this.busy || this.namingBusy || this.curatedBusy || this.linuxBusy };
  }
  private reportEditorState(): void { if (this.active) { if (!this.busy) this.keepDraft(); this.onEditorState(this.editorStatus()); } }
  private requestLeave(): void { this.tryLeave(this.leaveRequest); }
  private back(): void { this.tryLeave(0); }
  private tryLeave(id: number): void {
    if (this.editorStatus().busy) { if (id > 0) this.onLeaveCancelled(id); return; }
    this.keepDraft(); SettingsDrafts.flush();
    if (id === 0 && this.pluginDetail) { this.openPlugin(''); return; }
    if (id > 0) this.onLeaveAllowed(id); else this.onClose();
  }
  private networkVisibilityChanged(): void {
    if (!this.active) return;
    this.restorePageScroll();
    if (!this.showNetwork) this.loadCatalog();
    else if (!this.busy) { if (!this.loaded) this.loadTarget(); else this.refreshStatus(); }
  }
  private hostsChanged(): void {
    this.loadCatalog();
    if (!this.targetExists()) this.error = this.localized($r('app.string.settings_the_current_ssh_connection_was_removed_your_draft_is_preserved_re_230'));
  }
  private async loadCatalog(): Promise<void> {
    const request = ++this.catalogRequest;
    const hosts = this.availableHosts().map((host: HostProfile): string => host.id);
    this.catalogStates = this.catalogStates.filter((item: PluginSnapshot): boolean => item.targetId === 'local' || hosts.includes(item.targetId));
    this.catalogReadFailures = this.catalogReadFailures.filter((key: string): boolean =>
      key === 'network-proxy:local' || hosts.some((target: string): boolean => key === 'network-proxy:' + target));
    if (!this.targetExists()) return;
    await this.readCatalog('network-proxy', this.targetId, request);
  }
  private catalogSnapshot(plugin: string, target: string): PluginSnapshot | undefined {
    return this.catalogStates.find((item: PluginSnapshot): boolean => item.targetId === target);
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
    if (snapshot.pluginId !== 'network-proxy') return;
    if (snapshot.targetId !== 'local' && !this.availableHosts().some((host: HostProfile): boolean => host.id === snapshot.targetId)) return;
    const old = this.catalogSnapshot(snapshot.pluginId, snapshot.targetId);
    if (old && this.newerRevision(old.revision, snapshot.revision)) return;
    this.catalogReadFailures = this.catalogReadFailures.filter((key: string): boolean => key !== snapshot.pluginId + ':' + snapshot.targetId);
    const next = this.catalogStates
      .filter((item: PluginSnapshot): boolean => item.targetId !== snapshot.targetId).concat([snapshot]);
    this.catalogStates = next;
  }
  private catalogStatus(): string {
    if (!this.targetExists()) return this.localized($r('app.string.settings_connection_removed_231'));
    if (this.catalogFailed('network-proxy', this.targetId)) return this.localized($r('app.string.settings_could_not_read_232'));
    const snapshot = this.catalogSnapshot('network-proxy', this.targetId);
    if (!snapshot) return this.localized($r('app.string.settings_reading_233'));
    if (snapshot.status.state === 'error') return this.localized($r('app.string.settings_needs_attention_234'));
    if (snapshot.config.enabled) return this.localized($r('app.string.settings_enabled_235'));
    return snapshot.config.hasSubscriptionUrl || snapshot.config.hasSubscriptionContent ? this.localized($r('app.string.settings_off_236')) : this.localized($r('app.string.settings_needs_setup_237'));
  }
  private catalogTone(): string {
    const snapshot = this.catalogSnapshot('network-proxy', this.targetId);
    if (this.catalogFailed('network-proxy', this.targetId) || snapshot?.status.state === 'error') return 'warning';
    return snapshot?.config.enabled && this.targetExists() ? 'positive' : 'neutral';
  }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile) => host.removed !== true); }
  private targetExists(): boolean {
    return this.targetKey === this.deviceKey(this.targetId) && (this.targetId === 'local' || this.availableHosts().some((host: HostProfile): boolean => host.id === this.targetId));
  }
  private targetLabel(): string {
    return this.targetId === 'local' ? this.localized($r('app.string.settings_this_device_187')) : this.availableHosts().find((host: HostProfile): boolean => host.id === this.targetId)?.name ?? this.localized($r('app.string.settings_connection_removed_231'));
  }
  private targetOptions(): string[] {
    const options: string[] = [this.localized($r('app.string.settings_this_device_187'))];
    this.availableHosts().forEach((host: HostProfile): void => { options.push(host.name); });
    if (!this.targetExists()) options.push(this.localized($r('app.string.settings_connection_removed_231')));
    return options;
  }
  private targetIndex(): number {
    if (this.targetId === 'local') return 0;
    const index = this.availableHosts().findIndex((host: HostProfile): boolean => host.id === this.targetId);
    return index >= 0 ? index + 1 : this.targetOptions().length - 1;
  }
  private scopeText(): string { return this.targetId === 'local' ? this.localized($r('app.string.settings_only_for_agentgo_network_requests_on_this_device_238')) : this.localized($r('app.string.settings_only_for_agent_requests_on_the_selected_device_239')); }
  private dirty(): boolean { return this.loaded && (this.subscriptionUrl.length > 0 || this.subscriptionContent.length > 0); }
  private canOperate(): boolean { return this.targetExists() && this.loaded && this.proxyEnabled && !this.dirty() && !this.externalChanged; }
  private deviceKey(id: string): string {
    if (id === 'local') return 'local';
    const host = this.hosts.find((item: HostProfile): boolean => item.id === id && !item.removed);
    return host ? JSON.stringify([host.id, host.hostname, host.port, host.username, host.authentication, host.credentialId]) : 'missing:' + id;
  }
  private draftKey(): string { return 'proxy/draft/' + this.targetKey; }
  private restoreDraft(): void {
    const draft = SettingsDrafts.read<ProxyEditorDraft>(this.draftKey());
    if (!draft?.snapshot) return;
    this.restoringDraft = true;
    this.applySnapshot(draft.snapshot); this.editingSubscription = draft.editingSubscription;
    this.subscriptionUrl = draft.subscriptionUrl; this.subscriptionContent = draft.subscriptionContent; this.source = draft.source;
    this.revision = draft.revision; this.externalChanged = draft.externalChanged;
    this.drafts.set(this.targetId, draft); this.restoringDraft = false;
  }
  private keepDraft(): void {
    if (!this.active || this.restoringDraft || !this.loaded) return;
    const draft = new ProxyEditorDraft();
    draft.editingSubscription = this.editingSubscription; draft.subscriptionUrl = this.subscriptionUrl;
    draft.subscriptionContent = this.subscriptionContent; draft.source = this.source; draft.revision = this.revision;
    draft.externalChanged = this.externalChanged; draft.snapshot = this.latestSnapshot;
    this.drafts.set(this.targetId, draft);
    SettingsDrafts.put('proxy/target', this.targetId); SettingsDrafts.put('proxy/target-key', this.targetKey);
    if (this.dirty()) SettingsDrafts.put(this.draftKey(), JSON.stringify(draft)); else SettingsDrafts.remove(this.draftKey());
  }
  private applyPublic(snapshot: PluginSnapshot): void {
    this.proxyEnabled = snapshot.config.enabled; this.mode = snapshot.config.mode; this.selectedNode = snapshot.config.selectedNode;
    this.subscriptionConfigured = snapshot.config.hasSubscriptionUrl || snapshot.config.hasSubscriptionContent;
    this.currentStatus = snapshot.status; this.latestSnapshot = snapshot;
  }
  private applySnapshot(snapshot: PluginSnapshot): void {
    this.subscriptionDownloadMode = SettingsDrafts.get('proxy/download-mode/' + this.targetKey) === 'direct' ? 'direct' : 'current';
    this.applyPublic(snapshot); this.revision = snapshot.revision; this.externalChanged = false;
    this.subscriptionUrl = ''; this.subscriptionContent = '';
    this.source = snapshot.config.hasSubscriptionUrl || !snapshot.config.hasSubscriptionContent ? 'url' : 'content';
    this.editingSubscription = !this.subscriptionConfigured; this.loaded = true;
  }
  private async loadNaming(): Promise<void> {
    this.namingError = '';
    try { this.observe(await PluginService.get('session-naming', 'local')); }
    catch (_) { if (this.active) this.namingError = this.localized($r('app.string.settings_automatic_naming_settings_are_unavailable_240')); }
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
        this.namingError = this.safeMessage((error as Error).message || this.localized($r('app.string.settings_could_not_save_try_again_139')));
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
    if (this.editorStatus().busy) return;
    const id = index === 0 ? 'local' : this.availableHosts()[index - 1]?.id;
    if (!id || (id === this.targetId && this.targetExists())) return;
    this.recordPageScroll(); this.keepDraft(); this.request++;
    this.restoringDraft = true; this.targetId = id; this.targetKey = this.deviceKey(id);
    this.subscriptionDownloadMode = SettingsDrafts.get('proxy/download-mode/' + this.targetKey) === 'direct' ? 'direct' : 'current';
    this.error = ''; this.notice = ''; this.progress = '';
    this.loaded = false; this.latestSnapshot = undefined;
    this.subscriptionUrl = ''; this.subscriptionContent = ''; this.externalChanged = false;
    this.currentStatus = { state: 'disabled', message: '', node: '', version: '', updatedAt: 0, nodes: [] };
    this.restoreDraft(); this.restoringDraft = false;
    this.restorePageScroll(); this.reportEditorState();
    await this.loadCatalog();
    if (this.showNetwork && this.targetId === id) {
      if (!this.loaded) await this.loadTarget(); else await this.refreshStatus();
    }
  }
  private async readSavedSubscription(): Promise<string> {
    const target = this.targetId, key = this.targetKey, revision = this.revision;
    if (key !== this.deviceKey(target)) throw new Error(this.localized($r('app.string.settings_device_connection_changed_241')));
    const config = await NetworkProxyRuntime.load(target);
    try {
      if (key !== this.deviceKey(target) || String(config.revision ?? 0) !== revision) throw new Error(this.localized($r('app.string.settings_configuration_changed_reload_it_242')));
      return this.latestSnapshot?.config.hasSubscriptionUrl ? config.subscriptionUrl : config.subscriptionContent;
    } finally { config.subscriptionUrl = ''; config.subscriptionContent = ''; }
  }
  private changeSource(source: string): void { if (this.source !== source) { this.source = source; this.notice = ''; this.keepDraft(); } }
  private changeUrl(value: string): void { this.subscriptionUrl = value; this.notice = ''; this.keepDraft(); }
  private changeContent(value: string): void { this.subscriptionContent = value; this.notice = ''; this.keepDraft(); }
  private safeMessage(message: string): string {
    let result = message;
    if (this.subscriptionUrl.length > 0) result = result.split(this.subscriptionUrl).join(this.localized($r('app.string.settings_subscription_url_243')));
    return result.replace(/(?:https?|ss|ssr|vmess|vless|trojan|hysteria2|tuic):[/][/][^\s]+/gi, this.localized($r('app.string.settings_address_hidden_31'))).slice(0, 500);
  }
  private async loadTarget(): Promise<void> {
    if (!this.targetExists()) return;
    if (this.targetId !== 'local') this.readCatalog('network-proxy', 'local', this.catalogRequest);
    const request = ++this.request; const target = this.targetId;
    this.busy = true; this.loaded = false; this.error = ''; this.notice = ''; this.progress = this.localized($r('app.string.settings_reading_configuration_244'));
    try {
      const snapshot = await PluginService.get('network-proxy', target);
      if (!this.active || this.request !== request) return;
      this.applySnapshot(snapshot); this.progress = target === 'local' ? this.localized($r('app.string.settings_checking_local_status_245')) : this.localized($r('app.string.settings_checking_remote_status_246'));
      const refreshed = await PluginService.get('network-proxy', target, true);
      if (!this.active || this.request !== request) return;
      this.applySnapshot(refreshed); this.keepDraft();
    } catch (error) {
      if (this.active && this.request === request) this.error = this.safeMessage((error as Error).message || this.localized($r('app.string.settings_could_not_read_try_again_247')));
    } finally {
      if (this.active && this.request === request) { this.busy = false; this.progress = ''; }
    }
  }
  private newerRevision(left: string, right: string): boolean {
    return left.length > right.length || (left.length === right.length && left > right);
  }
  private async perform(action: string, node: string = '', patch?: PluginConfigurationPatch): Promise<boolean> {
    if (this.busy || !this.loaded || !this.targetExists() || this.externalChanged ||
      (['update', 'node', 'test'].includes(action) && (!this.canOperate() || this.editingSubscription))) return false;
    const request = ++this.request; const target = this.targetId; const expected = this.revision;
    this.busy = true; this.error = ''; this.notice = '';
    this.progress = action === 'save' ? this.localized($r('app.string.settings_saving_subscription_and_configuration_248')) : action === 'update' ? this.localized($r('app.string.settings_updating_subscription_249')) :
      action === 'node' ? this.localized($r('app.string.settings_switching_connection_250')) : action === 'test' ? this.localized($r('app.string.settings_testing_connection_251')) : this.localized($r('app.string.settings_applying_configuration_252'));
    try {
      let result: PluginOperationResult;
      if (action === 'save' || action === 'mode') result = await PluginService.configure('network-proxy', target, patch ?? {}, expected, this.subscriptionDownloadMode);
      else if (action === 'enabled') result = await PluginService.setEnabled('network-proxy', target, patch?.enabled ?? false, expected, this.subscriptionDownloadMode);
      else if (action === 'update') result = await PluginService.update('network-proxy', target, expected, this.subscriptionDownloadMode);
      else if (action === 'node') result = await PluginService.selectNode('network-proxy', target, node, expected);
      else result = await PluginService.test('network-proxy', target, expected);
      if (!this.active || this.request !== request) return false;
      const newest = this.latestSnapshot && this.newerRevision(this.latestSnapshot.revision, result.snapshot.revision) ? this.latestSnapshot : result.snapshot;
      this.applySnapshot(newest); this.notice = this.safeMessage(result.message); this.keepDraft(); await SettingsDrafts.flush(); return true;
    } catch (error) {
      if (this.active && this.request === request) {
        if (error instanceof PluginOperationError && error.snapshot) {
          this.applyPublic(error.snapshot);
          if (error.code === 'REVISION_CONFLICT') {
            if (this.editingSubscription || this.dirty()) this.externalChanged = true;
            else this.applySnapshot(error.snapshot);
          }
        }
        this.error = this.safeMessage((error as Error).message || this.localized($r('app.string.settings_action_incomplete_try_again_253'))); this.keepDraft();
      }
      return false;
    } finally {
      if (this.active && this.request === request) { this.busy = false; this.progress = ''; }
    }
  }
  private async refreshStatus(): Promise<void> {
    if (this.busy || !this.loaded) return;
    const request = ++this.request; const target = this.targetId;
    this.busy = true; this.error = ''; this.notice = ''; this.progress = this.localized($r('app.string.settings_refreshing_connection_status_254'));
    try {
      const snapshot = await PluginService.get('network-proxy', target, true);
      if (!this.active || this.request !== request) return;
      if (this.editingSubscription || this.dirty()) {
        this.applyPublic(snapshot); this.externalChanged = this.externalChanged || snapshot.revision !== this.revision;
      } else this.applySnapshot(snapshot);
      this.keepDraft();
    } catch (error) {
      if (this.active && this.request === request) this.error = this.safeMessage((error as Error).message || this.localized($r('app.string.settings_status_is_unavailable_try_again_255')));
    } finally {
      if (this.active && this.request === request) { this.busy = false; this.progress = ''; }
    }
  }
  private async reloadLatest(): Promise<void> {
    if (this.busy) return;
    this.drafts.delete(this.targetId); SettingsDrafts.remove(this.draftKey()); await this.loadTarget();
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
    return this.targetExists() && this.loaded && !this.busy && !this.externalChanged && value.length > 0;
  }
  private canReuseLocalSubscription(): boolean {
    return this.targetId !== 'local' && this.targetExists() && this.loaded && !this.busy && !this.dirty() && !this.externalChanged &&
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
    return this.targetExists() && this.loaded && !this.busy && !this.editingSubscription && !this.externalChanged &&
      (this.subscriptionConfigured || this.proxyEnabled);
  }
  private connectionHint(): string {
    if (!this.loaded) return this.localized($r('app.string.settings_reading_configuration_244'));
    if (!this.subscriptionConfigured) return this.localized($r('app.string.settings_add_and_save_a_subscription_before_enabling_256'));
    if (this.editingSubscription) return this.localized($r('app.string.settings_save_or_cancel_subscription_changes_first_257'));
    if (this.externalChanged) return this.localized($r('app.string.settings_reload_the_latest_configuration_first_258'));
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
    if (!this.loaded) return this.localized($r('app.string.settings_reading_233'));
    if (this.busy) return this.localized($r('app.string.settings_processing_259'));
    if (!this.subscriptionConfigured) return this.localized($r('app.string.settings_no_subscription_configured_260'));
    if (this.currentStatus.state === 'error') return this.localized($r('app.string.settings_needs_attention_234'));
    if (!this.proxyEnabled) return this.localized($r('app.string.settings_off_236'));
    return this.currentStatus.state === 'running' ? this.localized($r('app.string.settings_enabled_235')) : this.localized($r('app.string.settings_waiting_for_connection_261'));
  }
  private nodeName(): string { return this.currentStatus.node || this.selectedNode || this.localized($r('app.string.settings_enable_to_select_a_connection_262')); }
  private feedbackText(): string {
    if (this.busy) return this.progress;
    return this.error || (this.currentStatus.state === 'error' ? this.safeMessage(this.currentStatus.message) : this.notice);
  }

  @Builder private textAction(id: string, label: string, action: () => void, available: () => boolean = (): boolean => true) {
    FormAction({ actionId: id, label, quiet: true, available: available() && !this.busy, onAction: action })
  }
  @Builder private iconAction(id: string, name: string, label: string, action: () => void, available: () => boolean = (): boolean => true) {
    IconButton({ buttonId: id, icon: name, label, available: available() && !this.busy, onAction: action })
  }
  private isCatalog(): boolean { return !this.showNetwork && !this.pluginDetail; }
  private openPlugin(id: string): void {
    if (this.editorStatus().busy) return;
    this.recordPageScroll(); this.pluginDetail = id; this.restorePageScroll();
  }
  private pageTitle(): string {
    if (this.showNetwork) return this.localized($r('app.string.settings_network_acceleration_263'));
    if (this.pluginDetail === 'local-linux') return this.localized($r('app.string.settings_on_device_linux_264'));
    if (this.pluginDetail === 'web-access') return 'Web Access';
    if (this.pluginDetail === 'browser-use') return 'Browser Use';
    return this.localized($r('app.string.settings_plugins_57'));
  }
  private headerPlugin(): string {
    return this.showNetwork ? 'network-proxy' : this.pluginDetail;
  }
  @Builder private pluginCatalog() {
    Column() {
      Column({ space: ComponentMetrics.spaceXl }) {
        Column() {
          this.sectionTitle(this.localized($r('app.string.settings_all_sessions_265')))
          this.namingSetting()
        }.id('plugin-global-settings').width('100%')
        this.sectionTitle(this.localized($r('app.string.settings_plugins_on_device'), this.targetLabel()))
        if (!this.targetExists()) Text(this.localized($r('app.string.settings_this_connection_was_removed_select_another_device_your_unsaved_dr_267')))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      }.width('100%').visibility(this.isCatalog() ? Visibility.Visible : Visibility.None)
      LocalLinuxPlugin({ detailVisible: this.pluginDetail === 'local-linux', onOpen: (): void => this.openPlugin('local-linux'),
        onBusyChanged: (value: boolean): void => { this.linuxBusy = value; this.reportEditorState(); } })
        .visibility(this.targetId === 'local' && (this.isCatalog() || this.pluginDetail === 'local-linux') ? Visibility.Visible : Visibility.None)
      Column() {
        this.networkPluginRow()
      }.width('100%').visibility(this.isCatalog() && this.targetExists() ? Visibility.Visible : Visibility.None)
      CuratedPluginsPanel({ targetId: this.targetId === 'local' || !this.targetExists() ? '' : this.targetId,
        visible: !this.showNetwork, tasks: this.tasks, detailId: this.pluginDetail,
        onOpen: (id: string): void => this.openPlugin(id),
        onBusyChanged: (value: boolean): void => { this.curatedBusy = value; this.reportEditorState(); },
        onOpenTask: (target: string, sessionId: string): void => this.onOpenTask(target, sessionId) })
        .visibility(this.targetId !== 'local' && this.targetExists() ? Visibility.Visible : Visibility.None)
    }.id('builtin-plugins-catalog').width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private sectionTitle(title: string) {
    Text(title).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
      .padding({ bottom: ComponentMetrics.spaceMd }).border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private namingSetting() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row({ space: ComponentMetrics.spaceMd }) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(this.localized($r('app.string.settings_automatic_naming_268'))).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(this.localized($r('app.string.settings_keep_manually_set_titles_269'))).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.namingBusy || (!this.namingLoaded && !this.namingError)) LoadingProgress().width(20).height(20).color(this.accent)
        Toggle({ type: ToggleType.Switch, isOn: this.namingLoaded && this.namingEnabled })
          .id('session-naming-enabled').width(44).height(28).selectedColor(this.accent)
          .responseRegion({ x: -6, y: -8, width: 56, height: 44 })
          .enabled(this.namingLoaded && !this.namingBusy).accessibilityText(this.localized($r('app.string.settings_automatically_name_sessions_on_all_devices_270')))
          .onChange((value: boolean): void => { this.changeNaming(value); })
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.settingsRowHeight })
      if (this.namingError) {
        Row() {
          Text(this.namingError).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.warning_color')).layoutWeight(1)
          this.textAction('naming-reload', this.localized($r('app.string.settings_reload_148')), () => { this.loadNaming(); }, () => !this.namingBusy)
        }.width('100%')
      }
    }.id('builtin-plugin-session-naming').width('100%').alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private networkPluginRow() {
    SettingsRow({ icon: 'globe', rowId: 'proxy-open-config', title: this.localized($r('app.string.settings_network_acceleration_263')),
      description: this.targetId === 'local' ? this.localized($r('app.string.settings_model_requests_and_resource_downloads_271')) : this.localized($r('app.string.settings_agent_requests_on_the_selected_device_272')), status: this.catalogStatus(), tone: this.catalogTone(),
      available: !this.editorStatus().busy, onOpen: () => this.onOpenNetwork() })
  }
  @Builder private targetPicker() {
    if (this.isCatalog()) {
      SettingsDevicePicker({ pickerId: 'plugin-target', options: this.targetOptions(), selectedIndex: this.targetIndex(),
        available: !this.editorStatus().busy, onSelect: (index: number): void => { this.selectTarget(index); } })
    }
  }
  private changeSubscriptionDownloadMode(index: number): void {
    this.subscriptionDownloadMode = index === 0 ? 'direct' : 'current';
    SettingsDrafts.put('proxy/download-mode/' + this.targetKey, this.subscriptionDownloadMode);
    SettingsDrafts.flush();
  }
  @Builder private subscriptionDownloadPicker() {
    Row({ space: ComponentMetrics.spaceSm }) {
      Text(this.localized($r('app.string.settings_subscription_download_mode'))).fontSize(ComponentMetrics.typeLabel)
        .fontColor($r('app.color.text_primary')).layoutWeight(1)
      Select([{ value: this.localized($r('app.string.settings_subscription_download_direct')) },
        { value: this.localized($r('app.string.settings_subscription_download_current')) }])
        .id('proxy-subscription-download-mode').layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
        .selected(this.subscriptionDownloadMode === 'direct' ? 0 : 1)
        .value(this.subscriptionDownloadMode === 'direct' ? this.localized($r('app.string.settings_subscription_download_direct')) : this.localized($r('app.string.settings_subscription_download_current')))
        .font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
        .accessibilityText(this.localized($r('app.string.settings_subscription_download_mode')))
        .enabled(this.loaded && !this.busy).onSelect((index: number): void => { this.changeSubscriptionDownloadMode(index); })
    }.width('100%')
  }
  @Builder private subscriptionEditor() {
    Column({ space: ComponentMetrics.spaceMd }) {
      Row() {
        Text(this.source === 'url' ? this.localized($r('app.string.settings_subscription_link_273')) : this.localized($r('app.string.settings_configuration_text_274'))).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        if (this.subscriptionConfigured) this.iconAction('proxy-cancel-edit', 'close', this.localized($r('app.string.settings_cancel_subscription_change_275')), () => { this.cancelSubscription(); })
      }.width('100%')
      if (this.targetId !== 'local') {
        this.textAction('proxy-reuse-local', this.localized($r('app.string.settings_copy_local_subscription_and_enable_276')), () => { this.reuseLocalSubscription(); }, () => this.canReuseLocalSubscription())
      }
      if (this.source === 'url') {
        this.subscriptionDownloadPicker()
        TextInput({ text: this.subscriptionUrl, placeholder: this.localized($r('app.string.settings_paste_subscription_link_277')) }).id('proxy-subscription-url')
          .constraintSize({ minHeight: 48 }).fontSize(ComponentMetrics.typeBody).type(InputType.Normal).maxLength(4096).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
          .enabled(this.loaded && !this.busy).onChange((value: string) => { this.changeUrl(value); })
      } else {
        TextArea({ text: this.subscriptionContent, placeholder: this.localized($r('app.string.settings_paste_configuration_text_278')) }).id('proxy-subscription-content')
          .height(144).fontSize(ComponentMetrics.typeBody).maxLength(524288).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
          .enabled(this.loaded && !this.busy).onChange((value: string) => { this.changeContent(value); })
      }
      Row() {
        Blank().layoutWeight(1)
        FormAction({ actionId: 'proxy-change-source', quiet: true, available: this.loaded && !this.busy,
          label: this.source === 'url' ? this.localized($r('app.string.settings_configuration_text_274')) : this.localized($r('app.string.settings_subscription_link_273')),
          onAction: (): void => { this.changeSource(this.source === 'url' ? 'content' : 'url'); } })
      }.width('100%').margin({ top: -8, bottom: -4 })
      SettingsSaveBar({ actionId: 'proxy-save', label: this.subscriptionConfigured ? this.localized($r('app.string.settings_save_changes_279')) : this.localized($r('app.string.settings_save_and_enable_280')),
        status: this.dirty() ? this.localized($r('app.string.settings_subscription_not_saved_281')) : this.localized($r('app.string.settings_enter_a_subscription_then_save_282')), actionEnabled: this.canSubmitSubscription(), busy: this.busy,
        onSave: () => { this.saveSubscription(); } })
    }.id('proxy-subscription-editor').width('100%').padding({ top: ComponentMetrics.spaceLg, bottom: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
  }
  @Builder private connectionCard() {
    Column({ space: 0 }) {
      Row({ space: ComponentMetrics.spaceMd }) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Row({ space: ComponentMetrics.spaceSm }) {
            Circle().width(7).height(7).fill(this.stateColor())
            Text(this.displayState()).fontSize(ComponentMetrics.typeHeading).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          }
          Text(this.connectionHint())
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.loaded && this.proxyEnabled }).id('proxy-enabled').width(44).height(28)
          .responseRegion({ x: -6, y: -8, width: 56, height: 44 }).selectedColor(this.accent)
          .enabled(this.canChangeEnabled()).accessibilityText(this.localized($r('app.string.settings_enable_network_status'), this.connectionHint()))
          .onChange((value: boolean) => { this.changeEnabled(value); })
      }.width('100%').constraintSize({ minHeight: 56 }).padding({ top: 4, bottom: 14 })
      if (this.loaded && this.subscriptionConfigured) {
        Divider().strokeWidth(0.5).color($r('app.color.component_border'))
        Row({ space: 4 }) {
          Text(this.localized($r('app.string.settings_current_connection_284'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          if (this.currentStatus.nodes.length > 0) {
            Select(this.nodeOptions()).id('proxy-node').constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1).selected(this.nodeIndex()).value(this.nodeName())
              .font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
              .enabled(!this.busy && this.canOperate() && !this.editingSubscription).onSelect((index: number) => {
                const node = this.currentStatus.nodes[index];
                if (node && node.name !== this.currentStatus.node) this.perform('node', node.name);
              })
          } else {
            Text(this.nodeName()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).textAlign(TextAlign.End)
          }
        }.width('100%').constraintSize({ minHeight: 50 }).padding({ top: 4 })
        Row() {
          Text(this.currentStatus.nodes.length > 0 ? this.localized($r('app.string.settings_available_connection_count'), this.currentStatus.nodes.length) : '')
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).layoutWeight(1)
          this.textAction('proxy-test', this.localized($r('app.string.settings_test_connection_286')), () => { this.perform('test'); }, () => this.canOperate() && !this.editingSubscription)
          this.iconAction('proxy-refresh-status', 'refresh', this.localized($r('app.string.settings_refresh_connection_status_287')), () => { this.refreshStatus(); })
        }.width('100%').margin({ bottom: -6 })
      }
    }.id('proxy-connection-card').width('100%').padding({ top: 12, bottom: 20 }).border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') }).alignItems(HorizontalAlign.Start)
  }
  @Builder private preferencesCard() {
    Column({ space: 0 }) {
      Row({ space: ComponentMetrics.spaceMd }) {
        WorkbenchIcon({ name: 'link', iconSize: ComponentMetrics.iconAction, color: $r('app.color.text_secondary') })
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(this.localized($r('app.string.settings_connection_configuration_288'))).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
          Text(this.source === 'url' ? this.localized($r('app.string.settings_subscription_link_saved_289')) : this.localized($r('app.string.settings_using_configuration_text_290'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.source === 'url') this.iconAction('proxy-update', 'refresh', this.localized($r('app.string.settings_update_subscription_291')), () => { this.perform('update'); }, () => this.canOperate())
        this.textAction('proxy-edit-subscription', this.localized($r('app.string.settings_change_292')), () => { this.editingSubscription = true; this.notice = ''; this.error = ''; })
      }.width('100%').constraintSize({ minHeight: 62 })
      if (this.source === 'url') this.subscriptionDownloadPicker()
      SavedSecretView({ viewId: 'proxy-saved-subscription', secret: false, label: this.source === 'url' ? this.localized($r('app.string.settings_subscription_link_273')) : this.localized($r('app.string.settings_configuration_text_274')),
        identity: JSON.stringify([this.targetKey, this.revision]), available: !this.busy && !this.externalChanged && this.targetKey === this.deviceKey(this.targetId),
        load: (): Promise<string> => this.readSavedSubscription() })
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      Row({ space: ComponentMetrics.spaceSm }) {
        Text(this.localized($r('app.string.settings_connection_policy_293'))).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
        Select([{ value: this.localized($r('app.string.settings_connect_by_rules_294')) }, { value: this.localized($r('app.string.settings_always_use_selected_connection_295')) }]).id('proxy-mode').layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
          .selected(this.mode === 'rule' ? 0 : 1).value(this.mode === 'rule' ? this.localized($r('app.string.settings_connect_by_rules_294')) : this.localized($r('app.string.settings_always_use_selected_connection_295')))
          .font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
          .enabled(!this.busy).onSelect((index: number) => { this.changeMode(index); })
      }.width('100%').constraintSize({ minHeight: 56 })
      Text(this.mode === 'rule' ? this.localized($r('app.string.settings_use_direct_or_selected_connection_according_to_rules_296')) : this.localized($r('app.string.settings_use_the_selected_connection_for_applicable_requests_local_network_297')))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_muted')).width('100%').padding({ bottom: ComponentMetrics.spaceMd })
    }.id('proxy-preferences-card').width('100%').padding({ top: 8, bottom: 8 }).alignItems(HorizontalAlign.Start)
  }
  @Builder private feedback() {
    if (this.externalChanged) {
      Column({ space: ComponentMetrics.spaceXs }) {
        Text(this.localized($r('app.string.settings_configuration_was_updated_elsewhere_your_subscription_draft_is_pr_298'))).id('proxy-external-change')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
        this.textAction('proxy-reload-latest', this.localized($r('app.string.settings_discard_draft_and_reload_299')), () => { this.reloadLatest(); })
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
    if (this.feedbackText().length > 0) {
      Row({ space: ComponentMetrics.spaceSm }) {
        if (this.busy) LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline).color(this.accent)
        Text(this.feedbackText()).id('proxy-feedback').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
          .fontColor(this.error || this.currentStatus.state === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
          .layoutWeight(1)
      }.width('100%').padding({ left: 2, right: 2 })
    }
  }
  @Builder private networkDetail() {
    Column({ space: ComponentMetrics.spaceMd }) {
      this.connectionCard()
      if (!this.loaded) {
        Column({ space: ComponentMetrics.spaceMd }) {
          if (this.busy) LoadingProgress().width(ComponentMetrics.spaceXl).height(ComponentMetrics.spaceXl).color(this.accent)
          else this.textAction('proxy-retry', this.localized($r('app.string.settings_reload_148')), () => { this.loadTarget(); })
        }.width('100%').padding({ top: 20, bottom: 12 })
      } else {
        if (this.editingSubscription) this.subscriptionEditor()
        else if (this.subscriptionConfigured) this.preferencesCard()
      }
      this.feedback()
    }.id('network-proxy-detail').width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      PageHeader({ title: this.pageTitle(), level: this.isCatalog() ? 2 : 3, pluginId: this.headerPlugin(),
        backVisible: this.rootBackVisible || !this.isCatalog(),
        backLabel: this.isCatalog() ? this.localized($r('app.string.settings_settings_184')) : this.localized($r('app.string.settings_plugins_57')), actionEnabled: !this.editorStatus().busy,
        onBack: (): void => this.back() })
      this.targetPicker()

      Scroll(this.pageScroller) {
        Column() {
          Column() { this.pluginCatalog() }.width('100%').visibility(!this.showNetwork ? Visibility.Visible : Visibility.None)
          Column() { this.networkDetail() }.width('100%').visibility(this.showNetwork ? Visibility.Visible : Visibility.None)
        }.width('100%')
          .padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
        .onDidScroll((): void => this.recordPageScroll())
        .onSizeChange((_old: SizeOptions, size: SizeOptions): void => this.pageSizeChanged(size))
    }.id('builtin-plugins-page').width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
