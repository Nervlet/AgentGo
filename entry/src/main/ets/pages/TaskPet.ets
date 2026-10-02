import { TaskSurfaceSnapshot, emptyTaskSurface, taskSurfaceUpdated, surfaceTone } from '../core/application/TaskSurfaceModels';
import { TaskPetRuntime } from '../app/TaskPetRuntime';
import { TaskPetMascot } from '../features/task-status/components/TaskPetMascot';
import { ComponentMetrics } from '../shared/model/ComponentMetrics';
import { StatusBadge } from '../shared/components/StatusBadge';

@Entry
@Component
struct TaskPet {
  @StorageLink('taskSurfaceSnapshot') private snapshot: TaskSurfaceSnapshot = emptyTaskSurface();
  @StorageProp('taskPetTopInset') private topInset: number = 32;
  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row({ space: 12 }) {
          TaskPetMascot({ state: this.snapshot.primary.state, mascotSize: 52 })
          Column({ space: 6 }) {
            Text(this.snapshot.primary.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            StatusBadge({ label: this.snapshot.primary.label, tone: surfaceTone(this.snapshot.primary.state) })
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ top: 4, bottom: 4 })
        Text(this.snapshot.primary.detail).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary'))
          .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 8 }) {
          Text(this.snapshot.primary.location).fontSize(11).fontColor($r('app.color.text_muted')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(taskSurfaceUpdated(this.snapshot.primary.updatedAt)).fontSize(10).fontColor($r('app.color.text_muted'))
        }.width('100%')
        Button(this.snapshot.primary.taskId ? '打开任务' : '打开 AgentGo').id('task-pet-open')
          .width('100%').height(ComponentMetrics.touchSize).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.accent_color')).fontColor($r('app.color.accent_content'))
          .accessibilityText('返回 AgentGo 并打开当前任务')
          .onClick((): void => { TaskPetRuntime.restore(this.snapshot.primary.taskId); })
      }.width('100%').padding({ left: 16, right: 16, top: Math.max(12, this.topInset + 8), bottom: 16 })
        .alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').backgroundColor($r('app.color.component_surface'))
  }
}
