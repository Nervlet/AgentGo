import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { remoteAuthoredMessage } from '../../../core/agent/RemoteAgentMessages';
import { localized } from '../../../shared/i18n/Localization';
import { AgentActivity, AgentUsage } from '../../../core/agent/AgentProtocol';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { activityLabel, contextLabel, contextPercent, contextProgress, costLabel, sessionPanelNarrow,
  sessionPanelScrollHeight, sessionPanelWidth, tokenLabel } from '../model/ConversationSessionPresentation';

@Component
export struct ConversationSessionControl {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  private activityMessage(): string { this.appLanguageRevision; return remoteAuthoredMessage(this.activity?.message ?? ''); }
  private activityText(): string { this.appLanguageRevision; return activityLabel(this.activity); }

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
  /** A rounded 0% is noise; keep the ring quiet until the label is meaningful. */
  private showPercent(): boolean {
    const value = contextPercent(this.usage);
    return value !== undefined && Math.round(value) > 0;
  }
  private usageHint(): string {
    if (this.available()) return this.localized($r('app.string.chat_context_estimate_from_the_model_s_latest_response'));
    if (!this.connected) return this.localized($r('app.string.chat_connect_to_sync_context_usage'));
    if (!this.supported) return this.localized($r('app.string.chat_this_agent_does_not_provide_usage_statistics_yet'));
    return this.localized($r('app.string.chat_context_usage_will_appear_here_after_sending_a_message'));
  }
  private stackedUsage(): boolean { return sessionPanelWidth(this.availableWidth) < 340 * this.appearance.fontSize / 14; }
  private compactEnabled(): boolean {
    return this.connected && !this.busy && !this.running && this.activity?.type !== 'compacting';
  }
  @Builder private stat(label: string, value: string) {
    Column({ space: 5 }) {
      Text(label).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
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
        Text($r('app.string.chat_context')).fontSize(16).fontWeight(FontWeight.Medium).layoutWeight(1).fontColor($r('app.color.text_primary'))
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          WorkbenchIcon({ name: 'close', iconSize: 18 })
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
          .accessibilityText(this.localized($r('app.string.chat_close_context_details'))).onClick(() => this.opened = false)
      }.width('100%').margin({ top: this.narrow() ? 0 : 4, bottom: 8 })
      Scroll(this.detailScroller) {
        Column({ space: 0 }) {
          Row({ space: 4 }) {
            Text(this.percent()).fontSize(36).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Text(this.available() ? this.localized($r('app.string.chat_used')) : this.localized($r('app.string.chat_waiting_for_usage'))).fontSize(12).fontColor($r('app.color.text_secondary'))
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
            .fontSize(ComponentMetrics.typeCaption).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%')
          Column({ space: 19 }) {
            Row({ space: 20 }) {
              this.stat(this.localized($r('app.string.chat_total_input')), tokenLabel(this.usage?.tokens.input))
              this.stat(this.localized($r('app.string.chat_total_output')), tokenLabel(this.usage?.tokens.output))
            }.width('100%')
            Row({ space: 20 }) {
              this.stat(this.localized($r('app.string.chat_cache_hits')), tokenLabel(this.usage?.tokens.cacheRead))
              this.stat(this.localized($r('app.string.chat_estimated_cost')), costLabel(this.usage))
            }.width('100%')
          }.width('100%').margin({ top: 20, bottom: 16 })
          if ((this.usage?.tokens.cacheWrite ?? 0) > 0) {
            Text(this.localized($r('app.string.chat_cache_write_count'), tokenLabel(this.usage?.tokens.cacheWrite))).fontSize(ComponentMetrics.typeCaption)
              .fontColor($r('app.color.text_muted')).width('100%').margin({ bottom: 8 })
          }
          if (this.activityText()) {
            Row({ space: 6 }) {
              LoadingProgress().width(14).height(14).color(this.accent)
              Text(this.activityText()).fontSize(12).fontColor(this.accent).layoutWeight(1)
            }.width('100%').margin({ bottom: 12 })
          }
          if (this.activity?.message) {
            Text(this.activityMessage()).fontSize(ComponentMetrics.typeCaption).lineHeight(17).fontColor($r('app.color.text_secondary'))
              .width('100%').margin({ bottom: 12 }).copyOption(CopyOptions.InApp)
          }
          Text($r('app.string.chat_tokens_and_costs_are_totals_for_this_chat_your_provider_s_bill_is')).fontSize(ComponentMetrics.typeCaption).lineHeight(17)
            .fontColor($r('app.color.text_muted')).width('100%')
          if (this.canCompact) {
            Divider().color($r('app.color.divider_color')).margin({ top: 16, bottom: 16 })
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Row({ space: 7 }) {
                WorkbenchIcon({ name: 'collapse', iconSize: 15, color: $r('app.color.text_primary') })
                Text($r('app.string.chat_compact_context')).fontSize(13).fontColor($r('app.color.text_primary'))
              }.justifyContent(FlexAlign.Center)
            }.id('session-compact').width('100%').height(44).padding(0).borderRadius(10)
              .border({ width: 1, color: $r('app.color.divider_color') }).backgroundColor(Color.Transparent)
              .enabled(this.compactEnabled()).opacity(this.compactEnabled() ? 1 : 0.45)
              .onClick(() => { this.opened = false; this.onCompact(); })
            Text(this.running ? this.localized($r('app.string.chat_available_after_the_current_task_finishes')) : this.localized($r('app.string.chat_keeps_a_summary_and_recent_messages_uses_the_current_model')))
              .fontSize(ComponentMetrics.typeCaption).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%').margin({ top: 8 })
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
          .width(28).height(28).opacity(this.showPercent() ? 1 : 0.45).accessibilityLevel('no')
        if (this.showPercent()) {
          Text(contextLabel(this.usage)).fontSize('10vp').minFontSize('8vp').maxFontSize('10vp')
            .width(24).textAlign(TextAlign.Center).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_secondary')).maxLines(1)
        }
      }.width(28).height(28)
    }.id('session-status').width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
      .accessibilityText(this.available() ? this.localized($r('app.string.chat_context_usage_label'), contextLabel(this.usage)) : this.localized($r('app.string.chat_context_details_label'), this.usageHint()))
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
