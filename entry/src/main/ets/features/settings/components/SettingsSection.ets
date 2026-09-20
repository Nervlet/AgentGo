@Component
export struct SettingsSection {
  @Prop title: string = '';
  @Prop description: string = '';
  @BuilderParam body: () => void;
  build() {
    Column({ space: 14 }) {
      if (this.title) {
        Column({ space: 4 }) {
          Text(this.title).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          if (this.description) Text(this.description).fontSize(11).lineHeight(17).fontColor($r('app.color.text_secondary'))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      this.body()
    }.width('100%').padding(16).borderRadius(14)
      .border({ width: 1, color: $r('app.color.divider_color') }).backgroundColor($r('app.color.panel_background'))
      .alignItems(HorizontalAlign.Start)
  }
}
