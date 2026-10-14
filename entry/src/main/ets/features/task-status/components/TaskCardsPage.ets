import { localized } from '../../../shared/i18n/Localization';
import { common, Want } from '@kit.AbilityKit';
import { AddFormMenuItem } from '@kit.ArkUI';
import { formBindingData, formInfo, formProvider } from '@kit.FormKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { TaskSurfaceRuntime } from '../../../app/TaskSurfaceRuntime';
import { TaskSurfaceSnapshot, emptyTaskSurface, taskSurfaceFormData, TaskCardSettings, taskCardListLabel,
  TaskCardDraft, TaskSurfaceFormData, TaskSurfaceFormBinding } from '../../../core/application/TaskSurfaceModels';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SettingsHeader } from '../../settings/components/SettingsHeader';
import { TaskCardContent } from './TaskCardContent';

@Component
export struct TaskCardsPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop rootBackVisible: boolean = false;
  @Prop viewportWidth: number = 400;
  @StorageLink('taskSurfaceSnapshot') @Watch('reloadCards') private snapshot: TaskSurfaceSnapshot = emptyTaskSurface();
  @StorageLink('taskSurfaceCardDraft') private draft: TaskCardDraft = { formId: '', list: 'recent', error: '' };
  @StorageLink('taskSurfaceEditingFormId') @Watch('editRequested') private editingFormId: string = '';
  @StorageLink('taskSurfacePreviewDimension') private previewDimension: number = 2;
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
    if (card) { this.selectCard(card.formId); }
    else this.cardError = this.localized($r('app.string.workspace_this_card_was_removed_select_another'));
  }
  private selectCard(id: string): void {
    const card = this.cards.find(item => item.formId === id);
    this.draft = { formId: id, list: card?.list ?? 'recent', error: '' };
    this.cardFeedback = ''; this.cardError = '';
  }
  private cardOptions(): SelectOption[] {
    const options: SelectOption[] = [{ value: this.localized($r('app.string.workspace_add_new_card')) }];
    return options.concat(this.cards.map((card: TaskCardSettings, index: number): SelectOption =>
      ({ value: this.localized($r('app.string.workspace_card_option'), card.dimension === 3 ? this.localized($r('app.string.workspace_wide_card_2')) : this.localized($r('app.string.workspace_small_card_2')), (index + 1), taskCardListLabel(card.list)) })));
  }
  private cardIndex(): number { return this.cards.findIndex(item => item.formId === this.draft.formId) + 1; }
  private cardLabel(): string { return this.cardOptions()[this.cardIndex()].value as string; }
  private contentIndex(): number { return this.draft.list === 'pinned' ? 0 : 1; }
  private contentLabel(): string { return taskCardListLabel(this.draft.list); }
  private saveContent(): void {
    this.cardFeedback = ''; this.cardError = '';
    try {
      TaskSurfaceRuntime.setList(this.draft.formId, this.draft.list);
      this.draft = { formId: this.draft.formId, list: this.draft.list, error: '' };
      this.reloadCards(); this.cardFeedback = this.localized($r('app.string.workspace_card_content_saved'));
    } catch (cause) {
      const error = cause as Error;
      this.draft = { formId: this.draft.formId, list: this.draft.list, error: error.message || this.localized($r('app.string.workspace_settings_not_saved_try_again')) };
    }
  }
  private dimension(): number {
    return this.cards.find(card => card.formId === this.draft.formId)?.dimension ?? this.previewDimension;
  }
  private preview(): TaskSurfaceFormData {
    return taskSurfaceFormData(this.snapshot, Date.now(), this.dimension(), this.draft.list, this.draft.formId);
  }
  private contentWidth(): number { return Math.max(220, this.viewportWidth - ComponentMetrics.pageInset * 2); }
  private sideBySide(): boolean { return this.contentWidth() >= 640; }
  private previewWidth(): number {
    const paneWidth = this.sideBySide() ? this.contentWidth() * 0.55 - ComponentMetrics.spaceXl : this.contentWidth();
    return this.dimension() === 3 ? Math.min(340, paneWidth - ComponentMetrics.spaceXl * 2) : 172;
  }
  private selectContent(index: number): void {
    this.draft = { formId: this.draft.formId, list: index === 0 ? 'pinned' : 'recent', error: '' };
    if (this.draft.formId) this.saveContent();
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
      this.cardError = this.localized($r('app.string.workspace_could_not_open_card_management_retry_or_touch'));
    }
  }
  @Builder private cardMenu() {
    Menu() {
      AddFormMenuItem(this.cardWant(), 'task-card-preview', {
        formBindingData: formBindingData.createFormBindingData({ card: this.preview() } as TaskSurfaceFormBinding),
        style: { options: { content: this.localized($r('app.string.workspace_add_to_home_screen')) } },
        callback: (error: BusinessError, id: string): void => {
          if (error && error.code !== 0) {
            hilog.warn(0x0000, 'AgentGoTaskSurface', 'Task card publication failed: %{public}d', error.code);
            this.cardError = this.localized($r('app.string.workspace_card_not_added_retry_or_touch_and_hold')); this.cardFeedback = '';
          }
          else if (id) { this.cardFeedback = this.localized($r('app.string.workspace_home_screen_card_added')); this.cardError = ''; TaskSurfaceRuntime.refresh(); }
        }
      })
    }
  }
  @Builder private addCardButton() {
    if (this.useCardManager) {
      Button($r('app.string.workspace_add_to_home_screen'), { type: ButtonType.Normal }).id('task-card-add').height(ComponentMetrics.touchSize).width('100%')
        .fontSize(ComponentMetrics.typeBody).borderRadius(ComponentMetrics.controlRadius).backgroundColor(this.accent).fontColor(this.accentContent)
        .accessibilityText($r('app.string.workspace_add_task_status_card_to_home_screen')).onClick((): void => { this.openCardManager(); })
    } else {
      Button($r('app.string.workspace_add_to_home_screen'), { type: ButtonType.Normal }).id('task-card-add').height(ComponentMetrics.touchSize).width('100%')
        .fontSize(ComponentMetrics.typeBody).borderRadius(ComponentMetrics.controlRadius).backgroundColor(this.accent).fontColor(this.accentContent)
        .accessibilityText($r('app.string.workspace_add_task_status_card_to_home_screen')).bindMenu(this.cardMenu)
    }
  }
  @Builder private contentOption(index: number, title: string, icon: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        WorkbenchIcon({ name: icon, iconSize: ComponentMetrics.iconInline,
          color: this.contentIndex() === index ? this.accent : $r('app.color.text_secondary') })
        Text(title).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium)
          .fontColor(this.contentIndex() === index ? this.accent : $r('app.color.text_secondary')).maxLines(2)
      }.padding(ComponentMetrics.spaceSm)
    }.id('task-card-content-' + index).layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding(0).borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(this.contentIndex() === index ? this.accentBackground : Color.Transparent)
      .accessibilityText(this.contentIndex() === index ? this.localized($r('app.string.workspace_selected_label'), title) : title)
      .onClick((): void => this.selectContent(index))
  }
  @Builder private sizeOption(dimension: number, title: string, caption: string) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: ComponentMetrics.spaceMd }) {
        Row() {
          Row().width(dimension === 3 ? 54 : 30).height(30).borderRadius(5)
            .border({ width: 1.5, color: this.previewDimension === dimension ? this.accent : $r('app.color.text_muted') })
        }.height(36).justifyContent(FlexAlign.Center)
        Text(title + ' · ' + caption).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium)
          .fontColor(this.previewDimension === dimension ? this.accent : $r('app.color.text_secondary')).maxLines(2)
      }.width('100%').padding(ComponentMetrics.spaceLg)
    }.id('task-card-size-' + dimension).layoutWeight(1).padding(0).borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(this.previewDimension === dimension ? this.accentBackground : Color.Transparent)
      .border({ width: 1, color: this.previewDimension === dimension ? this.accent : $r('app.color.settings_divider') })
      .accessibilityText(this.previewDimension === dimension ? this.localized($r('app.string.workspace_selected_card_size'), title, caption) : this.localized($r('app.string.workspace_card_size_accessibility'), title, caption))
      .onClick((): void => { this.previewDimension = dimension; })
  }
  @Builder private cardPreview() {
    Column({ space: ComponentMetrics.spaceXl }) {
      Text($r('app.string.workspace_home_screen_preview')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      Column() { TaskCardContent({ data: this.preview() }) }
        .id('task-card-preview').width(this.previewWidth()).height(172).borderRadius(ComponentMetrics.surfaceRadius)
        .border({ width: 0.5, color: $r('app.color.component_border') }).clip(true)
        .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
      Text(this.contentLabel() + ' · ' + (this.dimension() === 3 ? '2 × 4' : '2 × 2'))
        .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
    }.width('100%').constraintSize({ minHeight: this.sideBySide() ? 356 : 296 })
      .padding(ComponentMetrics.spaceXl).justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.component_inset')).borderRadius(ComponentMetrics.surfaceRadius)
  }
  @Builder private cardSettings() {
    Column({ space: ComponentMetrics.spaceXl }) {
      if (this.cards.length > 0) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text($r('app.string.workspace_configure_card')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          Select(this.cardOptions()).id('task-card-selector').selected(this.cardIndex()).value(this.cardLabel())
            .width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
            .font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary'))
            .backgroundColor($r('app.color.component_inset')).borderRadius(ComponentMetrics.controlRadius)
            .accessibilityText($r('app.string.workspace_select_a_home_screen_card_to_configure')).onSelect((index: number): void => {
              this.selectCard(index > 0 ? this.cards[index - 1].formId : '');
            })
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      Column({ space: ComponentMetrics.spaceMd }) {
        Text($r('app.string.workspace_content')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        Row({ space: ComponentMetrics.spaceXs }) {
          this.contentOption(1, this.localized($r('app.string.workspace_recent_sessions')), 'history')
          this.contentOption(0, this.localized($r('app.string.workspace_pinned')), 'pin')
        }.width('100%').padding(ComponentMetrics.spaceXs)
          .border({ width: 0.5, color: $r('app.color.settings_divider') }).borderRadius(ComponentMetrics.controlRadius)
      }.width('100%').alignItems(HorizontalAlign.Start)
      if (!this.draft.formId) {
        Column({ space: ComponentMetrics.spaceMd }) {
          Text($r('app.string.workspace_card_size')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          Row({ space: ComponentMetrics.spaceMd }) {
            this.sizeOption(2, this.localized($r('app.string.workspace_small')), '2 × 2')
            this.sizeOption(3, this.localized($r('app.string.workspace_wide')), '2 × 4')
          }.width('100%')
        }.width('100%').alignItems(HorizontalAlign.Start)
        this.addCardButton()
      }
      if (this.draft.error) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text(this.draft.error).id('task-card-save-error').fontSize(ComponentMetrics.typeCaption)
            .lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color')).layoutWeight(1)
          Button($r('app.string.workspace_retry'), { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).fontSize(ComponentMetrics.typeBody)
            .fontColor(this.accent).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
            .onClick((): void => this.saveContent())
        }.width('100%')
      }
      if (this.cardFeedback) Text(this.cardFeedback).fontSize(ComponentMetrics.typeCaption)
        .fontColor($r('app.color.text_secondary')).width('100%')
      if (this.cardError) Text(this.cardError).fontSize(ComponentMetrics.typeCaption)
        .lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color')).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private stateHelp() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text($r('app.string.workspace_how_cards_update')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          WorkbenchIcon({ name: this.helpExpanded ? 'chevron-up' : 'chevron-down', iconSize: ComponentMetrics.iconInline })
        }.width('100%')
      }.id('task-card-help').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.workspace_card_help_accessibility'), this.helpExpanded ? this.localized($r('app.string.workspace_collapse')) : this.localized($r('app.string.workspace_expand'))))
        .onClick((): void => { this.helpExpanded = !this.helpExpanded; })
      if (this.helpExpanded) {
        Text($r('app.string.workspace_list_order_matches_the_app_tap_a_card'))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      }
    }.width('100%').padding({ top: ComponentMetrics.spaceMd })
      .border({ width: { top: 0.5 }, color: $r('app.color.settings_divider') }).alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      SettingsHeader({ title: this.localized($r('app.string.workspace_task_cards')), description: this.localized($r('app.string.workspace_view_recent_or_pinned_sessions_on_your_home')), backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll(this.pageScroller) {
        Column({ space: ComponentMetrics.spaceXl }) {
          Flex({ direction: this.sideBySide() ? FlexDirection.Row : FlexDirection.Column, alignItems: ItemAlign.Start }) {
            Column() { this.cardPreview() }.width(this.sideBySide() ? '55%' : '100%').flexShrink(0)
              .padding({ right: this.sideBySide() ? ComponentMetrics.spaceXl : 0, bottom: this.sideBySide() ? 0 : ComponentMetrics.spaceXl })
            Column() { this.cardSettings() }.width(this.sideBySide() ? '45%' : '100%').flexShrink(0)
          }.width('100%')
          this.stateHelp()
        }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('task-cards-page').width('100%').height('100%').alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.settings_background'))
  }
}
