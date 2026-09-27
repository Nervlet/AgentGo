import { PortForwardDraft, PortForwardDraftPatch } from '../model/PortForwardPanelState';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
struct PortForwardField {
  @Prop fieldId: string = '';
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop placeholder: string = '';
  @Prop numeric: boolean = false;
  @Prop error: string = '';
  onChange: (value: string) => void = (_value: string): void => {};
  build() {
    Column({ space: M.spaceXs }) {
      Text(this.label).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      TextInput({ text: this.value, placeholder: this.placeholder }).id(this.fieldId)
        .type(this.numeric ? InputType.Number : InputType.Normal).height(M.touchSize)
        .fontSize(M.typeBody).borderRadius(M.controlRadius).backgroundColor($r('app.color.component_inset'))
        .fontColor($r('app.color.text_primary')).onChange(this.onChange).accessibilityText(this.label)
      if (this.error) Text(this.error).fontSize(M.typeCaption).fontColor($r('app.color.error_color'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

/** Reactive component props keep direction, advanced fields and validation in sync with the retained draft. */
@Component
export struct PortForwardEditor {
  @Prop draft: PortForwardDraft;
  @Prop dirty: boolean = false;
  @Prop editable: boolean = true;
  @Prop error: string = '';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  onChange: (patch: PortForwardDraftPatch) => void = (_patch: PortForwardDraftPatch): void => {};
  onSave: () => void = (): void => {};
  private portError(value: string, optional: boolean = false): string {
    if (optional && !value.trim()) return '';
    return /^\d+$/.test(value.trim()) && Number(value) >= 1 && Number(value) <= 65535 ? '' : '请输入 1–65535 之间的整数';
  }
  build() {
    Column({ space: M.spaceMd }) {
      Text('映射方向').fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      Select([{ value: '本地 · 手机访问远程' }, { value: '远程 · 远程访问手机' }])
        .id('ports-direction').selected(this.draft.direction === 'local' ? 0 : 1)
        .value(this.draft.direction === 'local' ? '本地 · 手机访问远程' : '远程 · 远程访问手机')
        .width('100%').height(M.touchSize).font({ size: M.typeBody }).fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
        .onSelect((index: number): void => this.onChange({ direction: index === 0 ? 'local' : 'remote' }))
      PortForwardField({ fieldId: 'ports-target-port', label: this.draft.direction === 'local' ? '远程目标端口' : '手机目标端口',
        value: this.draft.targetPort, placeholder: '例如：3000', numeric: true, error: this.error ? this.portError(this.draft.targetPort) : '',
        onChange: (value: string): void => this.onChange({ targetPort: value }) })
      PortForwardField({ fieldId: 'ports-listen-port', label: this.draft.direction === 'local' ? '手机监听端口' : '远程监听端口',
        value: this.draft.listenPort, placeholder: '留空时与目标端口相同', numeric: true, error: this.error ? this.portError(this.draft.listenPort, true) : '',
        onChange: (value: string): void => this.onChange({ listenPort: value }) })
      Button({ type: ButtonType.Normal }) {
        Row({ space: M.spaceSm }) {
          WorkbenchIcon({ name: this.draft.advanced ? 'chevron-down' : 'chevron-right', iconSize: M.iconInline })
          Text('高级选项').fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        }
      }.id('ports-advanced').height(M.touchSize).padding(0).backgroundColor(Color.Transparent)
        .onClick((): void => this.onChange({ advanced: !this.draft.advanced })).accessibilityText('高级选项，' + (this.draft.advanced ? '已展开' : '已折叠'))
      if (this.draft.advanced) {
        PortForwardField({ fieldId: 'ports-name', label: '名称（可选）', value: this.draft.name, placeholder: '例如：开发服务',
          onChange: (value: string): void => this.onChange({ name: value }) })
        PortForwardField({ fieldId: 'ports-target-host', label: this.draft.direction === 'local' ? '远程侧目标地址' : '手机侧目标地址',
          value: this.draft.targetHost, placeholder: '127.0.0.1', onChange: (value: string): void => this.onChange({ targetHost: value }) })
        Row({ space: M.spaceMd }) {
          Column({ space: M.spaceXs }) {
            Text('允许外部访问').fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
            Text(this.draft.external ? '监听 0.0.0.0，其他设备可以访问。' : '仅限监听端所在设备访问。')
              .fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.draft.external }).accessibilityText('允许外部访问映射端口')
            .onChange((value: boolean): void => this.onChange({ external: value }))
        }.width('100%').constraintSize({ minHeight: M.touchSize })
        if (this.draft.direction === 'remote' && this.draft.external) Text('远程对外监听需服务器允许 GatewayPorts，并开放对应防火墙端口。')
          .fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      }
      if (this.error) Text(this.error).fontSize(M.typeCaption).fontColor($r('app.color.error_color'))
      Button(this.draft.existing ? '保存修改' : '保存并启动', { type: ButtonType.Normal })
        .id('ports-save').height(M.touchSize).width('100%').borderRadius(M.controlRadius).fontSize(M.typeBody)
        .enabled(this.editable && this.dirty)
        .backgroundColor(this.dirty ? this.accent : $r('app.color.component_inset'))
        .fontColor(this.dirty ? this.accentContent : $r('app.color.text_muted')).onClick((): void => { this.onSave(); })
    }.width('100%').constraintSize({ maxWidth: M.formMaxWidth }).padding(M.spaceMd).alignItems(HorizontalAlign.Start)
  }
}
