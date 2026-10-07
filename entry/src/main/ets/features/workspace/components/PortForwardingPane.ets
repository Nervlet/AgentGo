import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { PortForwardRuntime } from '../../../core/forwarding/PortForwardRuntime';
import { ApplicationWorkspace } from '../../../core/application/ApplicationWorkspace';
import { PortForwardRule, PortForwardView, forwardActive } from '../../../core/forwarding/PortForwarding';
import { PortForwardPanelState, PortForwardDraft, PortForwardDraftPatch, draftForwardRule, forwardEndpoint, forwardBrowserUrl } from '../model/PortForwardPanelState';
import { SshConnectionPane } from '../../connections/components/SshConnectionPane';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { PortForwardEditor } from './PortForwardEditor';
import { PortForwardRow } from './PortForwardRow';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct PortForwardingPane {
  @Prop @Watch('hostChanged') host: HostProfile;
  @Prop credentials: CredentialInfo[] = [];
  @ObjectLink drafts: PortForwardPanelState;
  actions?: ApplicationWorkspace;
  @Prop @Watch('back') backRequest: number = 0;
  onReturnChat: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @State private views: PortForwardView[] = [];
  @State private paneWidth: number = 320;
  @State private error: string = '';
  @State private authId: string = '';
  private lastHostId: string = '';
  private unsubscribe?: () => void;
  aboutToAppear(): void {
    this.lastHostId = this.host.id;
    this.refresh(); this.unsubscribe = PortForwardRuntime.manager().subscribe((): void => this.refresh());
  }
  aboutToDisappear(): void { this.unsubscribe?.(); }
  private hostChanged(): void {
    if (this.lastHostId !== this.host.id) { this.error = ''; this.authId = ''; this.lastHostId = this.host.id; }
  }
  private refresh(): void {
    this.views = PortForwardRuntime.manager().list();
    if (this.authId && (!this.authView() || ['ready', 'error', 'closed', 'idle'].includes(this.authView()!.state.phase))) this.authId = '';
  }
  private visibleRules(): PortForwardView[] { return this.views.filter((view: PortForwardView) => view.rule.hostId === this.host.id); }
  private draft(): PortForwardDraft | undefined { return this.drafts.get(this.host.id); }
  private authView(): PortForwardView | undefined { return this.visibleRules().find((view: PortForwardView) => view.rule.id === this.authId); }
  private wide(): boolean { return this.paneWidth >= M.formMaxWidth; }
  private back(): void {
    if (this.draft()) this.cancelEdit();
    else if (this.authId) this.authId = '';
    else this.onReturnChat();
  }
  private change(patch: PortForwardDraftPatch): void { this.drafts.update(this.host.id, patch); this.error = ''; }
  private edit(rule?: PortForwardRule): void { this.error = ''; this.drafts.begin(this.host.id, rule?.id ?? util.generateRandomUUID(), rule); }
  private cancelEdit(): void {
    const hostId = this.host.id;
    if (!this.drafts.dirty(hostId)) { this.drafts.discard(hostId); return; }
    this.getUIContext().showAlertDialog({ title: '放弃未保存的映射？', message: '已保存的规则和正在运行的映射不受影响。',
      primaryButton: { value: '继续编辑', action: (): void => {} },
      secondaryButton: { value: '放弃修改', action: (): void => { this.drafts.discard(hostId); this.error = ''; } } });
  }
  private portError(value: string, optional: boolean = false): string {
    if (optional && !value.trim()) return '';
    return /^\d+$/.test(value.trim()) && Number(value) >= 1 && Number(value) <= 65535 ? '' : '请输入 1–65535 之间的整数';
  }
  private operations(): ApplicationWorkspace {
    if (!this.actions) throw new Error('工作区操作尚未就绪');
    return this.actions;
  }
  private async save(): Promise<void> {
    const draft = this.draft(); if (!draft) return;
    if (this.portError(draft.targetPort) || this.portError(draft.listenPort, true)) { this.error = '请检查端口'; return; }
    try {
      const rule = draftForwardRule(draft);
      await this.operations().saveForward(rule, draft.expectedRevision); this.drafts.discard(draft.hostId); this.error = '';
      if (!draft.existing) await this.start(rule.id);
    } catch (error) { this.error = (error as Error).message; }
  }
  private async start(id: string): Promise<void> {
    const hostId = this.host.id;
    try {
      this.error = ''; await this.operations().startForward(id);
      if (this.host.id === hostId && PortForwardRuntime.manager().connection(id)) this.authId = id;
    } catch (error) { if (this.host.id === hostId) this.error = (error as Error).message; }
  }
  private operate(view: PortForwardView): void {
    if (view.state.requiresInteraction) this.authId = view.rule.id;
    else if (forwardActive(view.state)) {
      try { this.operations().stopForward(view.rule.id); } catch (error) { this.error = (error as Error).message; }
    }
    else this.start(view.rule.id);
  }
  private remove(rule: PortForwardRule): void {
    this.getUIContext().showAlertDialog({ title: '删除“' + rule.name + '”？', message: '停止此映射并删除规则，不删除远程服务或项目文件。',
      primaryButton: { value: '取消', action: (): void => {} }, secondaryButton: { value: '删除', action: (): void => {
        try { this.operations().removeForward(rule.id, JSON.stringify(rule)); } catch (error) { this.error = (error as Error).message; }
      } } });
  }
  private address(rule: PortForwardRule): string {
    return forwardEndpoint(rule.direction === 'local' ? '127.0.0.1' : rule.bindAddress === '0.0.0.0' ? this.host.hostname : rule.bindAddress, rule.listenPort);
  }
  private async copy(rule: PortForwardRule): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.address(rule)));
      this.getUIContext().getPromptAction().showToast({ message: '转发地址已复制' });
    } catch (_) { this.error = '复制失败，请重试'; }
  }
  private async openBrowser(rule: PortForwardRule): Promise<void> {
    const url = forwardBrowserUrl(rule); if (!url) return;
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(url); }
    catch (_) { this.error = '无法打开浏览器，可复制地址后手动打开'; }
  }
  @Builder private icon(name: string, label: string, id: string, action: () => void) {
    Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name, iconSize: M.iconInline }) }
      .id(id).width(M.touchSize).height(M.touchSize).padding(0).borderRadius(M.controlRadius)
      .backgroundColor(Color.Transparent).accessibilityText(label).onClick(action)
  }
  @Builder private panelToolbar() {
    Row({ space: M.spaceXs }) {
      if (this.draft()) this.icon('chevron-left', '返回端口列表', 'ports-editor-back', (): void => this.cancelEdit())
      else if (this.authId) this.icon('chevron-left', '返回端口列表', 'ports-auth-back', (): void => { this.authId = ''; })
      else WorkbenchIcon({ name: 'server', iconSize: M.iconInline, color: $r('app.color.text_secondary') })
      Column({ space: M.spaceXs }) {
        Text(this.host.name).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.draft()) Text(this.draft()!.existing ? '编辑映射' : '转发端口').fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (!this.draft() && !this.authId) {
        Text(this.visibleRules().length.toString()).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'plus', iconSize: M.iconAction }) }
          .id('ports-add').width(M.touchSize).height(M.touchSize).padding(0).borderRadius(M.controlRadius)
          .backgroundColor(Color.Transparent).accessibilityText('转发端口').enabled(!this.host.removed).onClick((): void => this.edit())
      }
    }.width('100%').constraintSize({ minHeight: M.touchSize }).padding({ left: M.spaceMd, right: M.spaceXs })
      .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
  }
  @Builder private tableHeader() {
    Row({ space: M.spaceSm }) {
      Text('端口 / 名称').layoutWeight(1).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Text('转发地址').layoutWeight(1.5).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Text('目标').layoutWeight(1.3).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Text('状态').width(M.touchSize + M.spaceLg).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Text('操作').width(M.touchSize * 3).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
    }.width('100%').padding({ left: M.spaceMd, right: M.spaceXs, top: M.spaceSm, bottom: M.spaceSm })
      .backgroundColor($r('app.color.component_inset'))
  }
  build() {
    Column() {
      this.panelToolbar()
      if (this.authView()?.state.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.authView()!.state, credentials: this.credentials, allowCredentialManagement: false,
          selectedCredentialId: this.authView()!.state.credentialId ?? '', credentialBusy: this.authView()!.state.credentialBusy ?? false,
          authActionLabel: '认证并启动映射', onTrust: (): void => { PortForwardRuntime.manager().connection(this.authId)?.trust(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string): void => { PortForwardRuntime.manager().connection(this.authId)?.authenticate(kind, secret, passphrase); },
          onSelectCredential: (credential: CredentialInfo): void => { PortForwardRuntime.manager().connection(this.authId)?.selectCredential(credential.id, credential.kind); },
          onUseSaved: (): void => { PortForwardRuntime.manager().connection(this.authId)?.useSaved(true); },
          onCancel: (): void => { try { this.operations().stopForward(this.authId); this.authId = ''; }
            catch (error) { this.error = (error as Error).message; } } }).layoutWeight(1)
      } else if (this.draft()) {
        Scroll() {
          PortForwardEditor({ draft: this.draft()!, dirty: this.drafts.dirty(this.host.id), editable: !this.host.removed, error: this.error,
            onChange: (patch: PortForwardDraftPatch): void => this.change(patch), onSave: (): void => { this.save(); } })
        }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
      } else {
        if (this.error || PortForwardRuntime.manager().loadError) Text(this.error || PortForwardRuntime.manager().loadError)
          .fontSize(M.typeCaption).fontColor($r('app.color.error_color')).padding(M.spaceMd).width('100%')
        if (this.wide() && this.visibleRules().length) this.tableHeader()
        List() {
          if (!this.visibleRules().length) ListItem() {
            Column({ space: M.spaceSm }) {
              Text(this.host.removed ? 'SSH 机器已移除' : '还没有转发的端口').fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
              Text('点击右上角 +，将远程服务转发到手机，或反向转发手机侧服务。')
                .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
            }.width('100%').padding(M.spaceXl).alignItems(HorizontalAlign.Start)
          }
          // Each view is an immutable snapshot; replace only rows whose rule or connection state changed.
          ForEach(this.visibleRules(), (view: PortForwardView) => { ListItem() { PortForwardRow({ view, wide: this.wide(), address: this.address(view.rule),
            onCopy: (): void => { this.copy(view.rule); }, onOpenBrowser: (): void => { this.openBrowser(view.rule); },
            onEdit: (): void => this.edit(view.rule), onRemove: (): void => this.remove(view.rule),
            onOperate: (): void => this.operate(view) }) } }, (view: PortForwardView) => JSON.stringify(view))
        }.layoutWeight(1).width('100%').scrollBar(BarState.Auto)
        Text('映射由当前机器共享；切换会话不停止，断网或重启 App 后需手动启动。')
          .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_muted')).padding(M.spaceMd).width('100%')
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
      .onAreaChange((_old: Area, area: Area): void => { if (Number(area.width) > 0) this.paneWidth = Number(area.width); })
  }
}
