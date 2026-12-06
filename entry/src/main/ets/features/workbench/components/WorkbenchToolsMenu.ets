import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { IconButton } from '../../../shared/components/IconButton';
import { ToolKind, ToolRailEntry, toolRailEntries } from '../../../core/workspace/WorkbenchModels';

/** Tool switching stays in the conversation header; pane actions live with the tool. */
@Component
export struct WorkbenchToolsMenu {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('appAccentColor') private accent: ResourceColor = $r('app.color.text_secondary');
  @Prop buttonId: string = 'chat-open-tools';
  @Prop kind: ToolKind = 'tree';
  @Prop open: boolean = false;
  @Prop remote: boolean = false;
  @Prop browser: boolean = false;
  @State private hoveredKind: string = '';
  @State private menuOpen: boolean = false;
  onOpen: () => void = (): void => {};
  onSelect: (kind: ToolKind) => void = (_kind: ToolKind): void => {};

  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision; return localized(resource, ...args);
  }
  private entries(): ToolRailEntry[] {
    this.appLanguageRevision;
    return toolRailEntries(this.browser).filter((entry: ToolRailEntry): boolean => this.remote || entry.kind === 'tree' || entry.kind === 'browser');
  }
  private label(entry: ToolRailEntry): string {
    if (entry.kind === 'tree') return this.localized($r('app.string.workspace_files_2'));
    if (entry.kind === 'browser') return this.localized($r('app.string.browser_title'));
    if (entry.kind === 'git') return this.localized($r('app.string.chat_tools_git'));
    return entry.label;
  }
  @Builder private entryLabel(entry: ToolRailEntry) {
    Row({ space: M.spaceSm }) {
      WorkbenchIcon({ name: entry.kind === 'ports' || entry.kind === 'browser' ? 'link' : entry.kind, iconSize: M.iconInline })
      Text(this.label(entry)).fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
        .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.open && entry.kind === this.kind) WorkbenchIcon({ name: 'check', iconSize: M.iconInline, color: this.accent })
    }.constraintSize({ minHeight: M.touchSize })
  }
  @Builder private menu() {
    Menu() {
      ForEach(this.entries(), (entry: ToolRailEntry) => {
        MenuItem(this.entryLabel(entry)).id('chat-tools-' + entry.kind)
          .backgroundColor(this.hoveredKind === entry.kind ? $r('app.color.component_chip') : Color.Transparent)
          .borderRadius(M.controlRadius)
          .onHover((hovered: boolean): void => { this.hoveredKind = hovered ? entry.kind : ''; })
          .accessibilityText(this.open && entry.kind === this.kind ?
            this.localized($r('app.string.workspace_selected_label'), this.label(entry)) : this.label(entry))
          .onClick((): void => { this.menuOpen = false; this.onSelect(entry.kind); })
      }, (entry: ToolRailEntry): string => entry.id)
    }.width(M.toolsMenuPopupWidth)
  }
  build() {
    IconButton({ buttonId: this.buttonId, icon: 'more', subtleHover: true,
      label: this.localized($r('app.string.chat_tools_menu')),
      onAction: (): void => { this.hoveredKind = ''; this.onOpen(); this.menuOpen = true; } })
      .bindMenu(this.menuOpen, this.menu, { placement: Placement.BottomRight,
        onDisappear: (): void => { this.menuOpen = false; this.hoveredKind = ''; } })
  }
}
