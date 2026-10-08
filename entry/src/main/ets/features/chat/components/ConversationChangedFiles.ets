import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ProcessFileChange } from '../model/ConversationPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { displayPath } from '../../workspace/model/WorkspaceModels';

/** File disclosure is independent from the execution log; rows use the conversation's virtual list. */
@Component
export struct ConversationChangedFiles {
  @Prop count: number = 0;
  @Prop expanded: boolean = false;
  onToggle: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'diff', iconSize: 16, color: $r('app.color.text_secondary') })
        Text('修改了 ' + this.count + ' 个文件').fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        WorkbenchIcon({ name: this.expanded ? 'chevron-down' : 'chevron-right', iconSize: 14 })
      }.width('100%').padding({ left: 10, right: 10 })
    }.id('conversation-changed-files-toggle').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding(0).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.surfaceRadius)
      .accessibilityText((this.expanded ? '收起' : '展开全部') + this.count + ' 个修改文件').onClick(this.onToggle)
  }
}

@Component
export struct ConversationChangedFile {
  @Prop file: ProcessFileChange;
  onOpen: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        Text(this.file.status).fontSize(11).fontFamily('monospace').width(16).fontColor($r('app.color.text_muted'))
        Text(displayPath(this.file.path)).fontSize(12).fontColor($r('app.color.text_primary')).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).ellipsisMode(EllipsisMode.CENTER).layoutWeight(1)
        if (this.file.binary) Text('二进制').fontSize(11).fontColor($r('app.color.text_muted'))
        else {
          Text('+' + this.file.added).fontSize(11).fontColor($r('app.color.syntax_string'))
          Text('−' + this.file.removed).fontSize(11).fontColor($r('app.color.error_color'))
        }
      }.width('100%').padding({ left: 12, right: 10, top: 6, bottom: 6 })
    }.id('process-changed-file-' + this.file.path).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding(0).backgroundColor($r('app.color.component_surface')).borderRadius(ComponentMetrics.surfaceRadius)
      .accessibilityText('查看本轮文件差异：' + this.file.path).onClick(this.onOpen)
  }
}
