import { common, Want } from '@kit.AbilityKit';
import { AddFormMenuItem } from '@kit.ArkUI';
import { formBindingData, formInfo, formProvider } from '@kit.FormKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { TaskSurfaceRuntime } from '../../../app/TaskSurfaceRuntime';
import { TaskPetRuntime, TaskPetState, initialTaskPetState } from '../../../app/TaskPetRuntime';
import { TaskSurfaceSnapshot, emptyTaskSurface, taskSurfaceFormData, TaskCardSettings, TaskCardList, taskCardListLabel,
  TaskCardDraft, TaskSurfaceFormData, TaskSurfaceFormBinding } from '../../../core/application/TaskSurfaceModels';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SettingsHeader } from '../../settings/components/SettingsHeader';
import { TaskPetMascot } from './TaskPetMascot';
import { TaskCardContent } from './TaskCardContent';

@Component
export struct TaskSurfacePage {
  @Prop rootBackVisible: boolean = false;
  @Prop viewportWidth: number = 400;
  @StorageLink('taskSurfaceSnapshot') @Watch('reloadCards') private snapshot: TaskSurfaceSnapshot = emptyTaskSurface();
  @StorageLink('taskSurfaceCardDraft') private draft: TaskCardDraft = { formId: '', list: 'recent', error: '' };
  @StorageLink('taskSurfaceEditingFormId') @Watch('editRequested') private editingFormId: string = '';
  @StorageLink('taskSurfacePreviewDimension') private previewDimension: number = 2;
  @StorageLink('taskPetState') private pet: TaskPetState = initialTaskPetState();
  @StorageLink('taskSurfaceSelectedTab') private selectedTab: string = 'cards';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @State private helpExpanded: boolean = false;
  private pageScroller: Scroller = new Scroller();
  @State private cards: TaskCardSettings[] = [];
  @State private cardFeedback: string = '';
  @State private cardError: string = '';
  onClose: () => void = (): void => {};
  private useCardManager: boolean = deviceInfo.sdkApiVersion >= 18;
  aboutToAppear(): void { this.reloadCards(); this.editRequested(); }
  private reloadCards(): void {
    this.cards = TaskSurfaceRuntime.cards();
  }
  private editRequested(): void {
    if (!this.editingFormId) return;
    const id = this.editingFormId; this.editingFormId = ''; this.reloadCards();
    const card = this.cards.find(item => item.formId === id);
    if (card) { this.selectedTab = 'cards'; this.selectCard(card.formId); }
    else this.cardError = '此卡片已移除，请重新选择';
  }
  private selectCard(id: string): void {
    const card = this.cards.find(item => item.formId === id);
    this.draft = { formId: id, list: card?.list ?? 'recent', error: '' };
    this.cardFeedback = ''; this.cardError = '';
  }
  private cardOptions(): SelectOption[] {
    const options: SelectOption[] = [{ value: '添加新卡片' }];
    return options.concat(this.cards.map((card: TaskCardSettings, index: number): SelectOption =>
      ({ value: (card.dimension === 3 ? '宽卡片 ' : '小卡片 ') + (index + 1) + ' · ' + taskCardListLabel(card.list) })));
  }
  private cardIndex(): number { return this.cards.findIndex(item => item.formId === this.draft.formId) + 1; }
  private cardLabel(): string { return this.cardOptions()[this.cardIndex()].value as string; }
  private contentOptions(): SelectOption[] { return [{ value: '已置顶' }, { value: '最近会话' }]; }
  private contentIndex(): number { return this.draft.list === 'pinned' ? 0 : 1; }
  private contentLabel(): string { return taskCardListLabel(this.draft.list); }
  private saveContent(): void {
    this.cardFeedback = ''; this.cardError = '';
    try {
      TaskSurfaceRuntime.setList(this.draft.formId, this.draft.list);
      this.draft = { formId: this.draft.formId, list: this.draft.list, error: '' };
      this.reloadCards(); this.cardFeedback = '卡片显示内容已保存';
    } catch (cause) {
      const error = cause as Error;
      this.draft = { formId: this.draft.formId, list: this.draft.list, error: error.message || '设置未保存，请重试' };
    }
  }
  private dimension(): number {
    return this.cards.find(card => card.formId === this.draft.formId)?.dimension ?? this.previewDimension;
  }
  private preview(): TaskSurfaceFormData {
    return taskSurfaceFormData(this.snapshot, Date.now(), this.dimension(), this.draft.list, this.draft.formId);
  }
  private contentWidth(): number { return Math.max(220, Math.min(this.viewportWidth, 920) - ComponentMetrics.pageInset * 2); }
  private sideBySide(): boolean { return this.contentWidth() >= 700; }
  private previewWidth(): number {
    const paneWidth = this.sideBySide() ? this.contentWidth() - 304 - ComponentMetrics.spaceXl : this.contentWidth();
    return this.dimension() === 3 ? Math.min(340, paneWidth - ComponentMetrics.spaceSection) : 172;
  }
  private changeTab(tab: string): void {
    this.selectedTab = tab; this.pageScroller.scrollTo({ xOffset: 0, yOffset: 0, animation: false });
  }
  private petAvailable(): boolean { return this.pet.supported && this.pet.configured; }
  private petLabel(): string {
    if (!this.pet.supported) return '当前系统不支持';
    if (!this.pet.configured) return '暂未开放';
    if (this.pet.busy) return '正在更新…';
    return this.pet.active ? (this.pet.visible ? '正在显示' : '已收起') : '未开启';
  }
  private petDescription(): string {
    if (!this.pet.supported) return '可使用桌面卡片查看任务进展。';
    if (!this.pet.configured) return '当前版本暂不支持开启，桌面卡片可正常使用。';
    if (this.pet.active) return this.pet.visible ? '可以拖动位置，也可以收起到屏幕侧边。' : '从屏幕侧边展开，继续查看任务进展。';
    return '在其他应用上方查看任务状态，可随时收起。';
  }
  private cardWant(): Want {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const parameters: Record<string, Object> = {};
    parameters[formInfo.FormParam.NAME_KEY] = this.draft.list === 'pinned' ? 'PinnedTaskCard' : 'TaskStatusCard';
    parameters[formInfo.FormParam.DIMENSION_KEY] = this.previewDimension;
    parameters[formInfo.FormParam.MODULE_NAME_KEY] = 'entry';
    return { bundleName: context.applicationInfo.name, abilityName: 'TaskFormAbility', parameters };
  }
  private openCardManager(): void {
    this.cardFeedback = ''; this.cardError = '';
    if (!this.useCardManager) return;
    try {
      const want = this.cardWant();
      hilog.info(0x0000, 'AgentGoTaskSurface', 'Opening task card manager for %{public}s/%{public}s', want.bundleName ?? '', want.abilityName ?? '');
      formProvider.openFormManager(want);
    }
    catch (cause) {
      const error = cause as BusinessError;
      hilog.warn(0x0000, 'AgentGoTaskSurface', 'Could not open task card manager: %{public}d', error.code);
      this.cardError = '暂时无法打开卡片管理，可以重试或长按桌面应用图标添加';
    }
  }
  @Builder private cardMenu() {
    Menu() {
      AddFormMenuItem(this.cardWant(), 'task-card-preview', {
        formBindingData: formBindingData.createFormBindingData({ card: this.preview() } as TaskSurfaceFormBinding),
        style: { options: { content: '添加到桌面' } },
        callback: (error: BusinessError, id: string): void => {
          if (error && error.code !== 0) {
            hilog.warn(0x0000, 'AgentGoTaskSurface', 'Task card publication failed: %{public}d', error.code);
            this.cardError = '卡片未添加，可以重试或长按桌面应用图标添加'; this.cardFeedback = '';
          }
          else if (id) { this.cardFeedback = '桌面卡片已添加'; this.cardError = ''; TaskSurfaceRuntime.refresh(); }
        }
      })
    }
  }
  @Builder private addCardButton() {
    if (this.useCardManager) {
      Button('添加到桌面', { type: ButtonType.Normal }).id('task-card-add').height(ComponentMetrics.touchSize).width('100%')
        .fontSize(ComponentMetrics.typeBody).borderRadius(ComponentMetrics.controlRadius).backgroundColor(this.accent).fontColor(this.accentContent)
        .accessibilityText('添加任务状态卡片到桌面').onClick((): void => { this.openCardManager(); })
    } else {
      Button('添加到桌面', { type: ButtonType.Normal }).id('task-card-add').height(ComponentMetrics.touchSize).width('100%')
        .fontSize(ComponentMetrics.typeBody).borderRadius(ComponentMetrics.controlRadius).backgroundColor(this.accent).fontColor(this.accentContent)
        .accessibilityText('添加任务状态卡片到桌面').bindMenu(this.cardMenu)
    }
  }
  @Builder private tabButton(tab: string, title: string, icon: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        WorkbenchIcon({ name: icon, iconSize: ComponentMetrics.iconInline,
          color: this.selectedTab === tab ? this.accent : $r('app.color.text_secondary') })
        Text(title).fontSize(ComponentMetrics.typeBody).fontWeight(this.selectedTab === tab ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.selectedTab === tab ? this.accent : $r('app.color.text_secondary')).maxLines(2)
      }.padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
    }.id('task-surface-tab-' + tab).layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize }).padding(0)
      .borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(this.selectedTab === tab ? $r('app.color.component_surface') : Color.Transparent)
      .accessibilityText(title + (this.selectedTab === tab ? '，已选择' : ''))
      .onClick((): void => this.changeTab(tab))
  }
  @Builder private sizeOption(dimension: number, title: string, caption: string) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: ComponentMetrics.spaceXs }) {
        Text(title).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium)
          .fontColor(this.previewDimension === dimension ? this.accent : $r('app.color.text_primary'))
        Text(caption).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding(ComponentMetrics.spaceMd)
    }.id('task-card-size-' + dimension).layoutWeight(1).constraintSize({ minHeight: 68 }).padding(0)
      .borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(this.previewDimension === dimension ? this.accentBackground : $r('app.color.component_surface'))
      .border({ width: this.previewDimension === dimension ? 1 : 0.5,
        color: this.previewDimension === dimension ? this.accent : $r('app.color.component_border') })
      .accessibilityText(title + '，' + caption + (this.previewDimension === dimension ? '，已选择' : ''))
      .onClick((): void => { this.previewDimension = dimension; })
  }
  @Builder private cardPreview() {
    Column({ space: ComponentMetrics.spaceLg }) {
      Row() {
        Text('桌面预览').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Text(this.dimension() === 3 ? '2 × 4' : '2 × 2').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      }.width('100%')
      Column() {
        TaskCardContent({ data: this.preview() })
      }.id('task-card-preview').width(this.previewWidth()).height(172).borderRadius(ComponentMetrics.surfaceRadius)
        .border({ width: 0.5, color: $r('app.color.component_border') }).clip(true)
        .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }.width('100%').padding(ComponentMetrics.spaceLg).borderRadius(ComponentMetrics.surfaceRadius)
      .backgroundColor($r('app.color.raised_background')).alignItems(HorizontalAlign.Center)
  }
  @Builder private cardSettings() {
    Column({ space: ComponentMetrics.spaceXl }) {
      Column({ space: ComponentMetrics.spaceSm }) {
        Text('卡片').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
        Select(this.cardOptions()).id('task-card-selector').selected(this.cardIndex()).value(this.cardLabel()).width('100%').height(ComponentMetrics.touchSize)
          .font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.component_surface')).borderRadius(ComponentMetrics.controlRadius)
          .accessibilityText('选择要配置的桌面卡片').onSelect((index: number): void => {
            this.selectCard(index > 0 ? this.cards[index - 1].formId : '');
          })
      }.width('100%')
      Column({ space: ComponentMetrics.spaceSm }) {
        Text('任务列表').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
        Select(this.contentOptions()).id('task-card-content').selected(this.contentIndex()).value(this.contentLabel())
          .font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.component_surface')).borderRadius(ComponentMetrics.controlRadius)
          .width('100%').height(ComponentMetrics.touchSize).accessibilityText('选择已置顶或最近会话列表')
          .onSelect((index: number): void => {
            this.draft = { formId: this.draft.formId, list: index === 0 ? 'pinned' : 'recent', error: '' };
            if (this.draft.formId) this.saveContent();
          })
      }.width('100%')
      if (!this.draft.formId) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text('尺寸').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
          Row({ space: ComponentMetrics.spaceSm }) {
            this.sizeOption(2, '小卡片', '2 × 2')
            this.sizeOption(3, '宽卡片', '2 × 4')
          }.width('100%')
        }.width('100%')
        Column({ space: ComponentMetrics.spaceMd }) {
          this.addCardButton()
          Text('与主界面列表保持相同的顺序。').fontSize(ComponentMetrics.typeCaption)
            .lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
        }.width('100%')
      }
      if (this.draft.error) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text(this.draft.error).id('task-card-save-error').fontSize(ComponentMetrics.typeCaption)
            .fontColor($r('app.color.error_color')).width('100%')
          Button('重试保存', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).fontSize(ComponentMetrics.typeBody)
            .fontColor(this.accent).backgroundColor(this.accentBackground).borderRadius(ComponentMetrics.controlRadius)
            .onClick((): void => this.saveContent())
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      if (this.cardFeedback) {
        Row({ space: ComponentMetrics.spaceSm }) {
          WorkbenchIcon({ name: 'check', iconSize: ComponentMetrics.iconInline, color: $r('app.color.success_color') })
          Text(this.cardFeedback).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        }.width('100%')
      }
      if (this.cardError) Text(this.cardError).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.error_color')).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private desktopCard() {
    if (this.sideBySide()) {
      Row({ space: ComponentMetrics.spaceXl }) {
        Column() { this.cardPreview() }.layoutWeight(1)
        Column() { this.cardSettings() }.width(304)
      }.width('100%').alignItems(VerticalAlign.Top)
    } else {
      Column({ space: ComponentMetrics.spaceXl }) {
        this.cardPreview()
        this.cardSettings()
      }.width('100%')
    }
  }
  @Builder private petPreview() {
    Column({ space: ComponentMetrics.spaceXl }) {
      TaskPetMascot({ state: this.petAvailable() ? this.snapshot.primary.state : 'idle', mascotSize: 88 })
      Text('让任务进展随时可见').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary'))
    }.width('100%').constraintSize({ minHeight: 240 }).padding(ComponentMetrics.spaceXl)
      .justifyContent(FlexAlign.Center).backgroundColor($r('app.color.raised_background')).borderRadius(ComponentMetrics.surfaceRadius)
  }
  @Builder private petSettings() {
    Column({ space: ComponentMetrics.spaceLg }) {
      Row({ space: ComponentMetrics.spaceMd }) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text('pet 小窗').fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(this.petLabel()).id('task-pet-status').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.petAvailable()) {
          Toggle({ type: ToggleType.Switch, isOn: this.pet.active }).id('task-pet-toggle')
            .selectedColor(this.accent).constraintSize({ minWidth: ComponentMetrics.touchSize, minHeight: ComponentMetrics.touchSize })
            .enabled(!this.pet.busy).accessibilityText('开启 pet 任务小窗').onChange((enabled: boolean): void => {
              if (enabled === this.pet.active || this.pet.busy) return;
              if (enabled) TaskPetRuntime.show(); else TaskPetRuntime.hide();
            })
        }
      }.width('100%')
      Text(this.petDescription()).fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
        .fontColor($r('app.color.text_secondary')).width('100%')
      if (this.petAvailable() && this.pet.active && this.snapshot.primary.taskId) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(this.snapshot.primary.title).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
            .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.snapshot.primary.label).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        }.width('100%').alignItems(HorizontalAlign.Start).padding(ComponentMetrics.spaceMd)
          .backgroundColor($r('app.color.component_surface')).borderRadius(ComponentMetrics.controlRadius)
      }
      if (this.pet.error) Text(this.pet.error).id('task-pet-error').fontSize(ComponentMetrics.typeCaption)
        .lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color')).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private petWindow() {
    if (this.sideBySide()) {
      Row({ space: ComponentMetrics.spaceXl }) {
        Column() { this.petPreview() }.layoutWeight(1)
        Column() { this.petSettings() }.width(304)
      }.width('100%').alignItems(VerticalAlign.Center)
    } else {
      Column({ space: ComponentMetrics.spaceXl }) { this.petPreview(); this.petSettings() }.width('100%')
    }
  }
  @Builder private stateHelp() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text('关于状态更新').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          WorkbenchIcon({ name: this.helpExpanded ? 'chevron-up' : 'chevron-down', iconSize: ComponentMetrics.iconInline })
        }
      }.id('task-surface-help').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText((this.helpExpanded ? '收起' : '展开') + '状态更新说明')
        .onClick((): void => { this.helpExpanded = !this.helpExpanded; })
      if (this.helpExpanded) {
        Text('点击卡片右上角刷新，可重新读取已连接会话的状态。连接不可用或 App 已结束时会提示待同步，打开会话恢复同步。手机助手仍受系统后台限制。')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      SettingsHeader({ title: '任务卡片与 pet', backVisible: this.rootBackVisible, onBack: this.onClose })
      Row() {
        this.tabButton('cards', '桌面卡片', 'layout')
        this.tabButton('pet', 'pet 小窗', 'agent')
      }.width(Math.min(360, this.contentWidth())).padding(ComponentMetrics.spaceXs)
        .backgroundColor($r('app.color.raised_background')).borderRadius(ComponentMetrics.controlRadius + ComponentMetrics.spaceXs)
        .margin({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl })
      Scroll(this.pageScroller) {
        Column({ space: ComponentMetrics.spaceLg }) {
          if (this.selectedTab === 'pet') this.petWindow()
          else this.desktopCard()
          this.stateHelp()
        }.width('100%').constraintSize({ maxWidth: 920 })
          .padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('task-surface-page').width('100%').height('100%').alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.app_background'))
  }
}
