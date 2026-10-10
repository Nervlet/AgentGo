import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** Native, authenticated read-only preview. Never bind plaintext to an editor, draft, log or model result. */
@Component
export struct SavedSecretView {
  @Prop viewId: string = '';
  @Prop label: string = '';
  @Prop @Watch('hide') identity: string = '';
  @Prop @Watch('availabilityChanged') available: boolean = true;
  load: () => Promise<string> = async (): Promise<string> => '';
  @State private content: string = '';
  @State private truncated: boolean = false;
  @State private reading: boolean = false;
  @State private error: string = '';
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  private active: boolean = false;
  private request: number = 0;
  private authenticating: number = -1;
  private lockTimer: number = -1;
  aboutToAppear(): void {
    this.active = true;
    this.lockTimer = setInterval((): void => {
      if (this.content && !CredentialRuntime.vault().isUnlocked()) this.hide();
    }, 1000);
  }
  aboutToDisappear(): void { this.active = false; this.hide(); if (this.lockTimer !== -1) clearInterval(this.lockTimer); this.lockTimer = -1; }
  private hide(): void { this.request++; this.content = ''; this.truncated = false; this.error = ''; this.reading = false; }
  private availabilityChanged(): void { if (!this.available) this.hide(); }
  private foregroundChanged(): void {
    if (this.foreground) return;
    // The system authentication sheet may briefly background the app. It contains no plaintext yet.
    if (this.authenticating === this.request) { this.content = ''; this.truncated = false; this.error = ''; }
    else this.hide();
  }
  private current(request: number, identity: string): boolean {
    return this.active && this.foreground && this.available && request === this.request && identity === this.identity;
  }
  private async toggle(): Promise<void> {
    if (this.content) { this.hide(); return; }
    if (this.reading || !this.active || !this.foreground || !this.available) return;
    const request = ++this.request, identity = this.identity;
    this.reading = true; this.error = ''; this.authenticating = request;
    try {
      await CredentialRuntime.vault().unlock();
      if (this.authenticating === request) this.authenticating = -1;
      if (!this.current(request, identity)) return;
      let value = await this.load();
      try {
        if (!this.current(request, identity) || !CredentialRuntime.vault().isUnlocked()) return;
        if (typeof value !== 'string' || !value) { this.error = '没有可查看的已保存内容'; return; }
        this.content = value.slice(0, 65536); this.truncated = value.length > 65536;
      } finally { value = ''; }
    } catch (_) {
      if (this.current(request, identity)) this.error = '未能查看。请完成身份验证，或重新读取最新配置后重试。';
    } finally {
      if (this.authenticating === request) this.authenticating = -1;
      if (request === this.request) this.reading = false;
    }
  }
  build() {
    Column({ space: M.spaceSm }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: M.spaceSm }) {
          WorkbenchIcon({ name: this.content ? 'eye-off' : 'eye', iconSize: M.iconAction, color: this.accent })
          Text(this.reading ? '正在读取…' : (this.content ? '隐藏已保存的' : '查看已保存的') + this.label)
            .fontSize(M.typeBody).fontColor(this.accent).layoutWeight(1)
        }.width('100%')
      }.id(this.viewId).constraintSize({ minHeight: M.touchSize }).width('100%').padding(M.spaceSm)
        .backgroundColor(Color.Transparent).accessibilityText((this.content ? '隐藏已保存的' : '查看已保存的') + this.label)
        .enabled(this.available && !this.reading).onClick((): void => { this.toggle(); })
      if (this.content) {
        Scroll() {
          Text(this.content).id(this.viewId + '-content').width('100%').fontSize(M.typeBody).lineHeight(M.lineBody)
            .fontColor($r('app.color.text_primary')).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.None)
        }.constraintSize({ maxHeight: 240 }).width('100%').padding(M.spaceMd).backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
        Text(this.truncated ? '内容较大，仅预览前 65,536 个字符；不会改动已保存内容。' : '只读查看，不会修改配置；离开页面、切后台或锁定后自动隐藏。')
          .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
      }
      if (this.error) Text(this.error).id(this.viewId + '-error').fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.error_color'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
