import { AgentActivity, AgentUsage } from '../../../core/agent/AgentProtocol';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { activityLabel, contextLabel, contextPercent, contextProgress, costLabel, sessionPanelNarrow,
  sessionPanelScrollHeight, sessionPanelWidth, tokenLabel } from '../model/ConversationSessionPresentation';

@Component
export struct ConversationSessionControl {
  @Prop taskId: string = '';
  @Prop usage: AgentUsage | undefined = undefined;
  @Prop activity: AgentActivity | undefined = undefined;
  @Prop supported: boolean = false;
  @Prop connected: boolean = false;
  @Prop busy: boolean = false;
  @Prop running: boolean = false;
  @Prop canCompact: boolean = false;
  @Prop availableWidth: number = 340;
  @Prop availableHeight: number = 600;
  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @State private opened: boolean = false;
  private detailScroller: Scroller = new Scroller();
  onCompact: () => void = () => {};

  private narrow(): boolean { return sessionPanelNarrow(this.availableWidth); }
  private percent(): string {
    const value = contextPercent(this.usage);
    return value === undefined ? '—' : String(Math.round(value));
  }
  private available(): boolean { return contextPercent(this.usage) !== undefined; }
  private usageHint(): string {
    if (this.available()) return '来自模型最近一次返回的上下文估算';
    if (!this.connected) return '连接后同步上下文用量';
    if (!this.supported) return '当前 Agent 暂不提供用量统计';
    return '发送消息后，将在这里显示上下文用量';
  }
  private stackedUsage(): boolean { return sessionPanelWidth(this.availableWidth) < 340 * this.appearance.fontSize / 14; }
  private compactEnabled(): boolean {
    return this.connected && !this.busy && !this.running && this.activity?.type !== 'compacting';
  }
  @Builder private stat(label: string, value: string) {
    Column({ space: 5 }) {
      Text(label).fontSize(11).fontColor($r('app.color.text_secondary'))
      Text(value).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }
  @Builder private details() {
    Column() {
      if (this.narrow()) {
        Row().width(30).height(3).borderRadius(2).backgroundColor($r('app.color.divider_color')).margin({ top: 9, bottom: 2 })
      }
      Row() {
        Text('上下文').fontSize(16).fontWeight(FontWeight.Medium).layoutWeight(1).fontColor($r('app.color.text_primary'))
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          WorkbenchIcon({ name: 'close', iconSize: 18 })
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
          .accessibilityText('关闭上下文详情').onClick(() => this.opened = false)
      }.width('100%').margin({ top: this.narrow() ? 0 : 4, bottom: 8 })
      Scroll(this.detailScroller) {
        Column({ space: 0 }) {
          Row({ space: 4 }) {
            Text(this.percent()).fontSize(36).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Text(this.available() ? '% 已用' : '等待统计').fontSize(12).fontColor($r('app.color.text_secondary'))
              .margin({ top: 15 })
            if (!this.stackedUsage()) {
              Blank()
              Text(tokenLabel(this.usage?.contextUsage?.tokens) + ' / ' + tokenLabel(this.usage?.contextUsage?.contextWindow))
                .fontSize(12).fontColor($r('app.color.text_secondary')).margin({ top: 15 }).maxLines(1)
            }
          }.width('100%').alignItems(VerticalAlign.Center)
          if (this.stackedUsage()) {
            Text(tokenLabel(this.usage?.contextUsage?.tokens) + ' / ' + tokenLabel(this.usage?.contextUsage?.contextWindow) + ' tokens')
              .fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 4 })
          }
          Progress({ value: contextProgress(this.usage), total: 100, type: ProgressType.Linear })
            .color(this.accent).backgroundColor($r('app.color.raised_background')).style({ strokeWidth: 5 })
            .width('100%').margin({ top: 12, bottom: 10 }).accessibilityLevel('no')
          Text(this.usageHint())
            .fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%')
          Column({ space: 19 }) {
            Row({ space: 20 }) {
              this.stat('累计输入', tokenLabel(this.usage?.tokens.input))
              this.stat('累计输出', tokenLabel(this.usage?.tokens.output))
            }.width('100%')
            Row({ space: 20 }) {
              this.stat('缓存命中', tokenLabel(this.usage?.tokens.cacheRead))
              this.stat('估算费用', costLabel(this.usage))
            }.width('100%')
          }.width('100%').margin({ top: 20, bottom: 16 })
          if ((this.usage?.tokens.cacheWrite ?? 0) > 0) {
            Text('缓存写入 ' + tokenLabel(this.usage?.tokens.cacheWrite)).fontSize(11)
              .fontColor($r('app.color.text_muted')).width('100%').margin({ bottom: 8 })
          }
          if (activityLabel(this.activity)) {
            Row({ space: 6 }) {
              LoadingProgress().width(14).height(14).color(this.accent)
              Text(activityLabel(this.activity)).fontSize(12).fontColor(this.accent).layoutWeight(1)
            }.width('100%').margin({ bottom: 12 })
          }
          if (this.activity?.message) {
            Text(this.activity?.message ?? '').fontSize(11).lineHeight(17).fontColor($r('app.color.text_secondary'))
              .width('100%').margin({ bottom: 12 }).copyOption(CopyOptions.InApp)
          }
          Text('Token 与费用为本会话累计值；费用以服务商账单为准。').fontSize(11).lineHeight(17)
            .fontColor($r('app.color.text_muted')).width('100%')
          if (this.canCompact) {
            Divider().color($r('app.color.divider_color')).margin({ top: 16, bottom: 16 })
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Row({ space: 7 }) {
                WorkbenchIcon({ name: 'collapse', iconSize: 15, color: $r('app.color.text_primary') })
                Text('整理上下文').fontSize(13).fontColor($r('app.color.text_primary'))
              }.justifyContent(FlexAlign.Center)
            }.id('session-compact').width('100%').height(44).padding(0).borderRadius(10)
              .border({ width: 1, color: $r('app.color.divider_color') }).backgroundColor(Color.Transparent)
              .enabled(this.compactEnabled()).opacity(this.compactEnabled() ? 1 : 0.45)
              .onClick(() => { this.opened = false; this.onCompact(); })
            Text(this.running ? '当前任务结束后可整理上下文' : '保留摘要与近期消息 · 会调用当前模型')
              .fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%').margin({ top: 8 })
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxHeight: sessionPanelScrollHeight(this.availableHeight, 130) }).scrollBar(BarState.Auto)
    }.width('100%').padding({ left: 20, right: 16, bottom: 20 }).backgroundColor($r('app.color.panel_background'))
  }
  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Stack() {
        Progress({ value: contextProgress(this.usage), total: 100, type: ProgressType.Ring })
          .color(this.accent).backgroundColor($r('app.color.divider_color')).style({ strokeWidth: 1.5, enableSmoothEffect: false })
          .width(28).height(28).accessibilityLevel('no')
        Text(contextLabel(this.usage)).fontSize('10vp').minFontSize('8vp').maxFontSize('10vp')
          .width(24).textAlign(TextAlign.Center).fontWeight(FontWeight.Medium)
          .fontColor(this.available() ? $r('app.color.text_secondary') : $r('app.color.text_muted')).maxLines(1)
      }.width(28).height(28)
    }.id('session-status').width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
      .accessibilityText(this.available() ? '上下文已用 ' + contextLabel(this.usage) + '，查看用量' : this.usageHint() + '，查看详情')
      .onClick(() => this.opened = !this.opened)
      .bindSheet(this.opened, this.details, {
        preferType: this.narrow() ? SheetType.BOTTOM : SheetType.POPUP,
        width: sessionPanelWidth(this.availableWidth), height: SheetSize.FIT_CONTENT,
        showClose: false, dragBar: false, backgroundColor: $r('app.color.panel_background'),
        enableOutsideInteractive: false, maskColor: '#30000000',
        onWillDismiss: (action: DismissSheetAction) => { this.opened = false; action.dismiss(); }
      })
  }
}
