import { PortForwardView, forwardActive } from '../../../core/forwarding/PortForwarding';
import { forwardEndpoint } from '../model/PortForwardPanelState';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct PortForwardRow {
  @Prop view: PortForwardView;
  @Prop wide: boolean = false;
  @Prop address: string = '';
  onCopy: () => void = (): void => {};
  onOpenBrowser: () => void = (): void => {};
  onEdit: () => void = (): void => {};
  onRemove: () => void = (): void => {};
  onOperate: () => void = (): void => {};
  private status(): string {
    if (this.view.state.requiresInteraction) return '等待认证';
    if (this.view.state.phase === 'ready') return '运行中';
    if (forwardActive(this.view.state)) return '连接中';
    return this.view.state.phase === 'error' ? '连接异常' : '已停止';
  }
  @Builder private icon(name: string, label: string, id: string, action: () => void) {
    Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name, iconSize: M.iconInline }) }
      .id(id).width(M.touchSize).height(M.touchSize).padding(0).borderRadius(M.controlRadius)
      .backgroundColor(Color.Transparent).accessibilityText(label).onClick(action)
  }
  @Builder private menu() {
    Menu() {
      MenuItem({ content: '复制转发地址' }).onClick((): void => { this.onCopy(); })
      if (this.view.rule.direction === 'local') MenuItem({ content: '在浏览器中打开（HTTP）' }).enabled(this.view.state.phase === 'ready')
        .onClick((): void => { this.onOpenBrowser(); })
      MenuItem({ content: '编辑映射' }).enabled(!forwardActive(this.view.state)).onClick((): void => this.onEdit())
      MenuItem({ content: '删除映射' }).onClick((): void => this.onRemove())
    }
  }
  @Builder private actions() {
    Row() {
      if (this.wide) this.icon('copy', '复制转发地址', 'ports-copy-' + this.view.rule.id, (): void => { this.onCopy(); })
      this.icon(this.view.state.requiresInteraction ? 'key' : forwardActive(this.view.state) ? 'stop' : 'play',
        this.view.state.requiresInteraction ? '完成 SSH 认证' : forwardActive(this.view.state) ? '停止映射' : '启动映射',
        'ports-toggle-' + this.view.rule.id, (): void => this.onOperate())
      Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'more', iconSize: M.iconInline }) }
        .id('ports-menu-' + this.view.rule.id).width(M.touchSize).height(M.touchSize).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText(this.view.rule.name + '的更多操作').bindMenu(this.menu())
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
            Text(this.view.rule.direction === 'local' ? '手机 → 远程' : '远程 → 手机').fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
          }.layoutWeight(1.5).alignItems(HorizontalAlign.Start)
          Text(forwardEndpoint(this.view.rule.targetHost, this.view.rule.targetPort)).layoutWeight(1.3).fontSize(M.typeCaption)
            .fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary'))
          Text(this.status()).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width(M.touchSize + M.spaceLg)
        }
        this.actions()
      }.width('100%')
      if (!this.wide) {
        Row({ space: M.spaceSm }) {
          Text(this.view.rule.direction === 'local' ? '手机 → 远程' : '远程 → 手机').fontSize(M.typeCaption).fontColor($r('app.color.text_muted')).layoutWeight(1)
          Text(this.status()).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        }.width('100%')
        Text(this.address + ' → ' + forwardEndpoint(this.view.rule.targetHost, this.view.rule.targetPort)).fontSize(M.typeCaption)
          .fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (this.view.state.phase === 'error' || (this.view.state.phase === 'ready' && this.view.state.message !== '映射已启动'))
        Text(this.view.state.message).fontSize(M.typeCaption).fontColor($r('app.color.error_color')).width('100%')
    }.id('ports-row-' + this.view.rule.id).width('100%').padding({ left: M.spaceMd, right: M.spaceXs, top: M.spaceSm, bottom: M.spaceSm })
      .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
  }
}
