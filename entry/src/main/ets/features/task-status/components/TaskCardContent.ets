import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { TaskSurfaceItem, TaskSurfaceFormData, emptyTaskSurface, taskSurfaceFormData } from '../../../core/application/TaskSurfaceModels';

/** The desktop shortcuts use the same vertical task rows and ordering as the main sidebar. */
@Component
export struct TaskCardContent {
  @Prop data: TaskSurfaceFormData = taskSurfaceFormData(emptyTaskSurface());
  onOpenTask: (taskId: string) => void = (_taskId: string): void => {};
  onRefresh: () => void = (): void => {};
  private statusColor(state: string): ResourceColor {
    if (state === 'failed') return $r('app.color.error_color');
    if (state === 'attention' || state === 'syncing' || state === 'paused') return $r('app.color.warning_color');
    if (state === 'finished' || state === 'stopped' || state === 'idle') return $r('app.color.text_secondary');
    return $r('app.color.task_card_accent');
  }
  private statusBackground(state: string): ResourceColor {
    if (state === 'failed') return $r('app.color.status_error_background');
    if (state === 'attention' || state === 'syncing' || state === 'paused') return $r('app.color.status_warning_background');
    return $r('app.color.task_card_accent_surface');
  }
  private statusIcon(state: string): string {
    if (state === 'failed' || state === 'attention') return 'alert';
    if (state === 'tool') return 'terminal';
    if (state === 'syncing' || state === 'preparing') return 'refresh';
    if (state === 'reply' || state === 'running') return 'chat';
    if (state === 'finished') return 'history';
    if (state === 'stopped' || state === 'paused') return 'stop';
    return 'agent';
  }
  private statusLabel(item: TaskSurfaceItem): string {
    if (item.state === 'finished') return '本轮结束';
    if (item.state === 'attention') return '待你处理';
    if (item.state === 'syncing') return '待同步';
    return item.label;
  }
  private updateLabel(): string {
    if (this.data.refreshLabel) return this.data.refreshLabel;
    return this.data.updatedLabel.startsWith('更新于 ') ? this.data.updatedLabel.slice(4) + ' 更新' : this.data.updatedLabel;
  }
  private taskContext(item: TaskSurfaceItem): string {
    return item.scope === 'global' ? '本机' : item.location + ' · ' + item.project;
  }
  @Builder private header() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 2 }) {
          Row({ space: ComponentMetrics.spaceXs }) {
            Image($r('app.media.agentgo_brand')).id('task-card-brand')
              .width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline).objectFit(ImageFit.Contain)
              .borderRadius(ComponentMetrics.spaceXs).clip(true).flexShrink(0).draggable(false).accessibilityLevel('no')
            Text(this.data.countLabel).fontSize(this.data.dimension === 3 ? 14 : 13)
              .fontWeight(FontWeight.Bold).fontColor($r('app.color.task_card_accent'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          }.width('100%')
          Text(this.data.totalCount + ' 项 · ' + this.updateLabel()).fontSize(9)
            .fontColor($r('app.color.text_secondary')).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.id('task-card-open-list').layoutWeight(1).height(ComponentMetrics.touchSize).padding(0)
        .borderRadius(0).backgroundColor(Color.Transparent)
        .accessibilityText('打开' + this.data.countLabel + '列表，共 ' + this.data.totalCount + ' 个任务')
        .onClick((): void => this.onOpenTask(''))
      Button({ type: ButtonType.Normal }) {
        Row() {
          WorkbenchIcon({ name: 'refresh', iconSize: ComponentMetrics.iconInline, color: $r('app.color.task_card_accent') })
        }.width(ComponentMetrics.spaceSection).height(ComponentMetrics.spaceSection)
          .justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.spaceLg)
          .backgroundColor($r('app.color.task_card_accent_surface'))
      }.id('task-card-refresh').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0)
        .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
        .accessibilityText('刷新任务状态').onClick((): void => this.onRefresh())
    }.width('100%').height(ComponentMetrics.touchSize)
  }
  @Builder private taskRow(item: TaskSurfaceItem) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        Row() {
          WorkbenchIcon({ name: this.statusIcon(item.state), iconSize: 14, color: this.statusColor(item.state) })
        }.width(ComponentMetrics.spaceXl).height(ComponentMetrics.spaceXl).flexShrink(0)
          .justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor(this.statusBackground(item.state))
        Column({ space: 2 }) {
          Text(item.title).fontSize(this.data.dimension === 3 ? 14 : 13).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.data.dimension === 3 ? this.taskContext(item) : this.statusLabel(item)).fontSize(10)
            .fontColor($r('app.color.text_secondary'))
            .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.data.dimension === 3) {
          Text(this.statusLabel(item)).fontSize(10).fontColor($r('app.color.text_secondary')).maxLines(1)
            .constraintSize({ maxWidth: 70 }).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.width('100%').height('100%').alignItems(VerticalAlign.Center)
    }.id('task-card-open-' + item.taskId).width('100%').height(ComponentMetrics.touchSize).padding(0)
      .borderRadius(0).backgroundColor(Color.Transparent)
      .accessibilityText(item.title + '，' + this.taskContext(item) + '，' + item.label + '，' + this.data.updatedLabel + '，点击打开任务')
      .onClick((): void => this.onOpenTask(item.taskId))
  }
  @Builder private emptyContent() {
    Button({ type: ButtonType.Normal }) {
      Text(this.data.primary.title).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
    }.id('task-card-open-empty').width('100%').layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding(0).borderRadius(0).backgroundColor(Color.Transparent)
      .accessibilityText(this.data.primary.title + '，' + this.data.primary.detail + '，点击打开任务列表')
      .onClick((): void => this.onOpenTask(''))
  }
  build() {
    Column() {
      this.header()
      if (this.data.items.length === 0) this.emptyContent()
      else {
        List({ space: ComponentMetrics.spaceXs }) {
          ForEach(this.data.items, (item: TaskSurfaceItem) => {
            ListItem() { this.taskRow(item) }
          }, (item: TaskSurfaceItem) => item.taskId)
          if (this.data.moreCount > 0) {
            ListItem() {
              Button('查看其余 ' + this.data.moreCount + ' 项', { type: ButtonType.Normal })
                .width('100%').height(ComponentMetrics.touchSize).padding(0).fontSize(11)
                .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
                .accessibilityText('打开列表查看其余 ' + this.data.moreCount + ' 项任务')
                .onClick((): void => this.onOpenTask(''))
            }
          }
        }.id('task-card-task-list').width('100%').layoutWeight(1).scrollBar(BarState.Off)
          .divider({ strokeWidth: 0.5, color: $r('app.color.task_card_separator'),
            startMargin: ComponentMetrics.spaceXl + ComponentMetrics.spaceSm, endMargin: ComponentMetrics.spaceXs })
      }
    }.width('100%').height('100%')
      .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      .borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.task_card_surface'))
  }
}
