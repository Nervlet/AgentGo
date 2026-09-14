/** Extends only paint into system insets. Controls keep their normal safe-area layout. */
@Component
export struct SafeAreaPaint {
  @Prop coverTop: boolean = false;
  @Prop paintColor: ResourceColor = $r('app.color.panel_background');

  build() {
    Column().width('100%').height('100%').backgroundColor(this.paintColor)
      .expandSafeArea([SafeAreaType.SYSTEM], this.coverTop ? [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM] : [SafeAreaEdge.BOTTOM])
      .hitTestBehavior(HitTestMode.None)
  }
}
