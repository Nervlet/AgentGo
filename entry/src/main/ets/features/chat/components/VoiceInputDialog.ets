import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { VoiceInputService } from '../service/VoiceInputService';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

/** The microphone session belongs to this explicitly opened dialog, never to layout changes. */
@Component
export struct VoiceInputDialog {
  @StorageProp('appAccentColor') private appAccent: string = '#355ADB';
  @StorageProp('appAccentContent') private appAccentContent: string = '#FFFFFF';
  @Prop viewportWidth: number = 700;
  @Prop taskId: string = '';
  onText: (taskId: string, text: string) => void = (_taskId: string, _text: string): void => {};
  onClose: () => void = (): void => {};
  onCompleted: () => void = (): void => {};
  @State private voiceStatus: string = '正在准备';
  @State private voiceBusy: boolean = false;
  @State private voiceSeconds: number = 0;
  private voice?: VoiceInputService;
  private timer: number = -1;
  private generation: number = 0;
  private dialogScroller: Scroller = new Scroller();

  aboutToAppear(): void { this.startVoice(); }
  aboutToDisappear(): void {
    this.generation += 1; this.clearTimer(); this.voice?.cancel().catch(() => {});
  }
  private clearTimer(): void {
    if (this.timer !== -1) clearInterval(this.timer);
    this.timer = -1;
  }
  private async startVoice(): Promise<void> {
    if (this.voiceBusy) return;
    const generation = ++this.generation; const taskId = this.taskId;
    this.voiceStatus = '正在准备'; this.voiceBusy = true; this.voiceSeconds = 0;
    if (!this.voice) this.voice = new VoiceInputService(this.getUIContext().getHostContext() as common.UIAbilityContext);
    try {
      await this.voice.start((text: string) => {
        if (generation === this.generation) this.onText(taskId, text);
      }, (status: string) => {
        if (generation !== this.generation) return;
        this.voiceStatus = status;
        if (status === '正在聆听' && this.timer === -1) this.timer = setInterval(() => { this.voiceSeconds += 1; }, 1000);
        if (status === '结束' || status === '已取消' || status.startsWith('识别失败：')) {
          this.voiceBusy = false; this.clearTimer();
          if (status === '结束') this.onCompleted();
        }
      });
    } catch (error) {
      if (generation !== this.generation) return;
      this.voiceBusy = false; this.clearTimer();
      this.voiceStatus = (error as BusinessError).message || '当前设备暂时无法使用语音输入';
    }
  }
  private async finishVoice(): Promise<void> {
    const generation = this.generation;
    try { await this.voice?.finish(); } catch (error) {
      if (generation === this.generation) this.voiceStatus = (error as BusinessError).message || '识别失败，请重试';
    }
  }

  build() {
    Column() {
      Row() {
        Text('语音输入')
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close' }) }
          .id('dialog-close').width(44).height(44).padding(0).borderRadius(6).backgroundColor(Color.Transparent)
          .accessibilityText('关闭并返回上一层').onClick(() => this.onClose())
      }.height(48).width('100%').padding({ left: 16, right: 4 })
      Scroll(this.dialogScroller) {
        Column() {
          Column({ space: 16 }) {
            WorkbenchIcon({ name: 'mic', iconSize: 32 })
            Text(this.voiceStatus).fontSize(14).fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
            if (this.voiceBusy) Text(`${this.voiceSeconds} 秒`).fontSize(13).fontColor($r('app.color.text_secondary'))
            Text('普通话 · 系统识别，转成文字并保存为本机草稿').fontSize(12)
              .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
            Row({ space: 12 }) {
              Button('取消', { type: ButtonType.Normal }).height(44).layoutWeight(1)
                .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
                .onClick(() => this.onClose())
              if (this.voiceBusy) {
                Button('完成转写', { type: ButtonType.Normal }).height(44).layoutWeight(1)
                  .backgroundColor(this.appAccent).fontColor(this.appAccentContent)
                  .enabled(this.voiceStatus === '正在聆听').onClick(() => { this.finishVoice(); })
              } else {
                Button({ type: ButtonType.Normal }) {
                  ActionLabel({ label: '重试', icon: 'refresh', color: this.appAccentContent, textSize: 13 })
                }.accessibilityText('重试').height(44).layoutWeight(1)
                  .backgroundColor(this.appAccent).fontColor(this.appAccentContent)
                  .onClick(() => { this.startVoice(); })
              }
            }.width('100%')
          }.width('100%').padding(24)
        }
      }.width('100%').constraintSize({ maxHeight: '80%' }).scrollBar(BarState.Auto)
    }.id('workbench-dialog').width(Math.min(440, this.viewportWidth - 24)).constraintSize({ maxHeight: '94%' })
      .borderRadius(14).backgroundColor($r('app.color.panel_background')).clip(true)
  }
}
