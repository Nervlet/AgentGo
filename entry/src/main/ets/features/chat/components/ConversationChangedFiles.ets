import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ProcessFileChange } from '../model/ConversationPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { displayPath } from '../../workspace/model/WorkspaceModels';

/** File disclosure is independent from the execution log; rows use the conversation's virtual list. */
@Component
export struct ConversationChangedFiles {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop count: number = 0;
  @Prop expanded: boolean = false;
  onToggle: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 9 }) {
        Stack() { WorkbenchIcon({ name: 'diff', iconSize: 15, color: $r('app.color.text_secondary') }) }
          .width(24).height(24).borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.component_inset'))
        Text(this.localized($r('app.string.chat_changed_file_count'), this.count)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        WorkbenchIcon({ name: this.expanded ? 'chevron-down' : 'chevron-right', iconSize: 14, color: $r('app.color.text_muted') })
      }.width('100%').padding({ left: 10, right: 10 })
    }.id('conversation-changed-files-toggle').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding(0).backgroundColor($r('app.color.component_surface')).borderRadius(ComponentMetrics.controlRadius)
      .border({ width: 0.5, color: $r('app.color.component_border') })
      .accessibilityText(this.localized($r('app.string.chat_toggle_files'), this.expanded ? this.localized($r('app.string.chat_collapse')) : this.localized($r('app.string.chat_expand_all')), this.count)).onClick(this.onToggle)
  }
}

@Component
export struct ConversationChangedFile {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop file: ProcessFileChange;
  onOpen: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        Text(this.file.status).fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').width(16).fontColor($r('app.color.text_muted'))
        Text(displayPath(this.file.path)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary')).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).ellipsisMode(EllipsisMode.CENTER).layoutWeight(1)
        if (this.file.binary) Text($r('app.string.chat_binary')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        else {
          Text('+' + this.file.added).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.syntax_string'))
          Text('−' + this.file.removed).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.error_color'))
        }
      }.width('100%').padding({ left: 12, right: 10, top: 6, bottom: 6 })
    }.id('process-changed-file-' + this.file.path).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding(0).backgroundColor($r('app.color.component_surface')).borderRadius(ComponentMetrics.surfaceRadius)
      .accessibilityText(this.localized($r('app.string.chat_file_diff_path'), this.file.path)).onClick(this.onOpen)
  }
}
