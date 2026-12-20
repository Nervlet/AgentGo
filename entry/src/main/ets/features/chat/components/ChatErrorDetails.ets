import { groupedSelectionCopy, localSelectionCopy, writeLocalPlainText } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
import { FormAction } from '../../../shared/components/FormAction';
import { FeedbackAction } from '../../settings/components/FeedbackAction';
import { FeedbackTarget } from '../../settings/model/FeedbackTarget';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct ChatErrorDetails {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop groupedSelection: boolean = false;
  @Prop @Watch('resetCopy') detail: string = '';
  @Prop @Watch('resetCopy') reportId: string = '';
  @Prop sendingId: string = '';
  @Prop sentIds: string[] = [];
  @Prop textId: string = '';
  @Prop bounded: boolean = false;
  onFeedback: (target: FeedbackTarget) => void = (): void => {};
  @State private copied: boolean = false;
  @State private copyFailed: boolean = false;
  private timer: number = -1;

  private label(resource: Resource): string {
    this.appLanguageRevision;
    return localized(resource);
  }

  private resetCopy(): void {
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
    this.copied = false;
    this.copyFailed = false;
  }
  aboutToDisappear(): void { this.resetCopy(); }

  private copy(): void {
    this.resetCopy();
    try {
      writeLocalPlainText(this.detail);
      this.copied = true;
      this.timer = setTimeout((): void => { this.copied = false; this.timer = -1; }, 1800);
    } catch (_) { this.copyFailed = true; }
  }

  @Builder private detailText() {
    Text(this.detail).id(this.textId).width('100%').wordBreak(WordBreak.BREAK_ALL)
      .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontFamily('monospace')
      .fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.LocalDevice)
      .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
  }

  build() {
    Column({ space: M.spaceXs }) {
      Divider().color($r('app.color.subtle_border')).margin({ bottom: M.spaceXs })
      if (this.bounded) {
        Scroll() { this.detailText() }.width('100%').constraintSize({ maxHeight: M.lineCaption * 5 })
      } else {
        this.detailText()
      }
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        FormAction({ actionId: this.textId + '-copy', icon: this.copied ? 'check' : 'copy', compact: true, quiet: true,
          label: this.label(this.copied ? $r('app.string.chat_message_copied') : $r('app.string.chat_copy_details')),
          onAction: () => this.copy() })
        if (this.reportId) {
          FeedbackAction({ reportId: this.reportId, sendingId: this.sendingId, sentIds: this.sentIds,
            onSubmit: () => this.onFeedback({ id: this.reportId, message: this.detail }) })
        }
      }.width('100%')
      if (this.copyFailed) {
        Text($r('app.string.chat_could_not_copy_try_again')).fontSize(M.typeCaption).fontColor($r('app.color.error_color'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
