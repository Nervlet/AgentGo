import { common, wantConstant } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { FeedbackDraft, FeedbackImage, FeedbackKind, MAX_FEEDBACK_IMAGES } from '../model/FeedbackDraft';
import { FEEDBACK_EMAIL, FEEDBACK_GUIDE_URL, feedbackMail, feedbackCopyText } from '../model/FeedbackContact';
import { BuildVersions } from '../model/BuildVersions';
import { FeedbackDraftStore } from '../service/FeedbackDraftStore';
import { FeedbackRuntime } from '../service/FeedbackRuntime';
import { AppDiagnosticsRuntime } from '../service/AppDiagnosticsRuntime';
import { SettingsHeader } from './SettingsHeader';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct FeedbackPage {
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};
  @State private kind: FeedbackKind = 'issue';
  @State private message: string = '';
  @State private contact: string = '';
  @State private images: FeedbackImage[] = [];
  @State private diagnostics: string = '';
  @State private diagnosticsExpanded: boolean = false;
  @State private savedAt: number = 0;
  @State private pending: boolean = false;
  @State private loaded: boolean = false;
  @State private busy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private sending: boolean = false;
  @State private automaticDiagnostics: boolean = false;
  @State private automaticError: string = '';
  @StorageProp('appDailyDiagnosticsStatus') private automaticStatus: string = '已关闭，不采集或发送自动诊断';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  private store?: FeedbackDraftStore;
  private timer: number = -1;
  private active: boolean = true;
  private mailAttempt: number = 0;
  aboutToAppear(): void {
    this.active = true;
    this.sending = false;
    this.mailAttempt++;
    this.store = new FeedbackDraftStore(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.load();
    this.automaticDiagnostics = AppStorage.get<boolean>('appDailyDiagnosticsEnabled') ?? false;
    FeedbackRuntime.editorActive(true);
  }
  aboutToDisappear(): void { this.flush(); FeedbackRuntime.editorActive(false); this.active = false; this.mailAttempt++; this.sending = false; }
  private foregroundChanged(): void { if (!this.foreground) this.flush(); }
  private load(): void {
    try {
      const value = this.store!.load();
      this.kind = value.kind; this.message = value.message; this.contact = value.contact;
      this.diagnostics = value.diagnostics ?? '';
      this.images = value.images; this.savedAt = value.updatedAt; this.loaded = true; this.error = '';
      this.pending = this.store!.hasPending();
      if (this.pending) this.changed();
    } catch (_) { this.error = '草稿暂时无法读取，原文件已保留，请重试'; }
  }
  private draft(images: FeedbackImage[] = this.images): FeedbackDraft {
    return { kind: this.kind, message: this.message, contact: this.contact, images,
      diagnostics: this.diagnostics || undefined, updatedAt: Date.now() };
  }
  private collectDiagnostics(): void {
    this.diagnostics = FeedbackRuntime.diagnostics(); this.diagnosticsExpanded = true;
    if (!this.message.trim()) this.message = '使用过程中遇到问题，请协助排查。';
    this.changed();
  }
  private changed(): void {
    this.notice = '';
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
      this.pending = true;
      this.error = '草稿尚未保存，请检查可用空间后重试';
    }
  }
  private async addImages(): Promise<void> {
    if (!this.store || this.busy || this.sending || !this.loaded) return;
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
    if (!this.store || this.busy || this.sending) return;
    try {
      const next = this.images.filter((item: FeedbackImage) => item.id !== image.id);
      const draft = this.draft(next); this.store.save(draft);
      this.images = next; this.savedAt = draft.updatedAt; this.pending = false; this.error = '';
      await this.store.remove(image);
    } catch (_) { this.error = '未能移除截图，请重试'; }
  }
  private imageSource(image: FeedbackImage): string { return this.store ? 'file://' + this.store.imagePath(image) : ''; }
  private async composeMail(): Promise<void> {
    if (!this.store || !this.loaded || this.busy || this.sending) return;
    this.error = ''; this.notice = '';
    if (!this.message.trim()) { this.error = '请填写需要反馈或投诉的具体事项'; return; }
    this.flush(true);
    if (this.error) return;
    const draft = this.draft();
    const attempt = ++this.mailAttempt;
    this.sending = true;
    let failed: boolean = false;
    try {
      const mail = feedbackMail(draft, BuildVersions.appVersion);
      const uris = await this.store.mailAttachments(draft.images);
      if (!this.active || attempt !== this.mailAttempt) return;
      const parameters: Record<string, Object> = {
        'sceneType': 1, 'email': [encodeURI(FEEDBACK_EMAIL)],
        'subject': encodeURI(mail.subject), 'body': encodeURI(mail.body)
      };
      if (uris.length > 0) {
        parameters['ability.params.stream'] = uris.map((uri: string): string => encodeURI(uri));
        parameters['ability.want.params.uriPermissionFlag'] = wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION;
      }
      const callback: common.AbilityStartCallback = {
        onError: (_code: number, _name: string, _message: string): void => {
          failed = true;
          if (this.active && attempt === this.mailAttempt) {
            this.notice = ''; this.error = '未能打开邮件应用。可复制内容和邮箱后发送，截图需手动添加。';
          }
        },
        onResult: (): void => {}
      };
      await (this.getUIContext().getHostContext() as common.UIAbilityContext).startAbilityByType('mail', parameters, callback);
      if (this.active && attempt === this.mailAttempt && !failed) {
        this.notice = '请在邮件应用中核对内容并发送。草稿仍保留，是否送达以邮件状态和回复为准。';
      }
    } catch (_) {
      if (this.active && attempt === this.mailAttempt) this.error = '未能准备邮件。请检查截图，或复制内容和邮箱后发送。';
    } finally { if (this.active && attempt === this.mailAttempt) this.sending = false; }
  }
  private async copyFeedback(emailOnly: boolean): Promise<void> {
    this.error = ''; this.notice = '';
    try {
      const text = emailOnly ? FEEDBACK_EMAIL : feedbackCopyText(this.draft(), BuildVersions.appVersion);
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      if (this.active) this.notice = emailOnly ? '邮箱已复制' : '文字已复制，尚未发送。截图需在邮件中手动添加。';
    } catch (_) {
      if (this.active) this.error = !emailOnly && !this.message.trim() ? '请先填写具体事项' : '复制失败，请重试';
    }
  }
  private async openGuide(): Promise<void> {
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(FEEDBACK_GUIDE_URL); }
    catch (_) { if (this.active) this.error = '暂时无法打开处理说明，可通过下方邮箱联系我们'; }
  }
  private setAutomaticDiagnostics(value: boolean): void {
    this.automaticDiagnostics = value; this.automaticError = '';
    try { AppDiagnosticsRuntime.setEnabled(value); }
    catch (error) { this.automaticError = (error as Error).message; }
    this.automaticDiagnostics = AppStorage.get<boolean>('appDailyDiagnosticsEnabled') ?? false;
  }
  @Builder private automaticDiagnosticsSection() {
    Column({ space: M.spaceSm }) {
      Row({ space: M.spaceMd }) {
        Text('允许自动发送错误日报').fontSize(M.typeBody).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.automaticDiagnostics }).id('feedback-automatic-diagnostics')
          .constraintSize({ minWidth: M.touchSize, minHeight: M.touchSize }).accessibilityText('允许自动发送错误日报')
          .onChange((value: boolean): void => this.setAutomaticDiagnostics(value))
      }.width('100%').constraintSize({ minHeight: M.touchSize })
      Text('默认关闭。允许后将 App 技术故障和插件管理失败的错误码、阶段、次数、版本及系统 API 信息发送至 PostHog 欧洲区。不发送聊天、命令、日志原文、截图、主机信息或设备唯一标识。')
        .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
      Text('每个安装实例每天最多一份自动日报，按 UTC 日且新日报至少间隔 24 小时；有错误才收集，次日前台联网后发送。关闭后停止采集并清理待发记录，手动反馈不受此配额影响。')
        .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
      Text(this.automaticError || this.automaticStatus).id('feedback-automatic-status').fontSize(M.typeCaption).lineHeight(M.lineCaption)
        .fontColor(this.automaticError ? $r('app.color.error_color') : $r('app.color.text_secondary'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: M.spaceMd })
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private kindOption(kind: FeedbackKind, title: string, icon: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 5 }) {
        WorkbenchIcon({ name: icon, iconSize: 16, color: this.kind === kind ? this.accent : $r('app.color.text_secondary') })
        Text(title).fontSize(12).maxLines(2).layoutWeight(1).textAlign(TextAlign.Center).fontColor(this.kind === kind ? this.accent : $r('app.color.text_primary'))
      }.width('100%').padding({ left: 8, right: 8 }).justifyContent(FlexAlign.Center)
    }.id('feedback-kind-' + kind).constraintSize({ minHeight: M.touchSize }).layoutWeight(1)
      .padding({ top: M.spaceSm, bottom: M.spaceSm }).borderRadius(9)
      .backgroundColor(this.kind === kind ? this.accentBackground : $r('app.color.raised_background'))
      .accessibilityText(title + (this.kind === kind ? '，已选择' : ''))
      .onClick(() => { this.kind = kind; this.changed(); })
  }
  build() {
    Column() {
      SettingsHeader({ title: '反馈与投诉', description: '通过邮件反馈，由运营方接收并回复。草稿自动保存在本机。', backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        Column({ space: 16 }) {
          this.automaticDiagnosticsSection()
          Column({ space: 14 }) {
            Text('反馈类型').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Row({ space: 8 }) { this.kindOption('issue', '问题', 'bug'); this.kindOption('feature', '功能建议', 'plus'); this.kindOption('experience', '使用体验', 'chat') }.width('100%')
            Row({ space: M.spaceSm }) { this.kindOption('complaint', '投诉举报', 'chat'); this.kindOption('privacy', '个人信息', 'lock'); this.kindOption('security', '安全问题', 'shield') }.width('100%')
            Row() {
              Text('详细描述').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
              Text(this.message.length + ' / 2000').fontSize(11).fontColor($r('app.color.text_muted'))
            }.width('100%')
            TextArea({ text: this.message, placeholder: '发生了什么？你希望怎样改进？\n如果是问题，请写下操作步骤和预期结果。' })
              .id('feedback-message').width('100%').height(176).fontSize(14).maxLength(2000)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).borderRadius(10)
              .onChange((value: string) => { this.message = value; this.changed(); })
            Text('可补充操作步骤和预期结果。不要填写密码、私钥、API Key 或无关个人信息。')
              .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
            Column({ space: M.spaceXs }) {
              Text('诊断信息').fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              Text(this.diagnostics ? '已附带脱敏错误摘要、错误码和运行信息，可展开核对。' : '自动整理版本、系统信息和本次运行的脱敏错误摘要。')
                .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
              Flex({ wrap: FlexWrap.Wrap }) {
                if (this.diagnostics) {
                  Button(this.diagnosticsExpanded ? '收起诊断' : '查看诊断', { type: ButtonType.Normal }).id('feedback-view-diagnostics')
                    .constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent)
                    .onClick(() => { this.diagnosticsExpanded = !this.diagnosticsExpanded; })
                  Button('移除诊断', { type: ButtonType.Normal }).id('feedback-remove-diagnostics')
                    .constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent)
                    .onClick(() => { this.diagnostics = ''; this.diagnosticsExpanded = false; this.changed(); })
                }
                Button(this.diagnostics ? '重新收集' : '收集诊断信息', { type: ButtonType.Normal }).id('feedback-collect-diagnostics')
                  .constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent)
                  .onClick(() => this.collectDiagnostics())
              }.width('100%')
              if (this.diagnostics && this.diagnosticsExpanded) {
                Text(this.diagnostics).id('feedback-diagnostics').fontSize(M.typeCaption).lineHeight(M.lineCaption)
                  .fontColor($r('app.color.text_secondary')).width('100%').copyOption(CopyOptions.InApp)
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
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
          }.width('100%').padding({ bottom: M.spaceLg }).alignItems(HorizontalAlign.Start).enabled(this.loaded && !this.sending)
          if (this.error) {
            Text(this.error).fontSize(12).fontColor($r('app.color.error_color'))
            if (!this.loaded) Button('重新读取').height(44).onClick(() => this.load())
          }
          Row({ space: 8 }) {
            WorkbenchIcon({ name: this.error ? 'refresh' : this.pending ? 'history' : 'check', iconSize: 16, color: $r('app.color.text_muted') })
            Text(!this.loaded ? '草稿暂时无法读取' : this.pending ? this.error ? '草稿尚未保存' : '正在保存草稿…' : this.savedAt > 0 ? '草稿已自动保存在本机' : '填写后自动保存草稿')
              .fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            if (this.pending && this.error && this.loaded) Button('重试保存', { type: ButtonType.Normal }).id('feedback-save').height(44)
              .padding({ left: 12, right: 12 }).borderRadius(10).backgroundColor($r('app.color.raised_background'))
              .fontColor(this.accent).fontSize(13).onClick(() => this.flush(true))
          }.width('100%').constraintSize({ minHeight: 44 })
          Column({ space: M.spaceSm }) {
            Text('接收邮箱').fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
            Text(FEEDBACK_EMAIL).fontSize(M.typeBody).fontColor($r('app.color.text_primary')).copyOption(CopyOptions.InApp)
            Text('打开邮件会将描述、保留的诊断摘要和所选截图交给邮件应用，由你核对后发送。错误摘要会隐藏凭据和地址，不读取聊天记录或命令输出。')
              .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
            Button(this.sending ? '正在准备邮件…' : '打开邮件并填写', { type: ButtonType.Normal }).id('feedback-compose-mail')
              .width('100%').constraintSize({ minHeight: M.touchSize }).borderRadius(M.controlRadius).fontSize(M.typeBody)
              .backgroundColor(this.accent).fontColor(this.accentContent).enabled(this.loaded && !this.busy && !this.sending)
              .onClick(() => this.composeMail())
            Flex({ wrap: FlexWrap.Wrap }) {
              Button('复制内容', { type: ButtonType.Normal }).id('feedback-copy-content').constraintSize({ minHeight: M.touchSize })
                .fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent).enabled(this.loaded && !this.sending)
                .onClick(() => this.copyFeedback(false))
              Button('复制邮箱', { type: ButtonType.Normal }).id('feedback-copy-email').constraintSize({ minHeight: M.touchSize })
                .fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent).onClick(() => this.copyFeedback(true))
              Button('处理流程', { type: ButtonType.Normal }).id('feedback-guide').constraintSize({ minHeight: M.touchSize })
                .fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent).onClick(() => this.openGuide())
            }.width('100%')
            if (this.notice) { Text(this.notice).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')) }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-feedback-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
