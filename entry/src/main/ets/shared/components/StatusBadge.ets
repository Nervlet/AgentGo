@Component
export struct StatusBadge {
  @Prop label: string = '';
  @Prop tone: string = 'neutral';
  @Prop dot: boolean = true;

  private badgeForeground(): ResourceColor {
    if (this.tone === 'success') return $r('app.color.success_color');
    if (this.tone === 'warning') return $r('app.color.warning_color');
    if (this.tone === 'error') return $r('app.color.error_color');
    return $r('app.color.text_secondary');
  }

  private badgeBackground(): ResourceColor {
    if (this.tone === 'success') return $r('app.color.status_success_background');
    if (this.tone === 'warning') return $r('app.color.status_warning_background');
    if (this.tone === 'error') return $r('app.color.status_error_background');
    return $r('app.color.component_chip');
  }

  build() {
    Row({ space: 5 }) {
      if (this.dot) {
        Circle().width(5).height(5).fill(this.badgeForeground()).flexShrink(0)
      }
      Text(this.label).fontSize(12).fontColor(this.badgeForeground())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
    }
    .height(24).constraintSize({ maxWidth: '100%' })
    .padding({ left: 8, right: 8 }).borderRadius(12).backgroundColor(this.badgeBackground())
  }
}
