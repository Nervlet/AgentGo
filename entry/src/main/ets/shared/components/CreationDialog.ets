import { localized } from '../i18n/Localization';
import { WorkbenchIcon } from './WorkbenchIcon';

/** One modal surface for creation, its nested project/location editor and chat/project management. */
@Component
export struct CreationDialog {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop title: string = '';
  @Prop dialogWidth: number = 440;
  @Prop dialogHeight: number = 520;
  @Prop back: boolean = false;
  @Prop busy: boolean = false;
  // Content-sized dialogs grow with their body up to dialogHeight; the body scrolls beyond that.
  @Prop fitContent: boolean = false;
  @BuilderParam body: () => void;
  @BuilderParam footer: () => void;
  onDismiss: () => void = (): void => {};

  build() {
    Column({ space: 0 }) {
      Row({ space: 4 }) {
        if (this.back) {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('creation-dialog-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .enabled(!this.busy).accessibilityText(this.localized($r('app.string.app_go_back_one_step_131'))).onClick(this.onDismiss)
        }
        Text(this.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (!this.back) {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close', iconSize: 20 }) }
            .id('creation-dialog-close').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .enabled(!this.busy).accessibilityText(this.localized($r('app.string.app_close_132')) + this.title).onClick(this.onDismiss)
        }
      }.width('100%').height(52).padding({ left: this.back ? 4 : 16, right: 4 })
        .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
      Column() { this.body() }.width('100%').layoutWeight(this.fitContent ? 0 : 1).clip(true)
      this.footer()
    }.id('creation-dialog').width(this.dialogWidth).height(this.fitContent ? 'auto' : this.dialogHeight)
      .constraintSize({ maxHeight: this.dialogHeight })
      .borderRadius(16).clip(true).backgroundColor($r('app.color.panel_background'))
      .border({ width: 0.5, color: $r('app.color.divider_color') })
      .focusScopeId('creation-dialog', true)
  }
}
