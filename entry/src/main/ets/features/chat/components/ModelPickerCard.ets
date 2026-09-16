import { AgentAccountInfo, agentThinkingLabel } from '../../../core/agent/AgentAccount';
import { AgentProviderModel } from '../../../core/agent/AgentProviderCatalog';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ProviderIcon } from '../../../shared/components/ProviderIcon';
import { AppAppearance, defaultAppAppearance } from '../../settings/model/AppAppearance';
import { ModelPickerGroup, modelDisplayName, modelPickerGroups } from '../model/ModelPickerPresentation';

/** One persistent surface keeps search, model selection and effort together across window changes. */
@Component
export struct ModelPickerCard {
  @Prop accounts: AgentAccountInfo[] = [];
  @Prop accountId: string = '';
  @Prop modelId: string = '';
  @Prop modelName: string = '';
  @Prop thinkingLevel: string = 'off';
  @Prop levels: string[] = [];
  @Prop selectionEnabled: boolean = true;
  @Prop availableHeight: number = 600;
  @Prop availableWidth: number = 360;
  @Prop @Watch('onVisibleChanged') visible: boolean = false;
  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @StorageProp('appAccentBackground') private accentBackground: string = '#EAF0FF';
  onSelectModel: (accountId: string, modelId: string) => void = () => {};
  onSelectThinking: (level: string) => void = () => {};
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
  private groups(): ModelPickerGroup[] { return modelPickerGroups(this.accounts, this.query); }
  private selected(group: ModelPickerGroup, model: AgentProviderModel): boolean {
    return group.accountId === this.accountId && model.id === this.modelId;
  }
  private modelRowHeight(model: AgentProviderModel): number {
    const scale = this.appearance.fontSize / 14;
    const label = modelDisplayName(model.name), key = this.appearance.fontSize + ':' + label;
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
    const chrome = 16 + 44 + 48 + 44 + effort + (this.selectionEnabled ? 0 : 24);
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
      Text('选择模型').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .layoutWeight(1).padding({ left: 8 })
      Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close', iconSize: 16 }) }
        .id('model-picker-close').width(44).height(44).padding(0).borderRadius(22)
        .backgroundColor(Color.Transparent).accessibilityText('关闭模型选择器').onClick(this.onClose)
    }.width('100%').height(44)
  }

  @Builder private effortControls() {
    if (this.modelId) {
      Column({ space: 0 }) {
        Row({ space: 8 }) {
          Text('思考强度').fontSize(12).fontColor($r('app.color.text_secondary'))
          Text(this.levels.length > 1 ? modelDisplayName(this.modelName) : '此模型无需调整')
            .fontSize(11).fontColor($r('app.color.text_muted')).layoutWeight(1).textAlign(TextAlign.End)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').height(24)
        if (this.levels.length > 1) {
          Scroll() {
            Row({ space: 2 }) {
              ForEach(this.levels, (level: string) => {
                Button({ type: ButtonType.Normal }) {
                  Text(agentThinkingLabel(level)).fontSize(12).maxLines(1)
                    .fontWeight(level === this.thinkingLevel ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(level === this.thinkingLevel ? this.accent : $r('app.color.text_secondary'))
                }.id('model-picker-effort-' + level).height(44).layoutWeight(1).padding(0)
                  .backgroundColor(level === this.thinkingLevel ? this.accentBackground : Color.Transparent)
                  .border({ radius: 8, width: 0 }).enabled(this.selectionEnabled)
                  .accessibilityText(agentThinkingLabel(level) + (level === this.thinkingLevel ? '，已选中' : ''))
                  .onClick(() => this.chooseThinking(level))
              }, (level: string) => level)
            }.width(this.effortWidth()).height(48).padding(2).borderRadius(10)
              .backgroundColor($r('app.color.raised_background'))
          }.id('model-picker-effort-options').width('100%').height(48)
            .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
        }
      }.width('100%').padding({ left: 6, right: 6, top: 4, bottom: 4 })
        .border({ width: { top: 0.5 }, color: $r('app.color.divider_color') })
    }
    if (!this.selectionEnabled) {
      Text('当前任务结束后可切换').fontSize(11).fontColor($r('app.color.text_muted')).width('100%').height(24).padding({ left: 6 })
    }
  }

  @Builder private modelRow(group: ModelPickerGroup, model: AgentProviderModel) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text(modelDisplayName(model.name)).fontSize(14).lineHeight(20)
          .fontColor(this.selected(group, model) ? this.accent : $r('app.color.text_primary'))
          .fontWeight(this.selected(group, model) ? FontWeight.Medium : FontWeight.Normal)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1).textAlign(TextAlign.Start)
        Stack() {
          if (this.selected(group, model)) WorkbenchIcon({ name: 'check', iconSize: 16, color: this.accent })
        }.width(18).height(18)
      }.width('100%')
    }.id('agent-select-model-' + group.provider + '-' + model.id).width('100%').height(this.modelRowHeight(model))
      .padding({ left: 12, right: 12, top: 8, bottom: 8 }).border({ radius: 10, width: 0 })
      .backgroundColor(this.selected(group, model) ? this.accentBackground : Color.Transparent)
      .enabled(this.selectionEnabled).accessibilityText(group.label + '，' + model.id + (this.selected(group, model) ? '，已选中' : ''))
      .onClick(() => this.selectModel(group.accountId, model.id))
  }

  @Builder private modelsList() {
    Scroll(this.listScroller) {
      Column({ space: 0 }) {
        ForEach(this.groups(), (group: ModelPickerGroup) => {
          Row({ space: 6 }) {
            ProviderIcon({ provider: group.provider, iconSize: 16, compact: true })
            Text(group.label).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
          }.height(32).width('100%').padding({ left: 8, right: 8 })
          ForEach(group.models, (model: AgentProviderModel) => { this.modelRow(group, model) }, (model: AgentProviderModel) => model.id)
        }, (group: ModelPickerGroup) => group.accountId + ':' + group.models.map((model: AgentProviderModel) => model.id).join(','))
        if (this.groups().length === 0) {
          Text(this.accounts.length === 0 ? '先配置一个模型服务' : '没有匹配的模型')
            .fontSize(13).fontColor($r('app.color.text_muted')).width('100%').height(64).textAlign(TextAlign.Center)
        }
      }.width('100%')
    }.id('model-picker-list').width('100%').height(this.modelListHeight())
      .align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None)
  }

  @Builder private serviceLink() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'settings', iconSize: 15 })
        Text('配置模型服务').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1).textAlign(TextAlign.Start)
        WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
      }.width('100%')
    }.id('agent-manage-accounts').width('100%').height(44).padding({ left: 8, right: 8 })
      .backgroundColor(Color.Transparent).accessibilityText('配置模型服务').onClick(this.onAccounts)
  }

  build() {
    Scroll(this.panelScroller) {
      Column({ space: 0 }) {
        this.header()
        TextInput({ text: this.query, placeholder: '搜索模型或服务' })
          .id('model-picker-search').height(44).width('100%').fontSize(13).fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_muted')).backgroundColor($r('app.color.raised_background')).borderRadius(10)
          .padding({ left: 12, right: 12 }).margin({ bottom: 4 })
          .onChange((value: string) => { this.query = value; this.listScroller.scrollTo({ xOffset: 0, yOffset: 0 }); })
          .accessibilityText('搜索模型或服务')
        this.modelsList()
        this.effortControls()
        this.serviceLink()
      }.width('100%').padding(8)
    }.id('model-picker-card').width('100%').constraintSize({ maxHeight: this.panelMaxHeight() })
      .align(Alignment.TopStart).scrollBar(BarState.Off).edgeEffect(EdgeEffect.None)
      .border({ width: 0.5, color: $r('app.color.divider_color'), radius: 16 }).borderRadius(16).clip(true)
      .backgroundColor($r('app.color.panel_background'))
  }
}
