import { ComponentMetrics as M } from '../model/ComponentMetrics';

/** A compact state marker: a tone dot and a short label. Tones: positive, neutral, warning, error. */
@Component
export struct StatusChip {
  @Prop label: string = '';
  @Prop tone: string = 'neutral';

  private dotColor(): ResourceColor {
    if (this.tone === 'positive') return $r('app.color.success_color');
    if (this.tone === 'warning') return $r('app.color.warning_color');
    if (this.tone === 'error') return $r('app.color.error_color');
    return $r('app.color.text_muted');
  }

  private labelColor(): ResourceColor {
    if (this.tone === 'warning') return $r('app.color.warning_color');
    if (this.tone === 'error') return $r('app.color.error_color');
    return $r('app.color.text_secondary');
  }

  private chipBackground(): ResourceColor {
    if (this.tone === 'warning') return $r('app.color.status_warning_background');
    if (this.tone === 'error') return $r('app.color.status_error_background');
    return $r('app.color.component_chip');
  }

  build() {
    Row({ space: M.spaceXs + 2 }) {
      Circle().width(6).height(6).fill(this.dotColor()).flexShrink(0).accessibilityLevel('no')
      Text(this.label).fontSize(M.typeCaption).lineHeight(M.lineCaption - 2).fontColor(this.labelColor())
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
    }
    .constraintSize({ minHeight: M.spaceXl, maxWidth: '100%' })
    .padding({ left: M.spaceSm, right: M.spaceSm, top: 3, bottom: 3 })
    .borderRadius(M.spaceXl / 2).backgroundColor(this.chipBackground())
    .accessibilityGroup(true).accessibilityText(this.label)
  }
}
