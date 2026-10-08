import { TaskPetRuntime, TaskPetState, initialTaskPetState } from '../../../app/TaskPetRuntime';
import { TaskSurfaceSnapshot, emptyTaskSurface } from '../../../core/application/TaskSurfaceModels';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SettingsHeader } from '../../settings/components/SettingsHeader';
import { TaskPetMascot } from './TaskPetMascot';

@Component
export struct PetsPage {
  @Prop rootBackVisible: boolean = false;
  @Prop viewportWidth: number = 400;
  @StorageLink('taskPetState') private pet: TaskPetState = initialTaskPetState();
  @StorageProp('taskSurfaceSnapshot') private snapshot: TaskSurfaceSnapshot = emptyTaskSurface();
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @State private previewState: string = 'idle';
  @State private helpExpanded: boolean = false;
  private pageScroller: Scroller = new Scroller();
  onClose: () => void = (): void => {};

  private sideBySide(): boolean { return this.viewportWidth - M.pageInset * 2 >= 640; }
  private available(): boolean { return this.pet.supported && this.pet.configured; }
  private status(): string {
    if (!this.pet.supported) return '系统不支持';
    if (!this.pet.configured) return '暂未开放';
    if (this.pet.busy) return '正在更新…';
    return this.pet.active ? (this.pet.visible ? '已开启' : '已收起') : '未开启';
  }
  private description(): string {
    if (!this.pet.supported) return '当前系统暂不支持悬浮小窗。';
    if (!this.pet.configured) return '当前版本暂未开放悬浮小窗，可先预览外观。';
    if (this.pet.active) return this.pet.visible ? '拖动调整位置，也可收起到屏幕侧边。' : '从屏幕侧边展开小窗。';
    return '在其他应用上方显示任务进展。';
  }
  private setEnabled(enabled: boolean): void {
    if (!this.available() || this.pet.busy || enabled === this.pet.active) return;
    if (enabled) TaskPetRuntime.show(); else TaskPetRuntime.hide();
  }
  @Builder private previewOption(state: string, title: string) {
    Button(title, { type: ButtonType.Normal }).id('pet-preview-' + state)
      .constraintSize({ minHeight: M.touchSize }).layoutWeight(1).padding({ left: M.spaceSm, right: M.spaceSm })
      .fontSize(M.typeCaption).fontColor(this.previewState === state ? this.accent : $r('app.color.text_secondary'))
      .backgroundColor(this.previewState === state ? this.accentBackground : Color.Transparent).borderRadius(M.controlRadius)
      .accessibilityText('预览' + title + (this.previewState === state ? '，已选择' : ''))
      .onClick((): void => { this.previewState = state; })
  }
  @Builder private petPreview() {
    Column({ space: M.spaceXl }) {
      Text('外观预览').fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
      Stack() {
        Circle().width(164).height(164).fill(Color.Transparent)
          .stroke($r('app.color.settings_divider')).strokeWidth(0.5)
        TaskPetMascot({ state: this.previewState, mascotSize: 104 })
      }.width(180).height(180)
      Row({ space: M.spaceXs }) {
        this.previewOption('idle', '待命')
        this.previewOption('running', '忙碌')
        this.previewOption('tool', '使用工具')
      }.width('100%').constraintSize({ maxWidth: 300 })
    }.width('100%').padding(M.spaceXl).justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.component_inset')).borderRadius(M.surfaceRadius)
  }
  @Builder private petSettings() {
    Column({ space: M.spaceXl }) {
      Column({ space: M.spaceSm }) {
        Text('AgentGo').fontSize(M.typeHeading).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text('跟随任务状态，安静地陪你工作。').fontSize(M.typeBody).lineHeight(M.lineBody).fontColor($r('app.color.text_secondary'))
      }.width('100%').alignItems(HorizontalAlign.Start)
      Column({ space: M.spaceSm }) {
        Row({ space: M.spaceMd }) {
          Text('悬浮小窗').fontSize(M.typeLabel).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          if (this.available()) {
            Toggle({ type: ToggleType.Switch, isOn: this.pet.active }).id('task-pet-toggle')
              .selectedColor(this.accent).constraintSize({ minWidth: M.touchSize, minHeight: M.touchSize })
              .enabled(!this.pet.busy).accessibilityText('开启 Pets 悬浮小窗')
              .onChange((enabled: boolean): void => this.setEnabled(enabled))
          } else {
            Text(this.status()).id('task-pet-status').fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
          }
        }.width('100%').constraintSize({ minHeight: M.touchSize })
        Text(this.description()).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
        if (this.pet.error) Text(this.pet.error).id('task-pet-error').fontSize(M.typeCaption)
          .lineHeight(M.lineCaption).fontColor($r('app.color.error_color')).width('100%')
      }.width('100%').padding({ top: M.spaceLg, bottom: M.spaceXl })
        .border({ width: { top: 0.5, bottom: 0.5 }, color: $r('app.color.settings_divider') }).alignItems(HorizontalAlign.Start)
      if (this.available() && this.pet.active && this.snapshot.primary.taskId) {
        Column({ space: M.spaceSm }) {
          Text('正在关注').fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
          Text(this.snapshot.primary.title).fontSize(M.typeBody).lineHeight(M.lineBody).fontColor($r('app.color.text_primary'))
            .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.snapshot.primary.label).fontSize(M.typeCaption).fontColor(this.accent)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      Column({ space: M.spaceSm }) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: M.spaceSm }) {
            Text('小窗说明').fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            WorkbenchIcon({ name: this.helpExpanded ? 'chevron-up' : 'chevron-down', iconSize: M.iconInline })
          }.width('100%')
        }.id('pet-help').width('100%').constraintSize({ minHeight: M.touchSize }).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText((this.helpExpanded ? '收起' : '展开') + '小窗说明')
          .onClick((): void => { this.helpExpanded = !this.helpExpanded; })
        if (this.helpExpanded) Text('点击小窗返回任务。关闭小窗不会停止任务；状态跟随 App 同步，手机任务仍受系统后台限制。')
          .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      SettingsHeader({ title: 'Pets', backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll(this.pageScroller) {
        Flex({ direction: this.sideBySide() ? FlexDirection.Row : FlexDirection.Column, alignItems: ItemAlign.Start }) {
          Column() { this.petPreview() }.width(this.sideBySide() ? '55%' : '100%').flexShrink(0)
            .padding({ right: this.sideBySide() ? M.spaceXl : 0, bottom: this.sideBySide() ? 0 : M.spaceXl })
          Column() { this.petSettings() }.width(this.sideBySide() ? '45%' : '100%').flexShrink(0)
        }.width('100%').padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceXl })
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('pets-page').width('100%').height('100%').alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.settings_background'))
  }
}
