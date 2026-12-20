import { KeyCode } from '@kit.InputKit';
import { ToolKind, ToolRailEntry, toolRailEntries, workbenchToolIcon } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

interface ToolShortcut {
  kind: ToolKind;
  key: string;
  code: KeyCode;
}

const SHORTCUTS: ToolShortcut[] = [
  { kind: 'browser', key: 'B', code: KeyCode.KEYCODE_B },
  { kind: 'terminal', key: 'T', code: KeyCode.KEYCODE_T },
  { kind: 'tree', key: 'F', code: KeyCode.KEYCODE_F },
  { kind: 'diff', key: 'D', code: KeyCode.KEYCODE_D },
  { kind: 'git', key: 'G', code: KeyCode.KEYCODE_G },
  { kind: 'ports', key: 'P', code: KeyCode.KEYCODE_P },
  { kind: 'side-chat', key: 'S', code: KeyCode.KEYCODE_S }
];

/** The empty pane and the tab strip's + button share one keyboard-scoped launcher. */
@Component
export struct WorkbenchToolPicker {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('appAccentColor') private accent: ResourceColor = $r('app.color.text_primary');
  @Prop remote: boolean = false;
  @Prop browser: boolean = false;
  @Prop activeId: string = '';
  @Prop activeKind: ToolKind = 'tree';
  @Prop compact: boolean = false;
  @Prop fullscreen: boolean = false;
  @Prop currentLabel: string = '';
  @State private hovered: string = '';
  onAdd: (kind: ToolKind, createNew: boolean) => void = () => {};
  onDismiss: () => void = () => {};
  onMaximize: () => void = () => {};

  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  private tools(): ToolShortcut[] {
    const entries = toolRailEntries(this.browser, this.remote);
    return SHORTCUTS.filter((item: ToolShortcut) => entries.some((entry: ToolRailEntry) => item.kind === entry.kind));
  }

  private title(kind: ToolKind): string {
    if (kind === 'browser') return this.localized($r('app.string.browser_title'));
    if (kind === 'tree') return this.localized($r('app.string.workspace_files_2'));
    if (kind === 'diff') return this.localized($r('app.string.workspace_changes'));
    if (kind === 'git') return this.localized($r('app.string.chat_tools_git'));
    if (kind === 'ports') return this.localized($r('app.string.workspace_ports'));
    if (kind === 'side-chat') return this.localized($r('app.string.side_chat_title'));
    return this.localized($r('app.string.workspace_new_terminal'));
  }

  private choose(kind: ToolKind): void {
    this.onAdd(kind, kind === 'terminal');
  }

  private handleKey(event: KeyEvent): boolean {
    if (event.metaKey || event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt']) ||
      event.getModifierKeyState?.(['Shift'])) return false;
    const item = this.tools().find((tool: ToolShortcut) => event.keyCode === tool.code);
    if (!item) return false;
    if (event.type === KeyType.Down) this.choose(item.kind);
    return true;
  }

  @Builder private option(id: string, icon: string, title: string, key: string, selected: boolean, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: M.spaceMd }) {
        WorkbenchIcon({ name: icon, iconSize: M.workbenchIcon, color: $r('app.color.text_primary') })
        Text(title).fontSize(M.typeLabel).fontColor($r('app.color.text_primary')).layoutWeight(1)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (selected) WorkbenchIcon({ name: 'check', iconSize: M.iconInline, color: this.accent })
        if (key) {
          Text(key).fontSize(M.typeCaption).fontColor($r('app.color.workbench_secondary')).textAlign(TextAlign.Center)
            .constraintSize({ minWidth: M.lineBody, minHeight: M.lineBody })
            .borderRadius(M.chipRadius).backgroundColor($r('app.color.workbench_tab'))
        }
      }.width('100%')
    }.id(id).width('100%').constraintSize({ minHeight: M.touchSize })
      .padding({ left: M.spaceMd, right: M.spaceMd, top: M.spaceSm, bottom: M.spaceSm })
      .borderRadius(M.controlRadius).hoverEffect(HoverEffect.None)
      .backgroundColor(this.hovered === id ? $r('app.color.workbench_tab') : Color.Transparent)
      .onHover((over: boolean) => { this.hovered = over ? id : ''; })
      .accessibilityText(title).accessibilitySelected(selected).onClick(action)
  }

  @Builder private separator() {
    Divider().color($r('app.color.subtle_border')).margin({ top: M.spaceSm, bottom: M.spaceXs })
  }

  build() {
    Scroll() {
      Column() {
        Text($r('app.string.wb_add_tool')).fontSize(M.typeLabel).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).margin({ bottom: M.spaceMd })
        ForEach(this.tools(), (tool: ToolShortcut) => {
          this.option('surface-' + tool.kind, workbenchToolIcon(tool.kind), this.title(tool.kind), tool.key,
            tool.kind !== 'terminal' && !!this.activeId && this.activeKind === tool.kind, () => this.choose(tool.kind))
        }, (tool: ToolShortcut) => tool.kind)
        if (this.compact) {
          this.separator()
          this.option('surface-fullscreen', this.fullscreen ? 'restore-diagonal' : 'maximize-diagonal',
            this.localized(this.fullscreen ? $r('app.string.workspace_exit_full_screen') :
              $r('app.string.workspace_show_current_tool_full_screen')), '', false, this.onMaximize)
          if (this.activeId) {
            this.option('surface-dismiss', 'close', this.localized(
              this.activeKind === 'terminal' ? $r('app.string.wb_end_terminal') : $r('app.string.workspace_close_tab'), this.currentLabel),
              '', false, this.onDismiss)
          }
        }
      }.width('100%').constraintSize({ maxWidth: 364 })
        .padding({ left: M.spaceLg, right: M.spaceLg, top: M.spaceLg, bottom: M.spaceLg + M.workbenchHeaderHeight })
    }.id('workspace-surface-picker').width('100%').height('100%').align(Alignment.Center)
      .scrollBar(BarState.Auto).onKeyEvent((event: KeyEvent) => this.handleKey(event))
  }
}
