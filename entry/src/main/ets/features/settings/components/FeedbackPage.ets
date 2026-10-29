import { localized } from '../../../shared/i18n/Localization';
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
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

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
  @State private automaticConsentPending: boolean = false;
  @StorageProp('appDailyDiagnosticsStatus') private automaticStatus: string = this.localized($r('app.string.settings_off_automatic_diagnostics_are_neither_collected_nor_sent_71'));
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
    } catch (_) { this.error = this.localized($r('app.string.settings_cannot_read_the_draft_right_now_the_original_file_is_preserved_tr_440')); }
  }
  private draft(images: FeedbackImage[] = this.images): FeedbackDraft {
    return { kind: this.kind, message: this.message, contact: this.contact, images,
      diagnostics: this.diagnostics || undefined, updatedAt: Date.now() };
  }
  private collectDiagnostics(): void {
    this.diagnostics = FeedbackRuntime.diagnostics(); this.diagnosticsExpanded = true;
    if (!this.message.trim()) this.message = this.localized($r('app.string.settings_i_encountered_an_issue_while_using_the_app_please_help_investigat_114'));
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
      this.error = this.localized($r('app.string.settings_draft_not_saved_check_available_storage_space_and_retry_441'));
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
    } catch (error) { if (this.active) this.error = (error as Error).message || this.localized($r('app.string.settings_could_not_add_screenshot_try_again_442')); }
    finally { this.busy = false; }
  }
  private async removeImage(image: FeedbackImage): Promise<void> {
    if (!this.store || this.busy || this.sending) return;
    try {
      const next = this.images.filter((item: FeedbackImage) => item.id !== image.id);
      const draft = this.draft(next); this.store.save(draft);
      this.images = next; this.savedAt = draft.updatedAt; this.pending = false; this.error = '';
      await this.store.remove(image);
    } catch (_) { this.error = this.localized($r('app.string.settings_could_not_remove_screenshot_try_again_443')); }
  }
  private imageSource(image: FeedbackImage): string { return this.store ? 'file://' + this.store.imagePath(image) : ''; }
  private async composeMail(): Promise<void> {
    if (!this.store || !this.loaded || this.busy || this.sending) return;
    this.error = ''; this.notice = '';
    if (!this.message.trim()) { this.error = this.localized($r('app.string.settings_describe_the_issue_or_complaint_15')); return; }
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
            this.notice = ''; this.error = this.localized($r('app.string.settings_could_not_open_the_email_app_copy_the_content_and_email_address_t_444'));
          }
        },
        onResult: (): void => {}
      };
      await (this.getUIContext().getHostContext() as common.UIAbilityContext).startAbilityByType('mail', parameters, callback);
      if (this.active && attempt === this.mailAttempt && !failed) {
        this.notice = this.localized($r('app.string.settings_review_and_send_in_your_email_app_your_draft_is_preserved_check_d_445'));
      }
    } catch (_) {
      if (this.active && attempt === this.mailAttempt) this.error = this.localized($r('app.string.settings_could_not_prepare_the_email_check_screenshots_or_copy_the_content_446'));
    } finally { if (this.active && attempt === this.mailAttempt) this.sending = false; }
  }
  private async copyFeedback(emailOnly: boolean): Promise<void> {
    this.error = ''; this.notice = '';
    try {
      const text = emailOnly ? FEEDBACK_EMAIL : feedbackCopyText(this.draft(), BuildVersions.appVersion);
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      if (this.active) this.notice = emailOnly ? this.localized($r('app.string.settings_email_address_copied_447')) : this.localized($r('app.string.settings_text_copied_but_not_sent_add_screenshots_manually_in_your_email_a_448'));
    } catch (_) {
      if (this.active) this.error = !emailOnly && !this.message.trim() ? this.localized($r('app.string.settings_enter_the_details_first_449')) : this.localized($r('app.string.settings_could_not_copy_try_again_450'));
    }
  }
  private async openGuide(): Promise<void> {
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(FEEDBACK_GUIDE_URL); }
    catch (_) { if (this.active) this.error = this.localized($r('app.string.settings_cannot_open_the_handling_guide_contact_us_at_the_email_address_be_451')); }
  }
  private requestAutomaticDiagnostics(value: boolean): void {
    if (!value) { this.setAutomaticDiagnostics(false); return; }
    if (this.automaticDiagnostics || this.automaticConsentPending) return;
    this.automaticConsentPending = true;
    this.automaticDiagnostics = true;
    this.getUIContext().showAlertDialog({
      title: this.localized($r('app.string.settings_diagnostics_consent_title')),
      message: this.localized($r('app.string.settings_diagnostics_daily_consent')),
      primaryButton: { value: this.localized($r('app.string.settings_diagnostics_agree_enable')), action: (): void => {
        this.automaticConsentPending = false;
        if (this.active) this.setAutomaticDiagnostics(true);
      } },
      secondaryButton: { value: this.localized($r('app.string.settings_diagnostics_cancel')), action: (): void => this.cancelAutomaticConsent() },
      cancel: (): void => this.cancelAutomaticConsent()
    });
  }
  private cancelAutomaticConsent(): void {
    this.automaticConsentPending = false;
    this.automaticDiagnostics = AppStorage.get<boolean>('appDailyDiagnosticsEnabled') ?? false;
  }
  private setAutomaticDiagnostics(value: boolean): void {
    this.automaticDiagnostics = value; this.automaticError = '';
    try { AppDiagnosticsRuntime.setEnabled(value); }
    catch (error) { this.automaticError = (error as Error).message; }
    this.automaticDiagnostics = AppStorage.get<boolean>('appDailyDiagnosticsEnabled') ?? false;
  }
  private automaticStatusText(): string {
    this.appLanguageRevision;
    this.automaticStatus;
    return AppDiagnosticsRuntime.statusText();
  }
  @Builder private automaticDiagnosticsSection() {
    Column({ space: M.spaceSm }) {
      Row({ space: M.spaceMd }) {
        Text(this.localized($r('app.string.settings_allow_automatic_daily_error_reports_452'))).fontSize(M.typeBody).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.automaticDiagnostics }).id('feedback-automatic-diagnostics').enabled(!this.automaticConsentPending)
          .constraintSize({ minWidth: M.touchSize, minHeight: M.touchSize }).accessibilityText(this.localized($r('app.string.settings_allow_automatic_daily_error_reports_452')))
          .onChange((value: boolean): void => this.requestAutomaticDiagnostics(value))
      }.width('100%').constraintSize({ minHeight: M.touchSize })
      Text(this.localized($r('app.string.settings_off_by_default_when_enabled_error_codes_stages_counts_versions_an_453')))
        .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
      Text(this.localized($r('app.string.settings_at_most_one_automatic_report_per_installation_per_utc_day_with_at_454')))
        .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
      Text(this.automaticError || this.automaticStatusText()).id('feedback-automatic-status').fontSize(M.typeCaption).lineHeight(M.lineCaption)
        .fontColor(this.automaticError ? $r('app.color.error_color') : $r('app.color.text_secondary'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: M.spaceMd })
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private kindOption(kind: FeedbackKind, title: string, icon: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 5 }) {
        WorkbenchIcon({ name: icon, iconSize: 16, color: this.kind === kind ? this.accent : $r('app.color.text_secondary') })
        Text(title).fontSize(M.typeCaption).maxLines(2).layoutWeight(1).textAlign(TextAlign.Center).fontColor(this.kind === kind ? this.accent : $r('app.color.text_primary'))
      }.width('100%').padding({ left: 8, right: 8 }).justifyContent(FlexAlign.Center)
    }.id('feedback-kind-' + kind).constraintSize({ minHeight: M.touchSize }).layoutWeight(1)
      .padding({ top: M.spaceSm, bottom: M.spaceSm }).borderRadius(9)
      .backgroundColor(this.kind === kind ? this.accentBackground : $r('app.color.raised_background'))
      .accessibilityText(title + (this.kind === kind ? this.localized($r('app.string.settings_selected_325')) : ''))
      .onClick(() => { this.kind = kind; this.changed(); })
  }
  build() {
    Column() {
      SettingsHeader({ title: this.localized($r('app.string.settings_feedback_complaints_65')), backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        Column({ space: 16 }) {
          this.automaticDiagnosticsSection()
          Column({ space: 14 }) {
            Text(this.localized($r('app.string.settings_feedback_type_456'))).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Row({ space: 8 }) { this.kindOption('issue', this.localized($r('app.string.settings_issue_457')), 'bug'); this.kindOption('feature', this.localized($r('app.string.settings_feature_suggestion_12')), 'plus'); this.kindOption('experience', this.localized($r('app.string.settings_user_experience_13')), 'chat') }.width('100%')
            Row({ space: M.spaceSm }) { this.kindOption('complaint', this.localized($r('app.string.settings_report_a_complaint_9')), 'chat'); this.kindOption('privacy', this.localized($r('app.string.settings_personal_information_458')), 'lock'); this.kindOption('security', this.localized($r('app.string.settings_security_issue_11')), 'shield') }.width('100%')
            Row() {
              Text(this.localized($r('app.string.settings_description_459'))).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
              Text(this.message.length + ' / 2000').fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
            }.width('100%')
            TextArea({ text: this.message, placeholder: this.localized($r('app.string.settings_what_happened_what_would_you_like_improved_for_issues_include_the_460')) })
              .id('feedback-message').width('100%').height(176).fontSize(M.typeBody).maxLength(2000)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).borderRadius(10)
              .onChange((value: string) => { this.message = value; this.changed(); })
            Text(this.localized($r('app.string.settings_include_steps_and_expected_results_do_not_include_passwords_priva_461')))
              .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
            Column({ space: M.spaceXs }) {
              Text(this.localized($r('app.string.settings_diagnostics_462'))).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              Text(this.diagnostics ? this.localized($r('app.string.settings_redacted_error_summaries_error_codes_and_runtime_information_are__463')) : this.localized($r('app.string.settings_collect_versions_system_information_and_redacted_error_summaries__464')))
                .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
              Flex({ wrap: FlexWrap.Wrap }) {
                if (this.diagnostics) {
                  Button(this.diagnosticsExpanded ? this.localized($r('app.string.settings_collapse_diagnostics_465')) : this.localized($r('app.string.settings_view_diagnostics_466')), { type: ButtonType.Normal }).id('feedback-view-diagnostics')
                    .constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent)
                    .onClick(() => { this.diagnosticsExpanded = !this.diagnosticsExpanded; })
                  Button(this.localized($r('app.string.settings_remove_diagnostics_467')), { type: ButtonType.Normal }).id('feedback-remove-diagnostics')
                    .constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent)
                    .onClick(() => { this.diagnostics = ''; this.diagnosticsExpanded = false; this.changed(); })
                }
                Button(this.diagnostics ? this.localized($r('app.string.settings_collect_again_468')) : this.localized($r('app.string.settings_collect_diagnostics_469')), { type: ButtonType.Normal }).id('feedback-collect-diagnostics')
                  .constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent)
                  .onClick(() => this.collectDiagnostics())
              }.width('100%')
              if (this.diagnostics && this.diagnosticsExpanded) {
                Text(this.diagnostics).id('feedback-diagnostics').fontSize(M.typeCaption).lineHeight(M.lineCaption)
                  .fontColor($r('app.color.text_secondary')).width('100%').copyOption(CopyOptions.InApp)
              }
            }.width('100%').alignItems(HorizontalAlign.Start)
            Row() {
              Text(this.localized($r('app.string.settings_screenshots_470'))).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
              Text(this.localized($r('app.string.settings_optional_up_to_3_5_mb_each_471'))).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
            }.width('100%')
            ForEach(this.images, (image: FeedbackImage) => {
              Row({ space: 10 }) {
                Image(this.imageSource(image)).width(48).height(48).borderRadius(7).objectFit(ImageFit.Cover)
                Text(image.name).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close', iconSize: 18 }) }
                  .width(44).height(44).padding(0).backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.settings_remove_screenshot_named'), image.name))
                  .enabled(!this.busy).onClick(() => this.removeImage(image))
              }.width('100%')
            }, (image: FeedbackImage) => image.id)
            if (this.images.length < 3) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) { WorkbenchIcon({ name: 'plus', iconSize: 18 }); Text(this.busy ? this.localized($r('app.string.settings_adding_473')) : this.localized($r('app.string.settings_add_screenshot_474'))).fontSize(M.typeBody).fontColor($r('app.color.text_secondary')) }
              }.id('feedback-add-image').width('100%').height(52).borderRadius(10).backgroundColor(Color.Transparent)
                .border({ width: 1, radius: 10, color: $r('app.color.divider_color'), style: BorderStyle.Dashed }).enabled(!this.busy).onClick(() => this.addImages())
            }
            Text(this.localized($r('app.string.settings_contact_details_optional_475'))).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            TextInput({ text: this.contact, placeholder: this.localized($r('app.string.settings_email_or_other_contact_details_476')) }).id('feedback-contact').height(44).maxLength(120).fontSize(M.typeBody)
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.contact = value; this.changed(); })
          }.width('100%').padding({ bottom: M.spaceLg }).alignItems(HorizontalAlign.Start).enabled(this.loaded && !this.sending)
          if (this.error) {
            Text(this.error).fontSize(M.typeCaption).fontColor($r('app.color.error_color'))
            if (!this.loaded) Button(this.localized($r('app.string.settings_reload_148'))).height(44).onClick(() => this.load())
          }
          Row({ space: 8 }) {
            WorkbenchIcon({ name: this.error ? 'refresh' : this.pending ? 'history' : 'check', iconSize: 16, color: $r('app.color.text_muted') })
            Text(!this.loaded ? this.localized($r('app.string.settings_cannot_read_the_draft_right_now_477')) : this.pending ? this.error ? this.localized($r('app.string.settings_draft_not_saved_478')) : this.localized($r('app.string.settings_saving_draft_479')) : this.savedAt > 0 ? this.localized($r('app.string.settings_draft_saved_automatically_on_this_device_480')) : this.localized($r('app.string.settings_your_draft_is_saved_automatically_as_you_type_481')))
              .fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            if (this.pending && this.error && this.loaded) Button(this.localized($r('app.string.settings_retry_save_482')), { type: ButtonType.Normal }).id('feedback-save').height(44)
              .padding({ left: 12, right: 12 }).borderRadius(10).backgroundColor($r('app.color.raised_background'))
              .fontColor(this.accent).fontSize(M.typeBody).onClick(() => this.flush(true))
          }.width('100%').constraintSize({ minHeight: 44 })
          Column({ space: M.spaceSm }) {
            Text(this.localized($r('app.string.settings_recipient_email_483'))).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
            Text(FEEDBACK_EMAIL).fontSize(M.typeBody).fontColor($r('app.color.text_primary')).copyOption(CopyOptions.InApp)
            Text(this.localized($r('app.string.settings_opening_email_passes_your_description_retained_diagnostic_summary_484')))
              .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
            Button(this.sending ? this.localized($r('app.string.settings_preparing_email_485')) : this.localized($r('app.string.settings_open_email_and_compose_486')), { type: ButtonType.Normal }).id('feedback-compose-mail')
              .width('100%').constraintSize({ minHeight: M.touchSize }).borderRadius(M.controlRadius).fontSize(M.typeBody)
              .backgroundColor(this.accent).fontColor(this.accentContent).enabled(this.loaded && !this.busy && !this.sending)
              .onClick(() => this.composeMail())
            Flex({ wrap: FlexWrap.Wrap }) {
              Button(this.localized($r('app.string.settings_copy_content_487')), { type: ButtonType.Normal }).id('feedback-copy-content').constraintSize({ minHeight: M.touchSize })
                .fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent).enabled(this.loaded && !this.sending)
                .onClick(() => this.copyFeedback(false))
              Button(this.localized($r('app.string.settings_copy_email_address_488')), { type: ButtonType.Normal }).id('feedback-copy-email').constraintSize({ minHeight: M.touchSize })
                .fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent).onClick(() => this.copyFeedback(true))
              Button(this.localized($r('app.string.settings_handling_process_489')), { type: ButtonType.Normal }).id('feedback-guide').constraintSize({ minHeight: M.touchSize })
                .fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor(this.accent).onClick(() => this.openGuide())
            }.width('100%')
            if (this.notice) { Text(this.notice).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')) }
          }.width('100%').alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-feedback-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
