import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { AppKeyboardFocus, ShortcutKeyLatch, plainEscape, switcherKey } from '../../../shared/model/AppKeyboard';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { IconButton } from '../../../shared/components/IconButton';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SessionAvatar } from '../../../shared/components/SessionAvatar';
import { sessionAvatarLabel, sessionAvatarTone } from '../../../shared/model/SessionAvatar';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession } from '../../../core/workspace/WorkbenchModels';
import { ToolRailEntry, workbenchToolIcon } from '../../../core/workspace/WorkbenchModels';
import { QuickSwitchItem, quickSwitchItems } from '../model/QuickSwitch';

/** The normal workbench stays mounted behind this temporary keyboard navigation surface. */
@Component
export struct QuickSwitcher {
  @StorageProp('appLanguageRevision') @Watch('entriesChanged') private appLanguageRevision: number = 0;
  @Prop @Watch('entriesChanged') hosts: HostProfile[] = [];
  @Prop @Watch('entriesChanged') projects: ProjectProfile[] = [];
  @Prop @Watch('entriesChanged') tasks: TaskSession[] = [];
  @Prop @Watch('entriesChanged') recent: string[] = [];
  @Prop @Watch('entriesChanged') taskId: string = '';
  @Prop @Watch('entriesChanged') tools: ToolRailEntry[] = [];
  @Prop viewportWidth: number = 640;
  @Prop viewportHeight: number = 600;
  onChoose: (item: QuickSwitchItem) => void = (): void => {};
  onClose: () => void = (): void => {};
  @State private query: string = '';
  @State private hostFilter: string = '';
  @State private selected: number = 0;
  @State private entriesRevision: number = 0;
  private entriesSignature: string = '';
  @State private entries: QuickSwitchItem[] = [];
  private mounted: boolean = false;
  private composing: boolean = false;
  private searchFocused: boolean = false;
  private owner: number = AppKeyboardFocus.nextOwner();
  private frame: FrameUpdate = new FrameUpdate(true);
  private keys: ShortcutKeyLatch = new ShortcutKeyLatch();
  private scroller: ListScroller = new ListScroller();
  private localized(resource: Resource): string { this.appLanguageRevision; return localized(resource); }
  private items(): QuickSwitchItem[] {
    this.appLanguageRevision;
    const results = quickSwitchItems(this.hosts, this.projects, this.tasks, this.recent, this.query, this.hostFilter,
      this.localized($r('app.string.chat_phone')), this.localized($r('app.string.quick_switch_new_global')));
    if (!this.taskId || this.hostFilter || !this.query.trim()) return results;
    const actions: QuickSwitchItem[] = [];
    const query = this.query.trim().toLocaleLowerCase();
    this.tools.forEach((tool: ToolRailEntry) => {
      if (tool.kind === 'terminal') return;
      if (!(tool.label + ' ' + tool.kind).toLocaleLowerCase().includes(query)) return;
      actions.push({ id: 'tool-' + tool.id, kind: 'tool', tool: tool.kind, label: tool.label,
        detail: this.localized($r('app.string.wb_tool_action')), hostId: '', targetId: this.taskId });
    });
    return actions.concat(results);
  }
  aboutToAppear(): void { this.entriesChanged(); this.mounted = true; this.focusSearch(); }
  aboutToDisappear(): void { this.mounted = false; this.frame.cancel(); this.keys.clear(); AppKeyboardFocus.release(this.owner); }
  private entriesChanged(): void {
    const rows = this.items();
    const signature = JSON.stringify(rows);
    if (signature === this.entriesSignature) return;
    const selectedId = this.entries[this.selected]?.id;
    const next = this.mounted ? rows.findIndex((item: QuickSwitchItem): boolean => item.id === selectedId) : 0;
    this.selected = next >= 0 ? next : Math.max(0, Math.min(this.selected, rows.length - 1));
    this.entries = rows; this.entriesSignature = signature; this.entriesRevision++;
  }
  private rememberEntries(): void {
    this.entries = this.items(); this.entriesSignature = JSON.stringify(this.entries);
  }
  private focusSearch(): void {
    this.frame.request(this.getUIContext(), (): void => {
      try { this.getUIContext().getFocusController().requestFocus('quick-switch-search'); } catch { }
    });
  }
  private changed(value: string, preview?: PreviewText): void {
    this.query = value; this.composing = (preview?.value.length ?? 0) > 0; this.selected = 0; this.rememberEntries();
    try { this.scroller.scrollToIndex(0); } catch { }
  }
  private choose(item: QuickSwitchItem): void {
    if (item.kind === 'host' || item.kind === 'local') {
      this.hostFilter = item.hostId; this.query = ''; this.selected = 0; this.rememberEntries(); this.focusSearch();
    } else this.onChoose(item);
  }
  private back(): void { this.hostFilter = ''; this.query = ''; this.selected = 0; this.rememberEntries(); this.focusSearch(); }
  private handleKey(event: KeyEvent): boolean {
    if (event.type === KeyType.Up) return this.keys.release(event.keyCode);
    if (this.keys.has(event.keyCode)) return true;
    if (this.composing) return false;
    if (plainEscape(event)) {
      if (event.type === KeyType.Down && this.keys.press(event.keyCode)) this.onClose();
      return true;
    }
    if (!this.searchFocused) return false;
    const action = switcherKey(event);
    if (!action) return false;
    if (event.type !== KeyType.Down) return true;
    const items = this.entries;
    if (!items.length) return true;
    if (action === 'choose') {
      if (this.keys.press(event.keyCode)) this.choose(items[Math.min(this.selected, items.length - 1)]);
    } else {
      this.selected = (this.selected + (action === 'next' ? 1 : -1) + items.length) % items.length;
      try { this.scroller.scrollToIndex(this.selected); } catch { }
    }
    return true;
  }
  private scopeName(): string {
    if (this.hostFilter === 'local') return this.localized($r('app.string.chat_phone'));
    return this.hosts.find((host: HostProfile) => host.id === this.hostFilter)?.name ?? '';
  }

  private panelTop(): number {
    // Keep the input stationary when filtering shrinks the results.
    return Math.max(0, (this.viewportHeight - M.quickSwitcherMaxHeight) / 3);
  }

  private panelHeight(): number {
    const rows = Math.min(8, Math.max(1, this.entries.length));
    const desired = M.rowMinHeight + M.spaceSm * 2 + rows * M.touchSize + (this.showHints() && this.entries.length ? M.spaceSection : 0);
    return Math.max(M.touchSize, Math.min(M.quickSwitcherMaxHeight, desired, this.viewportHeight - this.panelTop() - M.spaceSm));
  }

  private showHints(): boolean {
    return this.viewportWidth >= M.quickSwitcherMaxWidth && this.viewportHeight >= M.rowMinHeight * 5;
  }

  @Builder private searchBar() {
    Row() {
      if (this.hostFilter) {
        IconButton({ icon: 'chevron-left', buttonId: 'quick-switch-back', subtleHover: true,
          label: this.localized($r('app.string.app_back_115')), onAction: () => this.back() })
        Text(this.scopeName()).fontSize(M.typeCaption).fontColor($r('app.color.workbench_secondary'))
          .constraintSize({ maxWidth: '26%' }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ right: M.spaceSm })
      } else {
        Row() {
          WorkbenchIcon({ name: 'search', iconSize: M.workbenchIcon, color: $r('app.color.workbench_secondary') })
        }.width(M.touchSize).justifyContent(FlexAlign.Center).onClick(() => this.focusSearch())
      }
      TextInput({ text: this.query, placeholder: this.localized($r('app.string.quick_switch_search')) }).id('quick-switch-search')
        .fontSize(M.typeBody).fontColor($r('app.color.text_primary')).constraintSize({ minHeight: M.touchSize })
        .layoutWeight(1).padding(0).backgroundColor(Color.Transparent).cancelButton({ style: CancelButtonStyle.INVISIBLE })
        .accessibilityText(this.localized($r('app.string.quick_switch_search')))
        .onChange((value: string, preview?: PreviewText): void => this.changed(value, preview))
        .onFocus((): void => { this.searchFocused = true; AppKeyboardFocus.claim(this.owner, 'switcher'); })
        .onBlur((): void => { this.searchFocused = false; AppKeyboardFocus.release(this.owner); this.keys.clear(); })
      IconButton({ icon: 'close', buttonId: 'quick-switch-close', iconSize: M.workbenchIcon, subtleHover: true,
        label: this.localized($r('app.string.quick_switch_close')), onAction: () => this.onClose() })
    }.width('100%').constraintSize({ minHeight: M.rowMinHeight }).padding({ left: M.spaceSm, right: M.spaceSm })
    Divider().color($r('app.color.workbench_divider'))
  }

  @Builder private result(item: QuickSwitchItem, index: number) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: M.spaceSm }) {
        Row() {
          if (item.kind === 'task') {
            SessionAvatar({ label: sessionAvatarLabel(item.label), tone: sessionAvatarTone(item.targetId), avatarSize: M.navigationSessionAvatarSize })
          } else if (item.tool) {
            WorkbenchIcon({ name: workbenchToolIcon(item.tool), iconSize: M.workbenchIcon })
          } else {
            WorkbenchIcon({ name: item.kind === 'host' ? 'server' : item.kind === 'project' ? 'folder' : item.kind === 'local' ? 'device' : 'compose',
              iconSize: M.workbenchIcon })
          }
        }.width(M.navigationSessionAvatarSize).justifyContent(FlexAlign.Center).flexShrink(0)
        Text(item.label).fontSize(M.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (item.detail) {
          Text(item.detail).fontSize(M.typeCaption).fontColor($r('app.color.workbench_muted'))
            .constraintSize({ maxWidth: '43%' }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (item.kind === 'host' || item.kind === 'local') WorkbenchIcon({ name: 'chevron-right', iconSize: M.iconInline })
      }.width('100%')
    }.id('quick-switch-result-' + item.id).width('100%').constraintSize({ minHeight: M.touchSize })
      .padding({ left: M.spaceSm, right: M.spaceMd, top: M.spaceXs, bottom: M.spaceXs }).borderRadius(M.controlRadius)
      .backgroundColor(index === this.selected ? $r('app.color.workbench_tab') : Color.Transparent)
      .accessibilityText(item.label).accessibilityDescription(item.detail)
      .hoverEffect(HoverEffect.None).onHover((over: boolean) => { if (over) this.selected = index; }).onFocus((): void => { this.selected = index; })
      .onClick((): void => this.choose(item))
  }
  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column().id('quick-switch-scrim').width('100%').height('100%').backgroundColor($r('app.color.scrim')).onClick(() => this.onClose())
      Column() {
        this.searchBar()
        if (!this.entries.length) {
          Text($r('app.string.quick_switch_empty')).id('quick-switch-empty').fontSize(M.typeBody).fontColor($r('app.color.text_secondary'))
            .width('100%').layoutWeight(1).textAlign(TextAlign.Center)
        } else {
          List({ scroller: this.scroller }) {
            ForEach(this.entries, (item: QuickSwitchItem, index: number) => {
              ListItem() { this.result(item, index) }
            }, (item: QuickSwitchItem, index: number): string => item.id + ':' + index + ':' + this.appLanguageRevision + ':' + this.entriesRevision)
          }.id('quick-switch-results').layoutWeight(1).width('100%').padding(M.spaceSm)
            .scrollBar(BarState.Auto)
        }
        if (this.showHints() && this.entries.length) {
          Text($r('app.string.quick_switch_keys_hint')).fontSize(M.typeCaption).fontColor($r('app.color.workbench_muted'))
            .constraintSize({ minHeight: M.spaceSection }).padding({ left: M.spaceLg, right: M.spaceLg }).width('100%')
        }
      }.id('quick-switcher').width(Math.max(0, Math.min(M.quickSwitcherMaxWidth, this.viewportWidth - M.spaceSection)))
        .height(this.panelHeight()).margin({ top: this.panelTop() }).accessibilityDescription(this.localized($r('app.string.quick_switch_title')))
        .backgroundColor($r('app.color.panel_background')).borderRadius(M.surfaceRadius).clip(true)
        .onClick(() => this.focusSearch())
        .onKeyPreIme((event: KeyEvent): boolean => this.handleKey(event))
    }.width('100%').height('100%')
  }
}
