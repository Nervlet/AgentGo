import { localized } from '../../../shared/i18n/Localization';
import { TaskAttachment, attachmentSize } from '../../../core/workspace/TaskAttachment';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComposerAttachmentState, updateComposerAttachments } from '../model/ComposerAttachmentState';
import { ChatImageAttachment } from './ChatImageAttachment';

@Component
struct ComposerAttachmentItem {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink file: ComposerAttachmentState;
  @Prop target: string = '';
  onRemove: (id: string) => void = () => {};
  onRetry: (id: string) => void = () => {};
  private retryable(): boolean { return this.file.status === 'error' || this.file.target !== this.target; }
  private label(): string {
    if (this.file.target !== this.target) return this.localized($r('app.string.chat_host_changed_upload_again'));
    if (this.file.status === 'error') return this.localized($r('app.string.chat_failed_retry'));
    if (this.file.status === 'ready') return attachmentSize(this.file.size);
    return this.file.size > 0 ? this.localized($r('app.string.chat_upload_percent'), Math.min(99, Math.floor(this.file.transferred * 100 / this.file.size))) : this.localized($r('app.string.chat_uploading'));
  }
  @Builder private removeButton(image: boolean) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row() { WorkbenchIcon({ name: 'close', iconSize: 12, color: $r('app.color.text_primary') }) }
        .width(24).height(24).justifyContent(FlexAlign.Center).borderRadius(12)
        .backgroundColor(image ? $r('app.color.component_surface') : Color.Transparent)
    }.id('composer-remove-attachment-' + this.file.id).width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0)
      .backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.chat_remove_attachment_named'), this.file.name)).onClick(() => this.onRemove(this.file.id))
  }
  build() {
    if (this.file.mimeType && this.file.localPath) {
      Column() {
        Stack({ alignContent: Alignment.TopEnd }) {
          ChatImageAttachment({ imageId: 'draft-' + this.file.id, name: this.file.name, source: 'file://' + this.file.localPath, tileSize: 88 })
          this.removeButton(true)
        }.width(88).height(88)
        if (this.file.status !== 'ready' || this.file.target !== this.target) {
          Button(this.label(), { type: ButtonType.Normal }).id('composer-attachment-' + this.file.id)
            .width(88).height(ComponentMetrics.touchSize).padding({ left: 2, right: 2 }).fontSize(ComponentMetrics.typeCaption)
            .fontColor(this.retryable() ? $r('app.color.error_color') : $r('app.color.text_secondary'))
            .backgroundColor(Color.Transparent).accessibilityText(this.file.name + ', ' + (this.file.error || this.label()))
            .onClick(() => { if (this.retryable()) this.onRetry(this.file.id); })
        }
      }
    } else {
      Row() {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 6 }) {
            WorkbenchIcon({ name: this.retryable() ? 'refresh' : this.file.mimeType ? 'image' : 'file', iconSize: 15 })
            Text(this.file.name).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary')).constraintSize({ maxWidth: 120 })
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.label()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(1)
          }.padding({ left: 8, right: 2 })
        }.id('composer-attachment-' + this.file.id).height(ComponentMetrics.touchSize).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.file.name + ', ' + (this.file.error || this.label()))
          .onClick(() => { if (this.retryable()) this.onRetry(this.file.id); })
        this.removeButton(false)
      }.height(ComponentMetrics.touchSize).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor($r('app.color.component_inset')).border({ width: 0.5, color: $r('app.color.component_border') })
    }
  }
}

@Component
export struct ComposerAttachments {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('sync') files: TaskAttachment[] = [];
  @Prop target: string = '';
  onRemove: (id: string) => void = () => {};
  onRetry: (id: string) => void = () => {};
  @State private items: ComposerAttachmentState[] = [];
  aboutToAppear(): void { this.sync(); }
  private sync(): void { this.items = updateComposerAttachments(this.items, this.files); }
  private heightVp(): number {
    if (!this.items.some((file: ComposerAttachmentState) => !!file.localPath && !!file.mimeType)) return 60;
    return this.items.some((file: ComposerAttachmentState) => !!file.localPath && !!file.mimeType &&
      (file.status !== 'ready' || file.target !== this.target)) ? 148 : 104;
  }
  build() {
    Scroll() {
      Row({ space: ComponentMetrics.spaceSm }) {
        ForEach(this.items, (file: ComposerAttachmentState) => {
          ComposerAttachmentItem({ file, target: this.target, onRemove: this.onRemove, onRetry: this.onRetry })
        }, (file: ComposerAttachmentState) => file.id)
      }.padding(ComponentMetrics.spaceSm).alignItems(VerticalAlign.Top)
    }.id('composer-attachments').height(this.heightVp()).width('100%')
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
  }
}
