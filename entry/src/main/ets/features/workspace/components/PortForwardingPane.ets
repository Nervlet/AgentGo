import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { PortForwardRuntime } from '../../../core/forwarding/PortForwardRuntime';
import { PortForwardRule, PortForwardView, forwardActive } from '../../../core/forwarding/PortForwarding';
import { PortForwardPanelState, PortForwardDraft, PortForwardDraftPatch, draftForwardRule, forwardEndpoint, forwardBrowserUrl } from '../model/PortForwardPanelState';
import { SshConnectionPane } from '../../connections/components/SshConnectionPane';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct PortForwardingPane {
  @Prop @Watch('hostChanged') host: HostProfile;
  @Prop credentials: CredentialInfo[] = [];
  @ObjectLink drafts: PortForwardPanelState;
  @Prop @Watch('back') backRequest: number = 0;
  onReturnChat: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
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
  private async save(): Promise<void> {
    const draft = this.draft(); if (!draft) return;
    if (this.portError(draft.targetPort) || this.portError(draft.listenPort, true)) { this.error = '请检查端口'; return; }
    try {
      const rule = draftForwardRule(draft);
      PortForwardRuntime.manager().save(rule); this.drafts.discard(draft.hostId); this.error = '';
      if (!draft.existing) await this.start(rule.id);
    } catch (error) { this.error = (error as Error).message; }
  }
  private async start(id: string): Promise<void> {
    const hostId = this.host.id;
    try {
      this.error = ''; await PortForwardRuntime.manager().start(id);
      if (this.host.id === hostId && PortForwardRuntime.manager().connection(id)) this.authId = id;
    } catch (error) { if (this.host.id === hostId) this.error = (error as Error).message; }
  }
  private operate(view: PortForwardView): void {
    if (view.state.requiresInteraction) this.authId = view.rule.id;
    else if (forwardActive(view.state)) PortForwardRuntime.manager().stop(view.rule.id);
    else this.start(view.rule.id);
  }
  private remove(rule: PortForwardRule): void {
    this.getUIContext().showAlertDialog({ title: '删除“' + rule.name + '”？', message: '停止此映射并删除规则，不删除远程服务或项目文件。',
      primaryButton: { value: '取消', action: (): void => {} }, secondaryButton: { value: '删除', action: (): void => {
        try { PortForwardRuntime.manager().remove(rule.id); } catch (error) { this.error = (error as Error).message; }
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
  private status(view: PortForwardView): string {
    if (view.state.requiresInteraction) return '等待认证';
    if (view.state.phase === 'ready') return '运行中';
    if (forwardActive(view.state)) return '连接中';
    return view.state.phase === 'error' ? '连接异常' : '已停止';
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
  @Builder private field(label: string, value: string, placeholder: string, change: (value: string) => void, numeric: boolean = false, validation: string = '') {
    Column({ space: M.spaceXs }) {
      Text(label).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      TextInput({ text: value, placeholder }).type(numeric ? InputType.Number : InputType.Normal).height(M.touchSize)
        .fontSize(M.typeBody).borderRadius(M.controlRadius).backgroundColor($r('app.color.component_inset'))
        .fontColor($r('app.color.text_primary')).onChange(change).accessibilityText(label)
      if (validation) Text(validation).fontSize(M.typeCaption).fontColor($r('app.color.error_color'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private editor(draft: PortForwardDraft) {
    Column({ space: M.spaceMd }) {
      Text('映射方向').fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      Select([{ value: '本地 · 手机访问远程' }, { value: '远程 · 远程访问手机' }])
        .id('ports-direction').selected(draft.direction === 'local' ? 0 : 1)
        .value(draft.direction === 'local' ? '本地 · 手机访问远程' : '远程 · 远程访问手机')
        .width('100%').height(M.touchSize).font({ size: M.typeBody }).fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
        .onSelect((index: number): void => this.change({ direction: index === 0 ? 'local' : 'remote' }))
      this.field(draft.direction === 'local' ? '远程目标端口' : '手机目标端口', draft.targetPort, '例如：3000',
        (value: string): void => this.change({ targetPort: value }), true, this.error ? this.portError(draft.targetPort) : '')
      this.field(draft.direction === 'local' ? '手机监听端口' : '远程监听端口', draft.listenPort, '留空时与目标端口相同',
        (value: string): void => this.change({ listenPort: value }), true, this.error ? this.portError(draft.listenPort, true) : '')
      Button({ type: ButtonType.Normal }) {
        Row({ space: M.spaceSm }) {
          WorkbenchIcon({ name: draft.advanced ? 'chevron-down' : 'chevron-right', iconSize: M.iconInline })
          Text('高级选项').fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        }
      }.id('ports-advanced').height(M.touchSize).padding(0).backgroundColor(Color.Transparent)
        .onClick((): void => this.change({ advanced: !draft.advanced })).accessibilityText('高级选项，' + (draft.advanced ? '已展开' : '已折叠'))
      if (draft.advanced) {
        this.field('名称（可选）', draft.name, '例如：开发服务', (value: string): void => this.change({ name: value }))
        this.field(draft.direction === 'local' ? '远程侧目标地址' : '手机侧目标地址', draft.targetHost, '127.0.0.1', (value: string): void => this.change({ targetHost: value }))
        Row({ space: M.spaceMd }) {
          Column({ space: M.spaceXs }) {
            Text('允许外部访问').fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
            Text(draft.external ? '监听 0.0.0.0，其他设备可以访问。' : '仅限监听端所在设备访问。')
              .fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: draft.external }).accessibilityText('允许外部访问映射端口')
            .onChange((value: boolean): void => this.change({ external: value }))
        }.width('100%').constraintSize({ minHeight: M.touchSize })
        if (draft.direction === 'remote' && draft.external) Text('远程对外监听需服务器允许 GatewayPorts，并开放对应防火墙端口。')
          .fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      }
      if (this.error) Text(this.error).fontSize(M.typeCaption).fontColor($r('app.color.error_color'))
      Button(draft.existing ? '保存修改' : '保存并启动', { type: ButtonType.Normal })
        .id('ports-save').height(M.touchSize).width('100%').borderRadius(M.controlRadius).fontSize(M.typeBody)
        .enabled(!this.host.removed && this.drafts.dirty(this.host.id))
        .backgroundColor(this.drafts.dirty(this.host.id) ? this.accent : $r('app.color.component_inset'))
        .fontColor(this.drafts.dirty(this.host.id) ? this.accentContent : $r('app.color.text_muted')).onClick((): void => { this.save(); })
    }.width('100%').constraintSize({ maxWidth: M.formMaxWidth }).padding(M.spaceMd).alignItems(HorizontalAlign.Start)
  }
  @Builder private menu(view: PortForwardView) {
    Menu() {
      MenuItem({ content: '复制转发地址' }).onClick((): void => { this.copy(view.rule); })
      if (view.rule.direction === 'local') MenuItem({ content: '在浏览器中打开（HTTP）' }).enabled(view.state.phase === 'ready')
        .onClick((): void => { this.openBrowser(view.rule); })
      MenuItem({ content: '编辑映射' }).enabled(!forwardActive(view.state)).onClick((): void => this.edit(view.rule))
      MenuItem({ content: '删除映射' }).onClick((): void => this.remove(view.rule))
    }
  }
  @Builder private actions(view: PortForwardView) {
    Row() {
      if (this.wide()) this.icon('copy', '复制转发地址', 'ports-copy-' + view.rule.id, (): void => { this.copy(view.rule); })
      this.icon(view.state.requiresInteraction ? 'key' : forwardActive(view.state) ? 'stop' : 'play',
        view.state.requiresInteraction ? '完成 SSH 认证' : forwardActive(view.state) ? '停止映射' : '启动映射',
        'ports-toggle-' + view.rule.id, (): void => this.operate(view))
      Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'more', iconSize: M.iconInline }) }
        .id('ports-menu-' + view.rule.id).width(M.touchSize).height(M.touchSize).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText(view.rule.name + '的更多操作').bindMenu(this.menu(view))
    }
  }
  @Builder private port(view: PortForwardView) {
    Row({ space: M.spaceSm }) {
      Circle().width(M.spaceSm).height(M.spaceSm)
        .fill(view.state.phase === 'ready' ? $r('app.color.success_color') : view.state.phase === 'error' ? $r('app.color.error_color') : $r('app.color.text_muted'))
      Column({ space: M.spaceXs }) {
        Text(view.rule.listenPort.toString()).fontSize(M.typeBody).fontFamily('monospace').fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(view.rule.name).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%')
  }
  @Builder private ruleRow(view: PortForwardView) {
    Column({ space: M.spaceXs }) {
      Row({ space: M.spaceSm }) {
        Column() { this.port(view) }.layoutWeight(1)
        if (this.wide()) {
          Column({ space: M.spaceXs }) {
            Text(this.address(view.rule)).fontSize(M.typeCaption).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_primary'))
            Text(view.rule.direction === 'local' ? '手机 → 远程' : '远程 → 手机').fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
          }.layoutWeight(1.5).alignItems(HorizontalAlign.Start)
          Text(forwardEndpoint(view.rule.targetHost, view.rule.targetPort)).layoutWeight(1.3).fontSize(M.typeCaption)
            .fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary'))
          Text(this.status(view)).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width(M.touchSize + M.spaceLg)
        }
        this.actions(view)
      }.width('100%')
      if (!this.wide()) {
        Row({ space: M.spaceSm }) {
          Text(view.rule.direction === 'local' ? '手机 → 远程' : '远程 → 手机').fontSize(M.typeCaption).fontColor($r('app.color.text_muted')).layoutWeight(1)
          Text(this.status(view)).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        }.width('100%')
        Text(this.address(view.rule) + ' → ' + forwardEndpoint(view.rule.targetHost, view.rule.targetPort)).fontSize(M.typeCaption)
          .fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (view.state.phase === 'error' || (view.state.phase === 'ready' && view.state.message !== '映射已启动'))
        Text(view.state.message).fontSize(M.typeCaption).fontColor($r('app.color.error_color')).width('100%')
    }.id('ports-row-' + view.rule.id).width('100%').padding({ left: M.spaceMd, right: M.spaceXs, top: M.spaceSm, bottom: M.spaceSm })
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
          onCancel: (): void => { PortForwardRuntime.manager().stop(this.authId); this.authId = ''; } }).layoutWeight(1)
      } else if (this.draft()) {
        Scroll() { this.editor(this.draft()!) }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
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
          ForEach(this.visibleRules(), (view: PortForwardView) => { ListItem() { this.ruleRow(view) } }, (view: PortForwardView) => view.rule.id)
        }.layoutWeight(1).width('100%').scrollBar(BarState.Auto)
        Text('映射由当前机器共享；切换会话不停止，断网或重启 App 后需手动启动。')
          .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_muted')).padding(M.spaceMd).width('100%')
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
      .onAreaChange((_old: Area, area: Area): void => { if (Number(area.width) > 0) this.paneWidth = Number(area.width); })
  }
}
