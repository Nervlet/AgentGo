import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ProcessFileChange } from '../model/ConversationPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** A bounded summary; the full diff stays in the virtualized conversation. */
@Component
export struct ConversationChangedFiles {
  @Prop files: ProcessFileChange[] = [];
  onOpen: (path: string) => void = () => {};
  onShowAll: () => void = () => {};

  build() {
    Row({ space: 6 }) {
      ForEach(this.files.slice(0, 2), (file: ProcessFileChange) => {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 5 }) {
            WorkbenchIcon({ name: 'diff', iconSize: 14, color: $r('app.color.text_secondary') })
            Text(file.label).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).ellipsisMode(EllipsisMode.CENTER).layoutWeight(1)
          }.height(28).width('100%').padding({ left: 8, right: 8 }).borderRadius(ComponentMetrics.chipRadius)
            .backgroundColor($r('app.color.component_chip'))
            .border({ width: 0.5, color: $r('app.color.component_border') })
        }.id('process-changed-file-' + file.blockIds[0]).height(44).layoutWeight(1).padding(0)
          .backgroundColor(Color.Transparent).accessibilityText('查看文件变更：' + file.path)
          .onClick(() => this.onOpen(file.path))
      }, (file: ProcessFileChange) => file.path)
      if (this.files.length > 2) {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Text('+' + (this.files.length - 2)).fontSize(12).fontColor($r('app.color.text_muted'))
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('展开全部 ' + this.files.length + ' 个文件的执行过程').onClick(() => this.onShowAll())
      }
    }.width('100%').padding({ left: 2, right: 2 })
  }
}
