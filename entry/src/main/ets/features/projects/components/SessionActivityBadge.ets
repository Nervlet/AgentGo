import { SessionActivityState, activityLabel } from '../../../core/workspace/SessionActivity';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

/** Compact trailing status; the owning session button supplies its full accessibility description. */
@Component
export struct SessionActivityBadge {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private label(): string { this.appLanguageRevision; return activityLabel(this.state, this.unread); }
  @Prop state: SessionActivityState = 'idle';
  @Prop unread: boolean = false;
  @StorageProp('workbenchForeground') private foreground: boolean = true;

  private color(): ResourceColor {
    if (this.state === 'attention') return $r('app.color.warning_color');
    if (this.state === 'failed') return $r('app.color.error_color');
    if (this.state === 'idle' && this.unread) return $r('app.color.accent_color');
    return $r('app.color.text_secondary');
  }
  private icon(): string {
    if (this.state === 'attention' || this.state === 'failed') return 'alert';
    if (this.state === 'syncing') return 'unlink';
    if (this.state === 'paused') return 'stop';
    return 'circle';
  }
  build() {
    Column({ space: ComponentMetrics.spaceXs }) {
      if (this.state === 'running' || this.state === 'preparing') {
        LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline)
          .color(this.color()).enableLoading(this.foreground)
      } else WorkbenchIcon({ name: this.icon(), iconSize: ComponentMetrics.iconInline,
        strokeWidth: ComponentMetrics.iconStroke, color: this.color() })
      Text(this.label()).fontSize(ComponentMetrics.typeCaption).fontColor(this.color())
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
    }.constraintSize({ maxWidth: ComponentMetrics.touchSize * 2 }).flexShrink(0)
      .accessibilityLevel('no-hide-descendants')
  }
}
