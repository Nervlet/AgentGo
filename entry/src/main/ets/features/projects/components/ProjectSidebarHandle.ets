import { localized } from '../../../shared/i18n/Localization';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** A small edge affordance with a full touch target, shared by docked and drawer layouts. */
@Component
export struct ProjectSidebarHandle {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop expanded: boolean = false;
  onToggle: () => void = () => {};

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Stack({ alignContent: this.expanded ? Alignment.Center : Alignment.Start }) {
        Row() {
          WorkbenchIcon({ name: this.expanded ? 'chevron-left' : 'chevron-right', iconSize: 14,
            color: $r('app.color.text_secondary') })
        }.width(20).height(38).justifyContent(FlexAlign.Center).borderRadius(10)
          .backgroundColor($r('app.color.sidebar_handle_background'))
          .border({ width: 0.5, color: $r('app.color.divider_color') })
      }.width(44).height(56)
    }.id('project-sidebar-handle').width(44).height(56).padding(0)
      .hoverEffect(HoverEffect.None)
      .backgroundColor(Color.Transparent).accessibilityText(this.expanded ? this.localized($r('app.string.chat_collapse_projects')) : this.localized($r('app.string.chat_expand_projects')))
      .onClick(this.onToggle)
  }
}
