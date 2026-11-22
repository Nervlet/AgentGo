import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { localized } from '../../../shared/i18n/Localization';
import { AgentAccountInfo, agentThinkingLabel } from '../../../core/agent/AgentAccount';
import { AgentProviderModel } from '../../../core/agent/AgentProviderCatalog';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ProviderIcon } from '../../../shared/components/ProviderIcon';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { ModelPickerGroup, modelDisplayName, modelPickerGroups } from '../model/ModelPickerPresentation';

/** One persistent surface keeps search, model selection and effort together across window changes. */
@Component
export struct ModelPickerCard {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  private thinkingLabel(level: string): string { this.appLanguageRevision; return agentThinkingLabel(level); }

  @Prop accounts: AgentAccountInfo[] = [];
  @Prop accountId: string = '';
  @Prop modelId: string = '';
  @Prop modelName: string = '';
  @Prop thinkingLevel: string = 'off';
  @Prop fastMode: boolean = false;
  @Prop fastModeAvailable: boolean = false;
  @Prop levels: string[] = [];
  @Prop selectionEnabled: boolean = true;
  @Prop isDefault: boolean = false;
  @Prop errorMessage: string = '';
  onSetDefault: () => void = () => {};
  @State private defaultError: boolean = false;
  @Prop availableHeight: number = 600;
  @Prop availableWidth: number = 360;
  @Prop @Watch('onVisibleChanged') visible: boolean = false;
  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  onSelectModel: (accountId: string, modelId: string) => void = () => {};
  onSelectThinking: (level: string) => void = () => {};
  onSelectFastMode: (enabled: boolean) => void = () => {};
  onAccounts: () => void = () => {};
  onClose: () => void = () => {};
  @State private query: string = '';
  private listScroller: Scroller = new Scroller();
  private panelScroller: Scroller = new Scroller();
  private labelWidths: Map<string, number> = new Map<string, number>();

  private onVisibleChanged(): void {
    if (!this.visible) return;
    this.query = '';
    this.listScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.panelScroller.scrollTo({ xOffset: 0, yOffset: 0 });
  }
  private modelLabel(name: string): string { this.appLanguageRevision; return modelDisplayName(name); }
  private groups(): ModelPickerGroup[] { this.appLanguageRevision; return modelPickerGroups(this.accounts, this.query); }
  private selected(group: ModelPickerGroup, model: AgentProviderModel): boolean {
    return group.accountId === this.accountId && model.id === this.modelId;
  }
  private modelRowHeight(model: AgentProviderModel): number {
    this.appLanguageRevision;
    const scale = this.appearance.fontSize / 14;
    const label = modelDisplayName(model.name);
    const key = this.appearance.fontSize + ':' + label;
    let width = this.labelWidths.get(key);
    if (width === undefined) {
      const context = this.getUIContext();
      width = context.px2vp(Number(context.getMeasureUtils().measureTextSize({ textContent: label, fontSize: '14fp', fontWeight: 500 }).width) || 0);
      if (this.labelWidths.size > 1000) this.labelWidths.clear();
      this.labelWidths.set(key, width);
    }
    const lines = Math.min(2, Math.max(1, Math.ceil(width / Math.max(40, this.availableWidth - 68))));
    return Math.max(44, Math.ceil(lines * 20 * scale + 16));
  }
  private panelMaxHeight(): number { return Math.max(120, this.availableHeight - 100); }
  private modelListHeight(): number {
    const content = this.groups().reduce((height: number, group: ModelPickerGroup): number =>
      height + 32 + group.models.reduce((sum: number, model: AgentProviderModel): number => sum + this.modelRowHeight(model), 0), 0);
    const effort = this.modelId ? (this.levels.length > 1 ? 80 : 34) : 0;
    const chrome = 16 + 44 + 48 + 44 + effort + (this.fastModeAvailable ? 92 : 0) + (this.selectionEnabled ? 0 : 24);
    return Math.min(Math.max(64, content), Math.max(48, Math.min(300, this.panelMaxHeight() - chrome)));
  }
  private effortWidth(): number { return Math.max(this.availableWidth - 28, this.levels.length * 46 + 2); }
  private chooseThinking(level: string): void {
    if (this.selectionEnabled && this.levels.length > 1 && this.levels.includes(level) && level !== this.thinkingLevel)
      this.onSelectThinking(level);
  }
  private selectModel(accountId: string, modelId: string): void {
    if (!this.selectionEnabled || (accountId === this.accountId && modelId === this.modelId)) return;
    const group = this.groups().find((item: ModelPickerGroup) => item.accountId === accountId);
    if (group?.models.some((model: AgentProviderModel) => model.id === modelId)) this.onSelectModel(accountId, modelId);
  }

  @Builder private header() {
    Row() {
      Text($r('app.string.chat_choose_model')).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .layoutWeight(1).padding({ left: 6 })
      IconButton({ buttonId: 'model-picker-close', icon: 'close', label: this.localized($r('app.string.chat_close_model_picker')),
        onAction: () => this.onClose() })
    }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
  }

  @Builder private effortControls() {
    if (this.modelId) {
      Column({ space: 0 }) {
        Row({ space: 8 }) {
          Text($r('app.string.chat_reasoning_effort')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          Text(this.levels.length > 1 ? this.modelLabel(this.modelName) : this.localized($r('app.string.chat_no_adjustment_needed_for_this_model')))
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).layoutWeight(1).textAlign(TextAlign.End)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').constraintSize({ minHeight: 24 })
        if (this.levels.length > 1) {
          Scroll() {
            Row({ space: 2 }) {
              ForEach(this.levels, (level: string) => {
                Button({ type: ButtonType.Normal }) {
                  Text(this.thinkingLabel(level)).fontSize(ComponentMetrics.typeCaption).maxLines(1)
                    .fontWeight(level === this.thinkingLevel ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(level === this.thinkingLevel ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
                }.id('model-picker-effort-' + level).height(44).layoutWeight(1).padding(0)
                  .backgroundColor(level === this.thinkingLevel ? $r('app.color.component_highlight') : Color.Transparent)
                  .border({ radius: ComponentMetrics.controlRadius, width: level === this.thinkingLevel ? 0.5 : 0,
                    color: $r('app.color.component_border') }).enabled(this.selectionEnabled)
                  .accessibilityText(this.thinkingLabel(level) + (level === this.thinkingLevel ? this.localized($r('app.string.chat_selected')) : ''))
                  .onClick(() => this.chooseThinking(level))
              }, (level: string) => level)
            }.width(this.effortWidth()).height(48).padding(2).borderRadius(ComponentMetrics.controlRadius + 2)
              .backgroundColor($r('app.color.component_inset'))
          }.id('model-picker-effort-options').width('100%').height(48)
            .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
        }
      }.width('100%').padding({ left: 6, right: 6, top: 4, bottom: 4 })
        .border({ width: { top: 0.5 }, color: $r('app.color.component_border') })
    }
    if (!this.selectionEnabled) {
      Text($r('app.string.chat_available_after_the_current_task_finishes_237')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).width('100%').constraintSize({ minHeight: 24 }).padding({ left: 6 })
    }
  }

  @Builder private fastModeControls() {
    if (this.fastModeAvailable) {
      Column({ space: 0 }) {
        Row({ space: 12 }) {
          Text($r('app.string.chat_fast_mode')).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.fastMode }).id('model-picker-fast-mode')
            .constraintSize({ minWidth: 44, minHeight: 44 }).enabled(this.selectionEnabled)
            .accessibilityText(this.localized($r('app.string.chat_fast_mode')))
            .onChange((enabled: boolean) => {
              if (this.selectionEnabled && enabled !== this.fastMode) this.onSelectFastMode(enabled);
            })
        }.width('100%').constraintSize({ minHeight: 44 })
        Text($r('app.string.chat_fast_mode_description')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
          .width('100%').padding({ bottom: 8 })
      }.width('100%').padding({ left: 6, right: 6 })
        .border({ width: { top: 0.5 }, color: $r('app.color.component_border') })
    }
  }

  @Builder private modelRow(group: ModelPickerGroup, model: AgentProviderModel) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text(this.modelLabel(model.name)).fontSize(ComponentMetrics.typeBody).lineHeight(20)
          .fontColor($r('app.color.text_primary'))
          .fontWeight(this.selected(group, model) ? FontWeight.Medium : FontWeight.Normal)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).textAlign(TextAlign.Start)
        Stack() {
          if (this.selected(group, model)) WorkbenchIcon({ name: 'check', iconSize: 16, color: this.accent })
        }.width(18).height(18)
      }.width('100%')
    }.id('agent-select-model-' + group.provider + '-' + model.id).width('100%').height(this.modelRowHeight(model))
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .border({ radius: ComponentMetrics.controlRadius, width: this.selected(group, model) ? 0.5 : 0,
        color: $r('app.color.component_border') })
      .backgroundColor(this.selected(group, model) ? $r('app.color.component_highlight') : Color.Transparent)
      .enabled(this.selectionEnabled).accessibilityText(group.label + ', ' + model.id + (this.selected(group, model) ? this.localized($r('app.string.chat_selected')) : ''))
      .onClick(() => this.selectModel(group.accountId, model.id))
  }

  @Builder private modelsList() {
    Scroll(this.listScroller) {
      Column({ space: 0 }) {
        ForEach(this.groups(), (group: ModelPickerGroup) => {
          Row({ space: 6 }) {
            ProviderIcon({ provider: group.provider, iconSize: 16, compact: true })
            Text(group.label).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          }.constraintSize({ minHeight: 32 }).width('100%').padding({ left: 8, right: 8 })
          ForEach(group.models, (model: AgentProviderModel) => { this.modelRow(group, model) }, (model: AgentProviderModel) => model.id)
        }, (group: ModelPickerGroup) => group.accountId + ':' + group.models.map((model: AgentProviderModel) => model.id).join(','))
        if (this.groups().length === 0) {
          Text(this.accounts.length === 0 ? this.localized($r('app.string.chat_configure_a_model_provider_first')) : this.localized($r('app.string.chat_no_matching_models')))
            .fontSize(13).fontColor($r('app.color.text_muted')).width('100%').constraintSize({ minHeight: 64 }).textAlign(TextAlign.Center)
        }
      }.width('100%')
    }.id('model-picker-list').width('100%').height(this.modelListHeight())
      .align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None)
  }

  @Builder private serviceLink() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'settings', iconSize: 15 })
        Text($r('app.string.chat_configure_model_providers')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1).textAlign(TextAlign.Start)
        WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
      }.width('100%')
    }.id('agent-manage-accounts').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ left: 8, right: 8 })
      .backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius).accessibilityText(this.localized($r('app.string.chat_configure_model_providers'))).onClick(this.onAccounts)
  }

  build() {
    Scroll(this.panelScroller) {
      Column({ space: 0 }) {
        this.header()
        Row({ space: 8 }) {
          WorkbenchIcon({ name: 'search', iconSize: 16, color: $r('app.color.text_muted') })
          TextInput({ text: this.query, placeholder: this.localized($r('app.string.chat_search_models_or_providers')) })
            .id('model-picker-search').height(44).layoutWeight(1).fontSize(13).fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_muted')).backgroundColor(Color.Transparent)
            .padding({ left: 0, right: 4 }).borderRadius(ComponentMetrics.controlRadius)
            .onChange((value: string) => { this.query = value; this.listScroller.scrollTo({ xOffset: 0, yOffset: 0 }); })
            .accessibilityText(this.localized($r('app.string.chat_search_models_or_providers')))
        }.width('100%').height(44).padding({ left: 12, right: 4 }).margin({ bottom: 4 })
          .border({ radius: ComponentMetrics.controlRadius, width: 0.5, color: $r('app.color.component_border') })
          .backgroundColor($r('app.color.component_inset'))
        this.modelsList()
        this.effortControls()
        this.fastModeControls()
        if (this.errorMessage) FormFeedback({ message: this.errorMessage, error: true })
        if (this.defaultError) FormFeedback({ message: this.localized($r('app.string.chat_default_model_failed')), error: true })
        FormAction({ actionId: 'model-picker-default', quiet: true, icon: this.isDefault ? 'check' : '',
          label: this.localized(this.isDefault ? $r('app.string.chat_default_model') : $r('app.string.chat_set_default_model')),
          available: !!this.accountId && !!this.modelId && !this.isDefault,
          onAction: () => { this.defaultError = false; try { this.onSetDefault(); } catch (_) { this.defaultError = true; } } })
        this.serviceLink()
      }.width('100%').padding(8)
    }.id('model-picker-card').width('100%').constraintSize({ maxHeight: this.panelMaxHeight() })
      .align(Alignment.TopStart).scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      .border({ width: 0.5, color: $r('app.color.component_border'), radius: ComponentMetrics.popupRadius })
      .borderRadius(ComponentMetrics.popupRadius).clip(true).backgroundColor($r('app.color.component_surface'))
      .shadow({ radius: 20, color: $r('app.color.component_shadow'), offsetY: 6 })
  }
}
