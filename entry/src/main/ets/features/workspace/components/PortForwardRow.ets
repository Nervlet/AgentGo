import { nativeSshMessage } from '../../../core/ssh/NativeSshMessages';
import { localized } from '../../../shared/i18n/Localization';
import { PortForwardView, forwardActive } from '../../../core/forwarding/PortForwarding';
import { forwardEndpoint } from '../model/PortForwardPanelState';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { IconButton } from '../../../shared/components/IconButton';

@Component
export struct PortForwardRow {
  private connectionMessage(): string {
    this.appLanguageRevision;
    return nativeSshMessage(this.view.state.nativeMessage ?? this.view.state.message);
  }

  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop view: PortForwardView;
  @Prop wide: boolean = false;
  @Prop address: string = '';
  onCopy: () => void = (): void => {};
  onOpenBrowser: () => void = (): void => {};
  onEdit: () => void = (): void => {};
  onRemove: () => void = (): void => {};
  onOperate: () => void = (): void => {};
  private status(): string {
    if (this.view.state.requiresInteraction) return this.localized($r('app.string.workspace_awaiting_authentication'));
    if (this.view.state.phase === 'ready') return this.localized($r('app.string.workspace_running'));
    if (forwardActive(this.view.state)) return this.localized($r('app.string.workspace_connecting'));
    return this.view.state.phase === 'error' ? this.localized($r('app.string.workspace_connection_error')) : this.localized($r('app.string.workspace_stopped'));
  }
  @Builder private icon(name: string, label: string, id: string, action: () => void) {
    IconButton({ icon: name, label: label, buttonId: id, iconSize: M.iconInline, onAction: action })
  }
  @Builder private menu() {
    Menu() {
      MenuItem({ content: this.localized($r('app.string.workspace_copy_forwarding_address')) }).onClick((): void => { this.onCopy(); })
      if (this.view.rule.direction === 'local') MenuItem({ content: this.localized($r('app.string.workspace_open_in_browser_http')) }).enabled(this.view.state.phase === 'ready')
        .onClick((): void => { this.onOpenBrowser(); })
      MenuItem({ content: this.localized($r('app.string.workspace_edit_forwarding')) }).enabled(!forwardActive(this.view.state)).onClick((): void => this.onEdit())
      MenuItem({ content: this.localized($r('app.string.workspace_delete_forwarding')) }).onClick((): void => this.onRemove())
    }
  }
  @Builder private actions() {
    Row() {
      if (this.wide) this.icon('copy', this.localized($r('app.string.workspace_copy_forwarding_address')), 'ports-copy-' + this.view.rule.id, (): void => { this.onCopy(); })
      this.icon(this.view.state.requiresInteraction ? 'key' : forwardActive(this.view.state) ? 'stop' : 'play',
        this.view.state.requiresInteraction ? this.localized($r('app.string.workspace_complete_ssh_authentication')) : forwardActive(this.view.state) ? this.localized($r('app.string.workspace_stop_forwarding')) : this.localized($r('app.string.workspace_start_forwarding')),
        'ports-toggle-' + this.view.rule.id, (): void => this.onOperate())
      // Menu anchor: IconButton has no bindMenu, so this keeps the same 44 vp icon-button metrics.
      Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'more', iconSize: M.iconInline }) }
        .id('ports-menu-' + this.view.rule.id).width(M.touchSize).height(M.touchSize).padding(0).flexShrink(0)
        .borderRadius(M.controlRadius).backgroundColor(Color.Transparent)
        .accessibilityText(this.localized($r('app.string.workspace_rule_more_actions'), this.view.rule.name)).bindMenu(this.menu())
    }
  }
  @Builder private port() {
    Row({ space: M.spaceSm }) {
      Circle().width(M.spaceSm).height(M.spaceSm)
        .fill(this.view.state.phase === 'ready' ? $r('app.color.success_color') : this.view.state.phase === 'error' ? $r('app.color.error_color') : $r('app.color.text_muted'))
      Column({ space: M.spaceXs }) {
        Text(this.view.rule.listenPort.toString()).fontSize(M.typeBody).fontFamily('monospace').fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(this.view.rule.name).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%')
  }
  build() {
    Column({ space: M.spaceXs }) {
      Row({ space: M.spaceSm }) {
        Column() { this.port() }.layoutWeight(1)
        if (this.wide) {
          Column({ space: M.spaceXs }) {
            Text(this.address).fontSize(M.typeCaption).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_primary'))
            Text(this.view.rule.direction === 'local' ? this.localized($r('app.string.workspace_phone_remote')) : this.localized($r('app.string.workspace_remote_phone'))).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
          }.layoutWeight(1.5).alignItems(HorizontalAlign.Start)
          Text(forwardEndpoint(this.view.rule.targetHost, this.view.rule.targetPort)).layoutWeight(1.3).fontSize(M.typeCaption)
            .fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary'))
          Text(this.status()).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width(M.touchSize + M.spaceLg)
        }
        this.actions()
      }.width('100%')
      if (!this.wide) {
        Row({ space: M.spaceSm }) {
          Text(this.view.rule.direction === 'local' ? this.localized($r('app.string.workspace_phone_remote')) : this.localized($r('app.string.workspace_remote_phone'))).fontSize(M.typeCaption).fontColor($r('app.color.text_muted')).layoutWeight(1)
          Text(this.status()).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        }.width('100%')
        Text(this.address + ' → ' + forwardEndpoint(this.view.rule.targetHost, this.view.rule.targetPort)).fontSize(M.typeCaption)
          .fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.view.state.phase === 'error' || (this.view.state.phase === 'ready' && this.connectionMessage() !== this.localized($r('app.string.workspace_forwarding_started'))))
        Text(this.connectionMessage()).fontSize(M.typeCaption).fontColor($r('app.color.error_color')).width('100%')
    }.id('ports-row-' + this.view.rule.id).width('100%').padding({ left: M.spaceMd, right: M.spaceXs, top: M.spaceSm, bottom: M.spaceSm })
      .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
  }
}
