import { common } from '@kit.AbilityKit';
import { localized } from '../../../shared/i18n/Localization';
import { HiShellLink } from '../../../core/ssh/HiShellLink';
import { writeLocalPlainText } from '../../../shared/components/LocalSelectionCopy';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

/** Only mounted for a stopped service. Reconnect the visible session, never replay input or file operations. */
@Component
export struct HiShellStart {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop retry: boolean = false;
  onReady: () => void = (): void => {};
  @State private copied: boolean = false;
  @State private error: Resource | undefined = undefined;
  private timer: number = -1;
  @Prop @Watch('scriptChanged') uri: string = HiShellLink.scriptUri();
  @State private command: string = HiShellLink.command();

  private scriptChanged(): void {
    this.command = HiShellLink.command();
    this.copied = false;
    this.error = undefined;
  }

  private text(resource: Resource): string {
    this.appLanguageRevision;
    return localized(resource);
  }

  aboutToAppear(): void {
    if (this.retry && (HiShellLink.paired() || HiShellLink.pending())) this.wait();
  }
  aboutToDisappear(): void { clearTimeout(this.timer); this.timer = -1; }

  private wait(): void {
    this.timer = setTimeout(async () => {
      const running = await HiShellLink.check().then(status => status === 'running').catch(() => false);
      if (this.timer === -1) return;
      if (running) this.onReady();
      else this.wait();
    }, 2000);
  }

  private async locate(): Promise<void> {
    this.error = undefined;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.openLink('filemanager://openDirectory', { parameters: { fileUri: this.uri } });
    } catch (_) { this.error = $r('app.string.settings_hishell_locate_failed'); }
  }
  private copy(): void {
    this.error = undefined;
    try { writeLocalPlainText(this.command); this.copied = true; }
    catch (_) { this.error = $r('app.string.workspace_copy_failed'); }
  }
  build() {
    Column({ space: M.spaceXs }) {
      if (!this.uri) {
        FormFeedback({ neutral: true, message: this.text($r('app.string.settings_hishell_recover_hint')) })
      }
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
        if (this.command) {
          FormAction({ actionId: 'hishell-copy', icon: this.copied ? 'check' : 'copy', compact: true,
            label: this.text(this.copied ? $r('app.string.settings_hishell_copied') : $r('app.string.settings_hishell_copy')),
            onAction: () => this.copy() }).margin({ right: M.spaceMd })
        }
        if (this.uri) {
          FormAction({ actionId: 'hishell-locate', icon: 'folder', quiet: true, compact: true,
            label: this.text($r('app.string.settings_hishell_locate')), onAction: () => this.locate() })
        }
      }.width('100%')
      if (this.error) FormFeedback({ message: this.text(this.error), error: true })
    }.alignItems(HorizontalAlign.Start).width('100%')
  }
}
