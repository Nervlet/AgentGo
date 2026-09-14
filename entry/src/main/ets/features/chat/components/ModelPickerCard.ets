import { AgentAccountInfo, agentProviderLabel, agentThinkingLabel } from '../../../core/agent/AgentAccount';
import { AgentProviderModel } from '../../../core/agent/AgentProviderCatalog';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ModelPickerGroup, modelDisplayName, modelPickerGroups } from '../model/ModelPickerPresentation';

/** One anchored surface: effort controls and searchable models share navigation, never stacked dialogs. */
@Component
export struct ModelPickerCard {
  @Prop accounts: AgentAccountInfo[] = [];
  @Prop accountId: string = '';
  @Prop modelId: string = '';
  @Prop modelName: string = '';
  @Prop @Watch('resetPreview') thinkingLevel: string = 'off';
  @Prop @Watch('resetPreview') levels: string[] = [];
  @Prop selectionEnabled: boolean = true;
  @Prop availableHeight: number = 600;
  onSelectModel: (accountId: string, modelId: string) => void = () => {};
  onSelectThinking: (level: string) => void = () => {};
  onAccounts: () => void = () => {};
  onClose: () => void = () => {};
  @State private showModels: boolean = false;
  @State private query: string = '';
  @State private previewIndex: number = -1;

  aboutToAppear(): void { this.showModels = !this.modelName || this.levels.length === 0; }
  private resetPreview(): void { this.previewIndex = -1; }
  private selectedIndex(): number { return Math.max(0, this.levels.indexOf(this.thinkingLevel)); }
  private displayedIndex(): number { return this.previewIndex < 0 ? this.selectedIndex() : this.previewIndex; }
  private displayedLevel(): string { return this.levels[this.displayedIndex()] ?? this.thinkingLevel; }
  private providerLabel(): string {
    const account = this.accounts.find((item: AgentAccountInfo) => item.id === this.accountId);
    return account ? agentProviderLabel(account.provider) : '选择已配置的模型服务';
  }
  private groups(): ModelPickerGroup[] { return modelPickerGroups(this.accounts, this.query); }
  private modelListHeight(): number {
    const groups = this.groups();
    const contentHeight = groups.reduce((height: number, group: ModelPickerGroup) => height + 30 + group.models.length * 48, 0);
    return Math.min(Math.max(96, contentHeight), Math.max(96, Math.min(312, this.availableHeight - 224)));
  }
  private slide(value: number, mode: SliderChangeMode): void {
    if (!this.selectionEnabled || this.levels.length < 2) return;
    const index = Math.max(0, Math.min(this.levels.length - 1, Math.round(value)));
    this.previewIndex = index;
    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
      if (this.levels[index] !== this.thinkingLevel) this.onSelectThinking(this.levels[index]);
      this.resetPreview();
    }
  }
  private selectModel(accountId: string, modelId: string): void {
    if (!this.selectionEnabled) return;
    this.query = ''; this.showModels = false; this.resetPreview();
    if (accountId !== this.accountId || modelId !== this.modelId) this.onSelectModel(accountId, modelId);
  }

  @Builder
  private closeButton() {
    Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close', iconSize: 17 }) }
      .id('model-picker-close').width(44).height(44).padding(0).borderRadius(22)
      .backgroundColor(Color.Transparent).accessibilityText('关闭模型选择器').onClick(this.onClose)
  }

  @Builder
  private effortCard() {
    Row({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          WorkbenchIcon({ name: 'agent', iconSize: 22, color: $r('app.color.text_primary') })
          Column({ space: 3 }) {
            Text(modelDisplayName(this.modelName)).fontSize(16).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).maxLines(2).width('100%')
            Text(this.providerLabel()).fontSize(11).fontColor($r('app.color.text_muted')).maxLines(1).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          WorkbenchIcon({ name: 'chevron-right', iconSize: 16 })
        }.width('100%').padding({ top: 8, bottom: 8 })
      }.id('model-picker-models').layoutWeight(1).constraintSize({ minHeight: 56 }).padding({ left: 8, right: 0 })
        .backgroundColor(Color.Transparent).accessibilityText('切换模型，当前为' + modelDisplayName(this.modelName))
        .onClick(() => { this.showModels = true; this.query = ''; })
      this.closeButton()
    }.width('100%')
    if (this.levels.length > 1) {
      Column({ space: 0 }) {
        Row() {
          Text('推理强度').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Text(agentThinkingLabel(this.displayedLevel())).id('model-picker-effort-value').fontSize(18)
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        }.width('100%').height(30)
        Slider({ value: this.displayedIndex(), min: 0, max: this.levels.length - 1, step: 1, style: SliderStyle.OutSet })
          .id('model-picker-effort-slider').width('100%').height(44).trackThickness(8)
          .blockSize({ width: 24, height: 24 }).blockColor($r('app.color.text_primary'))
          .trackColor($r('app.color.selected_background')).selectedColor($r('app.color.text_secondary'))
          .showSteps(true).stepSize(4).stepColor($r('app.color.text_muted')).enabled(this.selectionEnabled)
          .accessibilityText('推理强度，当前' + agentThinkingLabel(this.displayedLevel()))
          .onChange((value: number, mode: SliderChangeMode) => this.slide(value, mode))
        Row() {
          ForEach(this.levels, (level: string, index: number) => {
            Text(agentThinkingLabel(level)).fontSize(11)
              .fontColor(index === this.displayedIndex() ? $r('app.color.text_primary') : $r('app.color.text_muted'))
              .layoutWeight(1).textAlign(index === 0 ? TextAlign.Start : index === this.levels.length - 1 ? TextAlign.End : TextAlign.Center)
          }, (level: string) => level)
        }.width('100%')
      }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 16 })
    } else {
      Text('此模型没有可调的推理档位').fontSize(12).fontColor($r('app.color.text_muted'))
        .width('100%').padding({ left: 12, right: 12, top: 8, bottom: 16 })
    }
    if (!this.selectionEnabled) {
      Text('当前任务结束后可切换').fontSize(11).fontColor($r('app.color.text_muted')).width('100%')
        .padding({ left: 12, right: 12, bottom: 10 })
    }
  }

  @Builder
  private modelRow(group: ModelPickerGroup, model: AgentProviderModel) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text(modelDisplayName(model.name)).fontSize(14).fontColor($r('app.color.text_primary'))
          .maxLines(2).layoutWeight(1).textAlign(TextAlign.Start)
        if (group.accountId === this.accountId && model.id === this.modelId) {
          WorkbenchIcon({ name: 'check', iconSize: 18, color: $r('app.color.text_primary') })
        }
      }.width('100%')
    }.id('agent-select-model-' + group.provider + '-' + model.id).width('100%').height(48)
      .padding({ left: 12, right: 12 }).borderRadius(8)
      .backgroundColor(group.accountId === this.accountId && model.id === this.modelId ? $r('app.color.selected_background') : Color.Transparent)
      .enabled(this.selectionEnabled).accessibilityText(group.label + '，' + model.id +
        (group.accountId === this.accountId && model.id === this.modelId ? '，已选中' : ''))
      .onClick(() => this.selectModel(group.accountId, model.id))
  }

  @Builder
  private modelsList() {
    Row() {
      if (this.modelName && this.levels.length > 0) {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 17 }) }
          .id('model-picker-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('返回推理设置').onClick(() => { this.showModels = false; this.query = ''; })
      }
      Text('选择模型').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .layoutWeight(1).padding({ left: this.modelName ? 0 : 12 })
      this.closeButton()
    }.width('100%')
    TextInput({ text: this.query, placeholder: '搜索模型或供应商' })
      .id('model-picker-search').height(44).width('100%').fontSize(13).fontColor($r('app.color.text_primary'))
      .placeholderColor($r('app.color.text_muted')).backgroundColor($r('app.color.raised_background')).borderRadius(10)
      .padding({ left: 12, right: 12 }).onChange((value: string) => { this.query = value; })
      .accessibilityText('搜索模型或供应商')
    Scroll() {
      Column({ space: 0 }) {
        ForEach(this.groups(), (group: ModelPickerGroup) => {
          Text(group.label).fontSize(11).fontColor($r('app.color.text_muted')).height(30).width('100%')
            .padding({ left: 12, right: 12 }).textAlign(TextAlign.Start)
          ForEach(group.models, (model: AgentProviderModel) => { this.modelRow(group, model) }, (model: AgentProviderModel) => model.id)
        }, (group: ModelPickerGroup) => group.accountId + ':' + group.models.map((model: AgentProviderModel) => model.id).join(','))
        if (this.groups().length === 0) {
          Text(this.accounts.length === 0 ? '先配置一个模型服务' : '没有匹配的模型')
            .fontSize(13).fontColor($r('app.color.text_muted')).width('100%').height(96).textAlign(TextAlign.Center)
        }
      }.width('100%')
    }.id('model-picker-list').width('100%').height(this.modelListHeight())
      .align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None)
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'settings', iconSize: 16 })
        Text('配置模型服务').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1).textAlign(TextAlign.Start)
        WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
      }.width('100%')
    }.id('agent-manage-accounts').width('100%').height(44).padding({ left: 12, right: 12 })
      .backgroundColor(Color.Transparent).accessibilityText('配置模型服务').onClick(this.onAccounts)
  }

  build() {
    Column({ space: 0 }) {
      if (this.showModels) this.modelsList()
      else this.effortCard()
    }.id('model-picker-card').width('100%').padding(8).borderRadius(20)
      .border({ width: 0.5, color: $r('app.color.divider_color') })
      .backgroundColor($r('app.color.panel_background'))
  }
}
