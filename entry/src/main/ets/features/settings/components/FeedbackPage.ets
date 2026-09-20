import { common } from '@kit.AbilityKit';
import { FeedbackDraft, FeedbackImage, FeedbackKind, MAX_FEEDBACK_IMAGES } from '../model/FeedbackDraft';
import { FeedbackDraftStore } from '../service/FeedbackDraftStore';
import { SettingsHeader } from './SettingsHeader';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct FeedbackPage {
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};
  @State private kind: FeedbackKind = 'issue';
  @State private message: string = '';
  @State private contact: string = '';
  @State private images: FeedbackImage[] = [];
  @State private savedAt: number = 0;
  @State private pending: boolean = false;
  @State private loaded: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  private store?: FeedbackDraftStore;
  private timer: number = -1;
  private active: boolean = true;
  aboutToAppear(): void {
    this.active = true;
    this.store = new FeedbackDraftStore(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.load();
  }
  aboutToDisappear(): void { this.flush(); this.active = false; }
  private foregroundChanged(): void { if (!this.foreground) this.flush(); }
  private load(): void {
    try {
      const value = this.store!.load();
      this.kind = value.kind; this.message = value.message; this.contact = value.contact;
      this.images = value.images; this.savedAt = value.updatedAt; this.loaded = true; this.error = '';
      this.pending = this.store!.hasPending();
      if (this.pending) this.changed();
    } catch (_) { this.error = '草稿暂时无法读取，原文件已保留，请重试'; }
  }
  private draft(images: FeedbackImage[] = this.images): FeedbackDraft {
    return { kind: this.kind, message: this.message, contact: this.contact, images, updatedAt: Date.now() };
  }
  private changed(): void {
    this.pending = true;
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = setTimeout(() => { this.timer = -1; this.flush(); }, 500);
  }
  private flush(force: boolean = false): void {
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
    if (!this.loaded || (!this.pending && !force)) return;
    try {
      const draft = this.draft(); this.store!.save(draft); this.savedAt = draft.updatedAt; this.pending = false; this.error = '';
    } catch (_) {
      this.store?.retain(this.draft());
      this.error = '草稿尚未保存，请检查可用空间后重试';
    }
  }
  private async addImages(): Promise<void> {
    if (!this.store || this.busy || !this.loaded) return;
    const store = this.store;
    this.busy = true; this.error = '';
    try {
      const uris = await store.select(MAX_FEEDBACK_IMAGES - this.images.length);
      for (const uri of uris) {
        if (!this.active || this.images.length >= MAX_FEEDBACK_IMAGES) break;
        const image = await store.prepare(uri);
        if (!this.active) { await store.remove(image); break; }
        const next = this.images.concat([image]);
        try {
          const draft = this.draft(next); store.save(draft); this.images = next; this.savedAt = draft.updatedAt; this.pending = false;
        } catch (error) { await store.remove(image); throw error as Error; }
      }
    } catch (error) { if (this.active) this.error = (error as Error).message || '未能添加截图，请重试'; }
    finally { this.busy = false; }
  }
  private async removeImage(image: FeedbackImage): Promise<void> {
    if (!this.store || this.busy) return;
    try {
      const next = this.images.filter((item: FeedbackImage) => item.id !== image.id);
      const draft = this.draft(next); this.store.save(draft);
      this.images = next; this.savedAt = draft.updatedAt; this.pending = false; this.error = '';
      await this.store.remove(image);
    } catch (_) { this.error = '未能移除截图，请重试'; }
  }
  private imageSource(image: FeedbackImage): string { return this.store ? 'file://' + this.store.imagePath(image) : ''; }
  @Builder private kindOption(kind: FeedbackKind, title: string, icon: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 5 }) {
        WorkbenchIcon({ name: icon, iconSize: 16, color: this.kind === kind ? this.accent : $r('app.color.text_secondary') })
        Text(title).fontSize(12).maxLines(2).layoutWeight(1).textAlign(TextAlign.Center).fontColor(this.kind === kind ? this.accent : $r('app.color.text_primary'))
      }.width('100%').padding({ left: 8, right: 8 }).justifyContent(FlexAlign.Center)
    }.id('feedback-kind-' + kind).height(48).layoutWeight(1).padding(0).borderRadius(9)
      .backgroundColor(this.kind === kind ? this.accentBackground : $r('app.color.raised_background'))
      .accessibilityText(title + (this.kind === kind ? '，已选择' : ''))
      .onClick(() => { this.kind = kind; this.changed(); })
  }
  build() {
    Column() {
      SettingsHeader({ title: '问题与反馈', description: '记录问题和建议，草稿自动保存在本机。', backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        Column({ space: 16 }) {
          Column({ space: 14 }) {
            Text('反馈类型').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Row({ space: 8 }) { this.kindOption('issue', '问题', 'bug'); this.kindOption('feature', '功能建议', 'plus'); this.kindOption('experience', '使用体验', 'chat') }.width('100%')
            Row() {
              Text('详细描述').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
              Text(this.message.length + ' / 2000').fontSize(11).fontColor($r('app.color.text_muted'))
            }.width('100%')
            TextArea({ text: this.message, placeholder: '发生了什么？你希望怎样改进？\n如果是问题，请写下操作步骤和预期结果。' })
              .id('feedback-message').width('100%').height(176).fontSize(14).maxLength(2000)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).borderRadius(10)
              .onChange((value: string) => { this.message = value; this.changed(); })
            Row() {
              Text('截图').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
              Text('选填 · 最多 3 张 · 每张 5 MB').fontSize(11).fontColor($r('app.color.text_muted'))
            }.width('100%')
            ForEach(this.images, (image: FeedbackImage) => {
              Row({ space: 10 }) {
                Image(this.imageSource(image)).width(48).height(48).borderRadius(7).objectFit(ImageFit.Cover)
                Text(image.name).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close', iconSize: 18 }) }
                  .width(44).height(44).padding(0).backgroundColor(Color.Transparent).accessibilityText('移除截图 ' + image.name)
                  .enabled(!this.busy).onClick(() => this.removeImage(image))
              }.width('100%')
            }, (image: FeedbackImage) => image.id)
            if (this.images.length < 3) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) { WorkbenchIcon({ name: 'plus', iconSize: 18 }); Text(this.busy ? '正在添加…' : '添加截图').fontSize(13).fontColor($r('app.color.text_secondary')) }
              }.id('feedback-add-image').width('100%').height(52).borderRadius(10).backgroundColor(Color.Transparent)
                .border({ width: 1, radius: 10, color: $r('app.color.divider_color'), style: BorderStyle.Dashed }).enabled(!this.busy).onClick(() => this.addImages())
            }
            Text('联系方式 · 选填').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            TextInput({ text: this.contact, placeholder: '邮箱或其他联系方式' }).id('feedback-contact').height(44).maxLength(120).fontSize(14)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.contact = value; this.changed(); })
          }.width('100%').padding(16).borderRadius(14).backgroundColor($r('app.color.panel_background'))
            .border({ width: 1, color: $r('app.color.divider_color') }).alignItems(HorizontalAlign.Start).enabled(this.loaded)
          if (this.error) {
            Text(this.error).fontSize(12).fontColor($r('app.color.error_color'))
            if (!this.loaded) Button('重新读取').height(44).onClick(() => this.load())
          }
          Row({ space: 8 }) {
            WorkbenchIcon({ name: this.error ? 'refresh' : this.pending ? 'history' : 'check', iconSize: 16, color: $r('app.color.text_muted') })
            Text(this.error ? '草稿尚未保存' : this.pending ? '正在保存草稿…' : this.savedAt > 0 ? '草稿已自动保存在本机' : '填写后自动保存草稿')
              .fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            if (this.error && this.loaded) Button('重试保存', { type: ButtonType.Normal }).id('feedback-save').height(44)
              .padding({ left: 12, right: 12 }).borderRadius(10).backgroundColor($r('app.color.raised_background'))
              .fontColor(this.accent).fontSize(13).onClick(() => this.flush(true))
          }.width('100%').constraintSize({ minHeight: 44 })
          Text('接收服务尚未配置。文字和截图仅保存在本机，不会上传。').fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary'))
        }.width('100%').constraintSize({ maxWidth: 760 }).padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-feedback-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
