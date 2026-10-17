import { SessionActivityState } from '../../../core/workspace/SessionActivity';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

/** Compact trailing status; the owning session button supplies its full accessibility description. */
@Component
export struct SessionActivityBadge {
  @Prop state: SessionActivityState = 'idle';
  @Prop unread: boolean = false;
  @StorageProp('workbenchForeground') private foreground: boolean = true;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.state === 'running' || this.state === 'preparing') {
        LoadingProgress().width(14).height(14).color(this.accent).enableLoading(this.foreground)
      } else if (this.state === 'attention') {
        WorkbenchIcon({ name: 'alert', iconSize: 14, strokeWidth: 1.6, color: $r('app.color.warning_color') })
      } else if (this.state === 'failed') {
        WorkbenchIcon({ name: 'alert', iconSize: 14, strokeWidth: 1.6, color: $r('app.color.error_color') })
      } else if (this.state === 'paused') {
        WorkbenchIcon({ name: 'stop', iconSize: 11, strokeWidth: 1.6, color: $r('app.color.text_secondary') })
      } else if (this.state === 'syncing') {
        WorkbenchIcon({ name: 'unlink', iconSize: 12, strokeWidth: 1.6, color: $r('app.color.text_secondary') })
      } else {
        Row().width(7).height(7).borderRadius(4)
          .backgroundColor(this.unread ? this.accent : $r('app.color.text_muted'))
      }
    }.width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline).flexShrink(0)
      .accessibilityLevel('no-hide-descendants')
  }
}
