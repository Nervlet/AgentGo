import { WorkbenchFailureKind } from '../../../core/storage/WorkbenchStore';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { localized } from '../../../shared/i18n/Localization';
import { localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';

@Component
export struct WorkbenchLoadFailure {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop kind: WorkbenchFailureKind = 'other';
  @Prop reason: string = '';
  @State private expanded: boolean = false;
  onRetry: () => void = () => {};

  private label(resource: Resource): string {
    this.appLanguageRevision;
    return localized(resource);
  }

  private detail(): string {
    if (this.kind === 'version') return this.label($r('app.string.app_workbench_version_hint'));
    if (this.kind === 'read') return this.label($r('app.string.app_workbench_reopen_hint'));
    return this.reason;
  }

  build() {
    Scroll() {
      Column({ space: M.spaceMd }) {
        Stack() {
          WorkbenchIcon({ name: 'database', iconSize: M.spaceXl, color: $r('app.color.warning_color') })
        }.width(M.rowMinHeight).height(M.rowMinHeight).borderRadius(M.surfaceRadius)
          .backgroundColor($r('app.color.status_warning_background'))
        Text(this.kind === 'version' ? $r('app.string.app_workbench_version_title') : $r('app.string.app_workbench_unavailable'))
          .fontWeight(FontWeight.Medium).fontSize(M.typeHeading).lineHeight(M.lineHeading)
          .textAlign(TextAlign.Center).fontColor($r('app.color.text_primary'))
        Text($r('app.string.app_workbench_records_safe')).fontSize(M.typeBody).lineHeight(M.lineBody)
          .textAlign(TextAlign.Center).fontColor($r('app.color.text_secondary'))
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center, justifyContent: FlexAlign.Center }) {
          FormAction({ actionId: 'workbench-retry', label: this.label($r('app.string.app_reload_128')), icon: 'refresh',
            accessibilityLabel: this.label($r('app.string.app_retry_loading_129')), compact: true, emphasized: true, onAction: this.onRetry })
          FormAction({ actionId: 'workbench-details', quiet: true, compact: true,
            label: this.label(this.expanded ? $r('app.string.chat_collapse_details') : $r('app.string.chat_view_error_details')),
            icon: this.expanded ? 'chevron-up' : 'chevron-down', onAction: () => { this.expanded = !this.expanded; } })
        }.width('100%')
        if (this.expanded) {
          Text(this.detail()).width('100%').fontSize(M.typeCaption).lineHeight(M.lineCaption).textAlign(TextAlign.Center)
            .fontColor($r('app.color.text_secondary')).wordBreak(WordBreak.BREAK_ALL)
            .copyOption(CopyOptions.LocalDevice).attributeModifier(localSelectionCopy)
        }
      }.width('100%').constraintSize({ maxWidth: M.formMaxWidth }).padding(M.spaceXl)
    }.id('workbench-load-failure').width('100%').height('100%').align(Alignment.Center)
  }
}
