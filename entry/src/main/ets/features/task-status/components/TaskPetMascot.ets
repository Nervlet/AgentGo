@Component
export struct TaskPetMascot {
  @Prop @Watch('animateState') state: string = 'idle';
  @Prop mascotSize: number = 64;
  @State private lifted: boolean = false;
  aboutToAppear(): void { this.animateState(); }
  private animateState(): void {
    const moving = this.state === 'thinking' || this.state === 'tool' || this.state === 'running' || this.state === 'preparing';
    this.getUIContext().animateTo({ duration: moving ? 1200 : 200, curve: Curve.EaseInOut,
      iterations: moving ? -1 : 1, playMode: PlayMode.Alternate }, (): void => { this.lifted = moving; });
  }
  build() {
    Image($r('app.media.agentgo_brand')).width(this.mascotSize).height(this.mascotSize).objectFit(ImageFit.Contain)
      .borderRadius(this.mascotSize * 0.24).clip(true).draggable(false).accessibilityLevel('no')
      .translate({ y: this.lifted ? -4 : 0 })
      .scale({ x: this.lifted ? 1.035 : 1, y: this.lifted ? 1.035 : 1 })
      .rotate({ angle: this.state === 'tool' && this.lifted ? -5 : 0 })
      .opacity(this.state === 'syncing' ? 0.65 : 1)
  }
}
