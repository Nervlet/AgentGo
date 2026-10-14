import { localized } from '../../../shared/i18n/Localization';
import { AgentDetail } from '../../../core/agent/AgentProtocol';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ChatTextSelection } from '../service/ChatTextSelection';
import { readConversationImage } from '../service/ConversationImage';

@Component
export struct ChatImageAttachment {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop imageId: string = '';
  @Prop name: string = '';
  private displayName(): string { return this.name || this.localized($r('app.string.chat_image')); }
  @Prop source: string = '';
  @Prop detailRef: string = '';
  @Prop tileSize: number = 104;
  @Prop imageFit: ImageFit = ImageFit.Cover;
  onRead: (ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error(this.localized($r('app.string.chat_connect_to_the_chat_first'))); };
  @State private thumbnail: string = '';
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private previewOpen: boolean = false;
  @State private previewSource: string = '';
  @State private previewBusy: boolean = false;
  @State private previewError: string = '';
  private epoch: number = 0;
  private previewEpoch: number = 0;
  aboutToAppear(): void { this.loadThumbnail(); }
  aboutToDisappear(): void { this.epoch++; this.previewEpoch++; this.previewOpen = false; }

  private async loadThumbnail(): Promise<void> {
    const epoch = ++this.epoch;
    this.error = ''; this.thumbnail = this.source; this.busy = false;
    if (this.source || !this.detailRef) return;
    this.busy = true;
    try {
      const source = await readConversationImage(this.onRead, this.detailRef, true, () => epoch === this.epoch);
      if (epoch === this.epoch) this.thumbnail = source;
    }
    catch (_) { if (epoch === this.epoch) this.error = this.localized($r('app.string.chat_reload')); }
    finally { if (epoch === this.epoch) this.busy = false; }
  }
  private async openPreview(): Promise<void> {
    ChatTextSelection.dismiss();
    this.getUIContext().getFocusController().clearFocus();
    this.previewOpen = true; this.previewSource = this.source || this.thumbnail; this.previewError = '';
    if (this.source || !this.detailRef) return;
    const epoch = ++this.previewEpoch; this.previewBusy = true;
    try {
      const source = await readConversationImage(this.onRead, this.detailRef, false,
        () => epoch === this.previewEpoch && this.previewOpen);
      if (epoch === this.previewEpoch && this.previewOpen) this.previewSource = source;
    } catch (error) { if (epoch === this.previewEpoch && this.previewOpen) this.previewError = (error as Error).message; }
    finally { if (epoch === this.previewEpoch) this.previewBusy = false; }
  }
  private closePreview(): void { this.previewOpen = false; this.previewEpoch++; this.previewBusy = false; this.previewSource = ''; }

  @Builder private preview() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        Text(this.displayName()).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'close', iconSize: 18 }) }
          .id('image-preview-close').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0)
          .backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.chat_close_image_preview'))).onClick(() => this.closePreview())
      }.width('100%')
      Stack() {
        if (this.previewSource) Image(this.previewSource).width('100%').height('100%').objectFit(ImageFit.Contain)
          .draggable(false).accessibilityText(this.displayName())
          .onError(() => { this.previewSource = ''; this.previewError = this.localized($r('app.string.chat_could_not_display_image_reload_to_try_again')); })
        if (this.previewBusy) LoadingProgress().width(32).height(32)
      }.width('100%').layoutWeight(1)
      if (this.previewError) {
        Text(this.previewError).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.error_color')).maxLines(2)
        Button(this.localized($r('app.string.chat_reload')), { type: ButtonType.Normal }).height(ComponentMetrics.touchSize)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).onClick(() => this.openPreview())
      }
    }.width('100%').height('100%').padding(ComponentMetrics.spaceMd).backgroundColor($r('app.color.component_surface'))
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Stack() {
        if (this.thumbnail) Image(this.thumbnail).width('100%').height('100%').objectFit(this.imageFit)
          .draggable(false).accessibilityLevel('no')
          .onError(() => { this.thumbnail = ''; this.error = this.localized($r('app.string.chat_reload')); })
        else Column({ space: ComponentMetrics.spaceXs }) {
          if (this.busy) LoadingProgress().width(22).height(22)
          else WorkbenchIcon({ name: this.error ? 'refresh' : 'image', iconSize: 24 })
          if (this.error) Text(this.error).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        }
      }.width('100%').height('100%')
    }.id('image-attachment-' + this.imageId).width(this.tileSize).height(this.tileSize).padding(0)
      .borderRadius(ComponentMetrics.controlRadius).clip(true).backgroundColor($r('app.color.component_inset'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
      .accessibilityText(this.error ? this.localized($r('app.string.chat_reload_image_named'), this.displayName()) : this.localized($r('app.string.chat_preview_image_named'), this.displayName()))
      .enabled(!!this.source || !!this.detailRef)
      .onClick(() => { if (this.error) this.loadThumbnail(); else this.openPreview(); })
      .bindSheet(this.previewOpen, this.preview, { height: '80%', showClose: false, dragBar: false,
        backgroundColor: $r('app.color.component_surface'), enableOutsideInteractive: false,
        onWillDismiss: (action: DismissSheetAction) => { this.closePreview(); action.dismiss(); } })
  }
}
