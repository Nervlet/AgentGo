/** Shared discard confirmation; the owning route decides whether navigation may proceed. */
@Component
export struct NavigationGuardBar {
  @Prop visible: boolean = false;
  onContinue: () => void = (): void => {};
  onDiscard: () => void = (): void => {};
  build() {
    if (this.visible) {
      Column({ space: 4 }) {
        Text('还有未保存的修改，是否放弃后离开？').fontSize(13).fontColor($r('app.color.text_primary'))
        Column({ space: 4 }) {
          Button('继续编辑', { type: ButtonType.Normal }).height(44).width('100%').fontSize(13).onClick(() => this.onContinue())
          Button('放弃修改', { type: ButtonType.Normal }).height(44).width('100%').fontSize(13).onClick(() => this.onDiscard())
        }.width('100%')
      }.width('100%').padding(12).backgroundColor($r('app.color.raised_background'))
    }
  }
}
