import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { TaskSurfaceItem, TaskSurfaceFormData } from '../../../core/application/TaskSurfaceModels';

/** The desktop shortcuts use the same vertical task rows and ordering as the main sidebar. */
@Component
export struct TaskCardContent {

  @Prop data: TaskSurfaceFormData = { items: [], primary: { taskId: '', title: '', project: '', location: '', scope: '', state: 'idle', label: '', detail: '', updatedAt: 0, hasReply: false }, mode: 'recent', countLabel: '', updatedLabel: '', totalCount: 0, refreshLabel: '', moreCount: 0, dimension: 2, formId: '' };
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
  private statusLabel(item: TaskSurfaceItem): ResourceStr {
    if (item.state === 'finished') return $r('app.string.workspace_turn_finished');
    if (item.state === 'attention') return $r('app.string.workspace_needs_your_attention');
    if (item.state === 'syncing') return $r('app.string.workspace_sync_pending');
    return item.label;
  }
  private updateLabel(): string {
    if (this.data.refreshLabel) return this.data.refreshLabel;
    return this.data.updatedLabel;
  }
  private taskContext(item: TaskSurfaceItem): string {
    return item.scope === 'global' ? item.location : item.location + ' · ' + item.project;
  }
  @Builder private header() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Column({ space: 2 }) {
          Row({ space: ComponentMetrics.spaceXs }) {
            Image($r('app.media.agentgo_brand')).id('task-card-brand')
              .width(this.data.dimension >= 4 ? 16 : ComponentMetrics.iconInline)
              .height(this.data.dimension >= 4 ? 16 : ComponentMetrics.iconInline).objectFit(ImageFit.Contain)
              .borderRadius(ComponentMetrics.spaceXs).clip(true).flexShrink(0).draggable(false).accessibilityLevel('no')
            Text(this.data.countLabel).fontSize(this.data.dimension >= 4 ? 14 : this.data.dimension >= 3 ? 13 : 12)
              .fontWeight(FontWeight.Medium).fontColor($r('app.color.task_card_accent'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          }.width('100%')
          Text($r('app.string.workspace_card_count_updated', this.data.totalCount, this.updateLabel())).fontSize(this.data.dimension >= 4 ? 10 : 9.5)
            .fontColor($r('app.color.text_secondary')).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.id('task-card-open-list').layoutWeight(1).height(this.data.dimension >= 4 ? 48 : ComponentMetrics.touchSize).padding(0)
        .borderRadius(0).backgroundColor(Color.Transparent)
        .accessibilityText($r('app.string.workspace_open_card_list', this.data.countLabel, this.data.totalCount))
        .onClick((): void => this.onOpenTask(''))
      Button({ type: ButtonType.Normal }) {
        Row() {
          WorkbenchIcon({ name: 'refresh', iconSize: ComponentMetrics.iconInline, color: $r('app.color.task_card_accent') })
        }.width(this.data.dimension >= 4 ? 30 : 26).height(this.data.dimension >= 4 ? 30 : 26)
          .justifyContent(FlexAlign.Center).borderRadius(this.data.dimension >= 4 ? 15 : 13)
          .backgroundColor($r('app.color.task_card_accent_surface'))
      }.id('task-card-refresh').width(this.data.dimension >= 4 ? 36 : 32)
        .height(this.data.dimension >= 4 ? 48 : ComponentMetrics.touchSize).padding(0)
        .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
        .accessibilityText($r('app.string.workspace_refresh_task_status')).onClick((): void => this.onRefresh())
    }.width('100%').height(this.data.dimension >= 4 ? 48 : ComponentMetrics.touchSize)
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
          Text(item.title).fontSize(this.data.dimension >= 3 ? 14 : 13).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.data.dimension >= 3 ? this.taskContext(item) : this.statusLabel(item)).fontSize(10)
            .fontColor($r('app.color.text_secondary'))
            .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.data.dimension >= 3) {
          Text(this.statusLabel(item)).fontSize(10).fontColor($r('app.color.text_secondary')).maxLines(1)
            .constraintSize({ maxWidth: 70 }).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.width('100%').height('100%').alignItems(VerticalAlign.Center)
    }.id('task-card-open-' + item.taskId).width('100%').height(ComponentMetrics.touchSize).padding(0)
      .borderRadius(0).backgroundColor(Color.Transparent)
      .accessibilityText($r('app.string.workspace_card_task_accessibility', item.title, this.taskContext(item), item.label, this.data.updatedLabel))
      .onClick((): void => this.onOpenTask(item.taskId))
  }
  @Builder private emptyContent() {
    Button({ type: ButtonType.Normal }) {
      Column({ space: this.data.dimension >= 4 ? 10 : 4 }) {
        Row() {
          WorkbenchIcon({ name: 'agent', iconSize: this.data.dimension >= 4 ? 24 : 20, color: $r('app.color.task_card_accent') })
        }.width(this.data.dimension >= 4 ? 48 : 36).height(this.data.dimension >= 4 ? 48 : 36)
          .justifyContent(FlexAlign.Center).borderRadius(this.data.dimension >= 4 ? 24 : 18)
          .backgroundColor($r('app.color.task_card_accent_surface'))
        Text(this.data.primary.title).fontSize(this.data.dimension >= 4 ? 14 : 12).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
        Text(this.data.primary.detail).fontSize(this.data.dimension >= 4 ? 11 : 9)
          .fontColor($r('app.color.text_secondary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.Center)
        Row({ space: 4 }) {
          Text($r('app.string.application_open_agentgo')).fontSize(this.data.dimension >= 4 ? 12 : 10)
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.task_card_accent'))
          WorkbenchIcon({ name: 'chevron-right', iconSize: this.data.dimension >= 4 ? 12 : 10, color: $r('app.color.task_card_accent') })
        }.height(this.data.dimension >= 4 ? 32 : 24).padding({ left: this.data.dimension >= 4 ? 13 : 10,
          right: this.data.dimension >= 4 ? 10 : 8 }).borderRadius(this.data.dimension >= 4 ? 16 : 12)
          .backgroundColor($r('app.color.task_card_accent_surface'))
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    }.id('task-card-open-empty').width('100%').layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding(0).borderRadius(0).backgroundColor(Color.Transparent)
      .accessibilityText($r('app.string.workspace_card_primary_accessibility', this.data.primary.title, this.data.primary.detail))
      .onClick((): void => this.onOpenTask(''))
  }
  build() {
    Column() {
      this.header()
      Divider().strokeWidth(0.5).color($r('app.color.task_card_separator')).margin({ left: ComponentMetrics.spaceXs, right: ComponentMetrics.spaceXs })
      if (this.data.items.length === 0) this.emptyContent()
      else {
        List({ space: ComponentMetrics.spaceXs }) {
          ForEach(this.data.items, (item: TaskSurfaceItem) => {
            ListItem() { this.taskRow(item) }
          }, (item: TaskSurfaceItem) => item.taskId)
          if (this.data.moreCount > 0) {
            ListItem() {
              Button($r('app.string.workspace_card_more', this.data.moreCount), { type: ButtonType.Normal })
                .width('100%').height(ComponentMetrics.touchSize).padding(0).fontSize(11)
                .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
                .accessibilityText($r('app.string.workspace_card_more_accessibility', this.data.moreCount))
                .onClick((): void => this.onOpenTask(''))
            }
          }
        }.id('task-card-task-list').width('100%').layoutWeight(1).scrollBar(BarState.Off)
          .divider({ strokeWidth: 0.5, color: $r('app.color.task_card_separator'),
            startMargin: ComponentMetrics.spaceXl + ComponentMetrics.spaceSm, endMargin: ComponentMetrics.spaceXs })
      }
    }.width('100%').height('100%')
      .padding({ left: this.data.dimension >= 4 ? ComponentMetrics.spaceLg : ComponentMetrics.spaceMd,
        right: this.data.dimension >= 4 ? ComponentMetrics.spaceLg : ComponentMetrics.spaceMd,
        top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      .borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.task_card_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
  }
}
