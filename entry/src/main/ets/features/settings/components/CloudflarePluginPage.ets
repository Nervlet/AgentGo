import { ApplicationIntegrations } from '../../../core/application/ApplicationIntegrations';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CloudflareRuntime } from '../../../core/cloudflare/CloudflareRuntime';
import { CloudflarePublicConfig, CloudflarePatch } from '../../../core/cloudflare/CloudflareModels';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormField } from '../../../shared/components/FormField';
import { FormAction } from '../../../shared/components/FormAction';
import { StatusBadge } from '../../../shared/components/StatusBadge';

class CloudflareDraft {
  hostname: string = '';
  enabled: boolean = false;
  clientId: string = '';
  clientSecret: string = '';
  snapshot?: CloudflarePublicConfig;
  external: boolean = false;
}
/** Keeps per-host drafts in one component; folding changes only the layout. */
@Component
export struct CloudflarePluginPage {
  @Prop @Watch('hostsChanged') hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 680;
  onEditorState: (state: EditorStatus) => void = (_state: EditorStatus): void => {};
  @State private target: string = '';
  @State @Watch('report') private hostname: string = '';
  @State @Watch('report') private tunnelEnabled: boolean = false;
  @State @Watch('report') private clientId: string = '';
  @State @Watch('report') private clientSecret: string = '';
  @State @Watch('report') private busy: boolean = false;
  @State private snapshot: CloudflarePublicConfig | undefined = undefined;
  @State private external: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private deleteConfirm: boolean = false;
  private drafts: Map<string, CloudflareDraft> = new Map<string, CloudflareDraft>();
  private latest: Map<string, CloudflarePublicConfig> = new Map<string, CloudflarePublicConfig>();
  private request: number = 0;
  private active: boolean = false;
  private unsubscribe?: () => void;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';

  aboutToAppear(): void {
    this.active = true;
    this.unsubscribe = CloudflareRuntime.service().subscribe((target: string, value: CloudflarePublicConfig): void => this.observe(target, value));
    this.hostsChanged();
  }
  aboutToDisappear(): void {
    this.active = false; this.request++; this.unsubscribe?.(); this.drafts.clear();
    this.clientId = ''; this.clientSecret = ''; this.onEditorState({ dirty: false, busy: false });
  }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile): boolean => !host.removed); }
  private hostsChanged(): void {
    if (!this.target && this.availableHosts().length) this.select(this.availableHosts()[0].id);
    if (this.target && !this.availableHosts().some((host: HostProfile): boolean => host.id === this.target))
      this.error = '当前 SSH 连接已移除，草稿保留；请选择其他连接';
  }
  private currentDraft(): CloudflareDraft {
    return { hostname: this.hostname, enabled: this.tunnelEnabled, clientId: this.clientId, clientSecret: this.clientSecret,
      snapshot: this.snapshot, external: this.external };
  }
  private draftDirty(value: CloudflareDraft): boolean {
    return !!value.clientId || !!value.clientSecret || value.hostname !== (value.snapshot?.hostname ?? '') || value.enabled !== (value.snapshot?.enabled ?? false);
  }
  private dirty(): boolean { return this.draftDirty(this.currentDraft()); }
  private report(): void {
    if (!this.active) return;
    let dirty = this.dirty();
    this.drafts.forEach((value: CloudflareDraft, id: string): void => { if (id !== this.target && this.draftDirty(value)) dirty = true; });
    this.onEditorState({ dirty, busy: this.busy });
  }
  private apply(value: CloudflarePublicConfig): void {
    const newer = this.latest.get(this.target);
    if (newer && newer.revision > value.revision) value = newer;
    this.latest.set(this.target, value);
    this.snapshot = value; this.hostname = value.hostname; this.tunnelEnabled = value.enabled;
    this.clientId = ''; this.clientSecret = ''; this.external = false; this.drafts.delete(this.target); this.report();
  }
  private observe(target: string, value: CloudflarePublicConfig): void {
    if (!this.active || value.revision <= (this.latest.get(target)?.revision ?? -1)) return;
    this.latest.set(target, value);
    if (target === this.target) {
      if (value.revision <= (this.snapshot?.revision ?? -1)) return;
      if (this.dirty() || this.busy) this.external = true; else this.apply(value);
    } else {
      const draft = this.drafts.get(target);
      if (draft && value.revision > (draft.snapshot?.revision ?? -1)) {
        if (this.draftDirty(draft)) draft.external = true; else this.drafts.delete(target);
      }
    }
  }
  private async select(target: string): Promise<void> {
    if (this.busy || target === this.target) return;
    if (this.target) this.drafts.set(this.target, this.currentDraft());
    this.target = target; this.error = ''; this.notice = ''; this.deleteConfirm = false;
    const draft = this.drafts.get(target);
    if (draft) {
      this.snapshot = draft.snapshot; this.hostname = draft.hostname; this.tunnelEnabled = draft.enabled;
      this.clientId = draft.clientId; this.clientSecret = draft.clientSecret; this.external = draft.external; this.report(); return;
    }
    this.snapshot = undefined; this.hostname = ''; this.tunnelEnabled = false; this.clientId = ''; this.clientSecret = ''; this.external = false;
    await this.load();
  }
  private async load(): Promise<void> {
    if (!this.target || this.busy) return;
    const target = this.target, request = ++this.request; this.busy = true; this.error = ''; this.report();
    try {
      const value = await CloudflareRuntime.service().get(target);
      if (this.active && request === this.request && this.target === target) this.apply(value);
    } catch (_) { if (this.active && request === this.request) this.error = '配置读取失败，未覆盖原文件；请检查凭据存储后重试'; }
    finally { if (this.active && request === this.request) { this.busy = false; this.report(); } }
  }
  private currentExists(): boolean { return this.availableHosts().some((host: HostProfile): boolean => host.id === this.target); }
  private canSave(): boolean { return !!this.snapshot && this.currentExists() && this.dirty() && !this.busy && !this.external; }
  private async save(): Promise<void> {
    if (!this.canSave() || !this.snapshot) return;
    const patch: CloudflarePatch = { hostname: this.hostname, enabled: this.tunnelEnabled };
    if (this.clientId || this.clientSecret) { patch.clientId = this.clientId; patch.clientSecret = this.clientSecret; }
    await this.mutate(patch);
  }
  private async mutate(patch: CloudflarePatch): Promise<void> {
    if (!this.snapshot || this.busy) return;
    const target = this.target, revision = this.snapshot.revision, request = ++this.request;
    this.busy = true; this.error = ''; this.notice = ''; this.report();
    try {
      const value = await ApplicationIntegrations.saveCloudflare(target, patch, revision.toString());
      if (this.active && request === this.request) { this.apply(value); this.notice = '已保存，仅影响新 SSH 连接；现有会话保持不变。'; this.deleteConfirm = false; }
    } catch (error) { if (this.active && request === this.request) this.error = (error as Error).message || '保存失败，草稿已保留'; }
    finally { if (this.active && request === this.request) { this.busy = false; this.report(); } }
  }
  private async test(): Promise<void> {
    if (!this.snapshot?.hasServiceToken || this.dirty() || this.busy || this.external || !this.currentExists()) return;
    const request = ++this.request; this.busy = true; this.error = ''; this.notice = ''; this.report();
    try {
      const message = await CloudflareRuntime.test(this.target, this.snapshot.revision);
      if (this.active && request === this.request) this.notice = message;
    } catch (error) { if (this.active && request === this.request) this.error = (error as Error).message || '连接测试失败'; }
    finally { if (this.active && request === this.request) { this.busy = false; this.report(); } }
  }
  private selectedIndex(): number { return this.availableHosts().findIndex((host: HostProfile): boolean => host.id === this.target); }
  private options(): SelectOption[] { return this.availableHosts().map((host: HostProfile): SelectOption => ({ value: host.name })); }
  @Builder private targetList() {
    Column({ space: ComponentMetrics.spaceSm }) {
      ForEach(this.availableHosts(), (host: HostProfile) => {
        Button(host.name, { type: ButtonType.Normal }).id('cloudflare-host-' + host.id).width('100%')
          .constraintSize({ minHeight: ComponentMetrics.touchSize }).fontSize(ComponentMetrics.typeBody)
          .fontColor(host.id === this.target ? this.accent : $r('app.color.text_primary'))
          .backgroundColor(host.id === this.target ? $r('app.color.component_inset') : Color.Transparent)
          .borderRadius(ComponentMetrics.controlRadius).enabled(!this.busy).onClick(() => { this.select(host.id); })
      }, (host: HostProfile): string => host.id)
    }.width(190).alignItems(HorizontalAlign.Start)
  }
  @Builder private form() {
    Column({ space: ComponentMetrics.spaceLg }) {
      Text('目标 SSH 连接').fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary')).width('100%')
      if (this.viewportWidth < 680) {
        Select(this.options()).selected(this.selectedIndex()).width('100%').enabled(!this.busy)
          .onSelect((index: number): void => { const host = this.availableHosts()[index]; if (host) this.select(host.id); })
      } else Text(this.availableHosts().find((host: HostProfile): boolean => host.id === this.target)?.name ?? '连接已移除')
        .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: ComponentMetrics.spaceMd }) {
        Text('新连接使用 Cloudflare Tunnel').layoutWeight(1).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
        Toggle({ type: ToggleType.Switch, isOn: this.tunnelEnabled }).id('cloudflare-enabled').selectedColor(this.accent)
          .responseRegion({ x: -6, y: -8, width: 56, height: 44 }).enabled(!!this.snapshot && !this.busy)
          .accessibilityText('此 SSH 连接启用 Cloudflare Tunnel，保存后生效').onChange((value: boolean): void => { this.tunnelEnabled = value; })
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      StatusBadge({ label: this.snapshot?.enabled ? '已配置 Tunnel' : '直接连接', tone: 'neutral' })
      FormField({ fieldId: 'cloudflare-hostname', identity: this.target, label: 'Tunnel 域名', value: this.hostname,
        placeholder: 'ssh.example.com', helper: '只连接此域名的 WSS 443，不跟随登录跳转；不是 Cloudflare Tunnel ID。', limit: 253,
        editable: !!this.snapshot && !this.busy, onChange: (value: string): void => { this.hostname = value; } })
      FormField({ fieldId: 'cloudflare-client-id', identity: this.target, label: 'Access Client ID', value: this.clientId, secret: true,
        placeholder: this.snapshot?.hasServiceToken ? '已加密保存；留空保持不变' : '粘贴 Service Token Client ID', limit: 512,
        editable: !!this.snapshot && !this.busy, onChange: (value: string): void => { this.clientId = value; } })
      FormField({ fieldId: 'cloudflare-client-secret', identity: this.target, label: 'Access Client Secret', value: this.clientSecret, secret: true,
        placeholder: this.snapshot?.hasServiceToken ? '已加密保存；留空保持不变' : '粘贴 Service Token Secret', limit: 4096,
        helper: '两项必须成对更新。只在本机加密保存，不进入聊天；更换域名必须重新填写。',
        editable: !!this.snapshot && !this.busy, onChange: (value: string): void => { this.clientSecret = value; } })
      Text('需要 HarmonyOS API 18+。远端需预先运行 cloudflared；Access 应配置允许此 Token 的 Service Auth 策略。实际源站地址和端口由 Tunnel 路由决定，App 中的 SSH 地址用于直连及主机身份；SSH 用户名、密钥和指纹验证仍保留。')
        .width('100%').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      if (this.external) Text('配置已被其他操作修改，草稿保留。请先记录需保留的改动，再重新读取并合并。')
        .width('100%').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.warning_color'))
      if (this.error) Text(this.error).width('100%').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.error_color'))
      if (this.notice) Text(this.notice).width('100%').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      Flex({ wrap: FlexWrap.Wrap }) {
        FormAction({ actionId: 'cloudflare-save', label: '保存', primary: true, available: this.canSave(), busy: this.busy, onAction: (): void => { this.save(); } })
        FormAction({ actionId: 'cloudflare-test', label: '测试已保存通路', available: !!this.snapshot?.hasServiceToken && !this.dirty() && !this.external && !this.busy && this.currentExists(), onAction: (): void => { this.test(); } })
        FormAction({ actionId: 'cloudflare-reload', label: this.dirty() ? '放弃此连接草稿并重读' : '重新读取', quiet: true, available: !this.busy, onAction: (): void => { this.load(); } })
      }.width('100%')
      if (this.snapshot?.hasServiceToken) {
        FormAction({ actionId: 'cloudflare-clear', label: '清除 Token 并停用', quiet: true, destructive: true,
          available: !this.busy && !this.dirty() && !this.external, onAction: (): void => { this.deleteConfirm = true; } })
      }
      if (this.deleteConfirm) {
        Text('将删除本机保存的 Service Token，新连接改为直连；不撤销 Cloudflare 端授权，不中断现有会话。确认清除？')
          .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        Row({ space: ComponentMetrics.spaceMd }) {
          FormAction({ label: '取消', available: !this.busy, onAction: (): void => { this.deleteConfirm = false; } })
          FormAction({ label: '确认清除', destructive: true, available: !this.busy, onAction: (): void => { this.mutate({ enabled: false, clearToken: true }); } })
        }
      }
    }.width('100%').constraintSize({ maxWidth: 760 }).alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      if (!this.availableHosts().length && !this.target) {
        Text('请先在设置中保存一个 SSH 连接，再为它配置 Cloudflare Tunnel。')
          .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary')).width('100%')
      } else Row({ space: ComponentMetrics.spaceLg }) {
        if (this.viewportWidth >= 680) this.targetList()
        Column() { this.form() }.layoutWeight(1)
      }.width('100%').alignItems(VerticalAlign.Top)
    }.id('cloudflare-plugin-editor').width('100%').alignItems(HorizontalAlign.Start)
  }
}
