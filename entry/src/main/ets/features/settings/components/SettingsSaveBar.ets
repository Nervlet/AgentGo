@Component
export struct SettingsSaveBar {
  @Prop actionId: string = '';
  @Prop label: string = '保存修改';
  @Prop status: string = '';
  @Prop actionEnabled: boolean = true;
  @Prop busy: boolean = false;
  onSave: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  build() {
    Row({ space: 12 }) {
      Text(this.status).fontSize(11).lineHeight(17).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Button(this.busy ? '保存中…' : this.label, { type: ButtonType.Normal }).id(this.actionId)
        .height(44).padding({ left: 18, right: 18 }).borderRadius(10).fontSize(13).fontWeight(FontWeight.Medium)
        .backgroundColor(this.accent).fontColor(this.accentContent).enabled(this.actionEnabled && !this.busy).onClick(this.onSave)
    }.width('100%').padding({ top: 12, bottom: 4 })
      .border({ width: { top: 1 }, color: $r('app.color.divider_color') })
  }
}
