import { WindowHeader } from './WindowHeader';
import { localized } from '../i18n/Localization';
import { ComponentMetrics as M } from '../model/ComponentMetrics';
import { WorkbenchIcon } from './WorkbenchIcon';
import { ProviderIcon } from './ProviderIcon';

/**
 * Shared page header: optional 44 vp back button, optional identity icon, title sized by level
 * (2 = category or tool root, 3 = editor or detail), optional description, one trailing action and
 * an accessory slot. The same row serves narrow and wide windows.
 */
@Component
export struct PageHeader {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop title: string = '';
  @Prop level: number = 2;
  @Prop settingsStyle: boolean = false;
  @Prop description: string = '';
  @Prop icon: string = '';
  @Prop provider: string = '';
  @Prop backVisible: boolean = false;
  @Prop backLabel: string = '';
  /** Full accessible name for the back button when a parent title alone is not enough. */
  @Prop backAccessibilityLabel: string = '';
  @Prop backId: string = 'page-header-back';
  @Prop actionLabel: string = '';
  @Prop actionIcon: string = 'plus';
  @Prop actionId: string = '';
  @Prop actionEnabled: boolean = true;
  @Prop actionMenu: MenuElement[] = [];
  @State private actionMenuOpen: boolean = false;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  onBack: () => void = (): void => {};
  onAction: () => void = (): void => {};
  @Builder private noAccessory() {}
  @BuilderParam accessory: () => void = this.noAccessory;

  private backName(): string {
    if (this.backAccessibilityLabel) return this.backAccessibilityLabel;
    return this.backLabel ? this.localized($r('app.string.settings_back_to_label'), this.backLabel) : this.localized($r('app.string.app_back_115'));
  }

  build() {
    WindowHeader({ desktopHeight: this.settingsStyle ? M.workbenchHeaderHeight : M.desktopHeaderHeight,
      separatorWidth: this.settingsStyle ? 0.5 : 0, separatorColor: $r('app.color.settings_divider') }) {
      Row({ space: this.settingsStyle ? M.spaceXs : M.spaceMd }) {
        if (this.backVisible) {
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'chevron-left', iconSize: M.iconAction, color: $r('app.color.text_secondary') })
          }.id(this.backId).width(M.touchSize).height(M.touchSize).flexShrink(0).padding(0)
            .backgroundColor(Color.Transparent).borderRadius(M.controlRadius)
            .accessibilityText(this.backName()).enabled(this.actionEnabled).onClick(this.onBack)
        }
        if (this.provider || this.icon) {
          Row() {
            if (this.provider) ProviderIcon({ provider: this.provider, iconSize: M.spaceXl })
            else WorkbenchIcon({ name: this.icon, iconSize: M.iconAction, color: $r('app.color.text_secondary') })
          }.width(M.touchSize).height(M.touchSize).flexShrink(0).justifyContent(FlexAlign.Center)
            .backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
        }
        Column({ space: M.spaceXs }) {
          Text(this.title).fontSize(this.settingsStyle ? M.typeLabel : this.level >= 3 ? M.pageNestedTitle : M.pageTitle)
            .fontWeight(this.settingsStyle ? FontWeight.Medium : FontWeight.Bold)
            .fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.description) Text(this.description).fontSize(M.typeCaption).lineHeight(M.lineCaption)
            .fontColor($r('app.color.text_secondary')).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.actionLabel) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: M.spaceXs }) {
              if (this.actionIcon) WorkbenchIcon({ name: this.actionIcon, iconSize: M.iconInline, color: this.accent })
              Text(this.actionLabel).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor(this.accent)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.id(this.actionId).constraintSize({ minHeight: M.touchSize, maxWidth: '42%' })
            .padding({ left: M.spaceMd, right: M.spaceMd, top: M.spaceSm, bottom: M.spaceSm }).borderRadius(M.controlRadius)
            .backgroundColor(Color.Transparent).enabled(this.actionEnabled).accessibilityText(this.actionLabel)
            .onClick((): void => {
              if (this.actionMenu.length > 0) this.actionMenuOpen = true;
              else this.onAction();
            })
            .bindMenu(this.actionMenuOpen && this.actionEnabled, this.actionMenu, { placement: Placement.BottomRight,
              onDisappear: (): void => { this.actionMenuOpen = false; } })
        }
        this.accessory()
      }.width('100%').alignItems(VerticalAlign.Center).constraintSize({ minHeight: this.settingsStyle ? M.workbenchHeaderHeight : M.touchSize })
      // A visible back button sits in the leading inset so its glyph lines up with the page content.
      .padding({ left: this.backVisible ? (this.settingsStyle ? M.spaceXs : M.spaceSm) : M.pageInset,
        right: this.settingsStyle && this.actionLabel ? M.spaceSm : M.pageInset,
        top: this.settingsStyle ? 0 : this.backVisible ? M.spaceSm : M.spaceXl, bottom: this.settingsStyle ? 0 : M.spaceLg })
    }
  }
}
