import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { AppKeyboardFocus, ShortcutKeyLatch, plainEscape, switcherKey } from '../../../shared/model/AppKeyboard';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { PageHeader } from '../../../shared/components/PageHeader';
import { IconButton } from '../../../shared/components/IconButton';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SessionAvatar } from '../../../shared/components/SessionAvatar';
import { sessionAvatarLabel, sessionAvatarTone } from '../../../shared/model/SessionAvatar';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession } from '../../../core/workspace/WorkbenchModels';
import { QuickSwitchItem, quickSwitchItems } from '../model/QuickSwitch';

/** The normal workbench stays mounted behind this temporary keyboard navigation surface. */
@Component
export struct QuickSwitcher {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop @Watch('entriesChanged') hosts: HostProfile[] = [];
  @Prop @Watch('entriesChanged') projects: ProjectProfile[] = [];
  @Prop @Watch('entriesChanged') tasks: TaskSession[] = [];
  @Prop @Watch('entriesChanged') recent: string[] = [];
  @Prop viewportWidth: number = 640;
  @Prop viewportHeight: number = 600;
  onChoose: (item: QuickSwitchItem) => void = (): void => {};
  onClose: () => void = (): void => {};
  @State private query: string = '';
  @State private hostFilter: string = '';
  @State private selected: number = 0;
  @State private entriesRevision: number = 0;
  private entriesSignature: string = '';
  private previousEntries: QuickSwitchItem[] = [];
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
    return quickSwitchItems(this.hosts, this.projects, this.tasks, this.recent, this.query, this.hostFilter,
      this.localized($r('app.string.chat_phone')), this.localized($r('app.string.quick_switch_new_global')));
  }
  aboutToAppear(): void { this.entriesChanged(); this.mounted = true; this.focusSearch(); }
  aboutToDisappear(): void { this.mounted = false; this.frame.cancel(); this.keys.clear(); AppKeyboardFocus.release(this.owner); }
  private entriesChanged(): void {
    const rows = this.items();
    const signature = JSON.stringify(rows);
    if (signature === this.entriesSignature) return;
    const selectedId = this.previousEntries[this.selected]?.id;
    const next = this.mounted ? rows.findIndex((item: QuickSwitchItem): boolean => item.id === selectedId) : 0;
    this.selected = next >= 0 ? next : Math.max(0, Math.min(this.selected, rows.length - 1));
    this.previousEntries = rows; this.entriesSignature = signature; this.entriesRevision++;
  }
  private rememberEntries(): void {
    this.previousEntries = this.items(); this.entriesSignature = JSON.stringify(this.previousEntries);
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
    const items = this.items();
    if (!items.length) return true;
    if (action === 'choose') {
      if (this.keys.press(event.keyCode)) this.choose(items[Math.min(this.selected, items.length - 1)]);
    } else {
      this.selected = (this.selected + (action === 'next' ? 1 : -1) + items.length) % items.length;
      try { this.scroller.scrollToIndex(this.selected); } catch { }
    }
    return true;
  }
  @Builder private closeButton() {
    IconButton({ icon: 'close', buttonId: 'quick-switch-close', label: this.localized($r('app.string.quick_switch_close')),
      onAction: this.onClose })
  }
  @Builder private result(item: QuickSwitchItem, index: number) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: M.spaceMd }) {
        Row() {
          if (item.kind === 'task') {
            SessionAvatar({ label: sessionAvatarLabel(item.label), tone: sessionAvatarTone(item.targetId), avatarSize: M.navigationSessionAvatarSize })
          } else {
            WorkbenchIcon({ name: item.kind === 'host' ? 'server' : item.kind === 'project' ? 'folder' : item.kind === 'local' ? 'device' : 'compose',
              iconSize: M.iconAction })
          }
        }.width(M.spaceSection).justifyContent(FlexAlign.Center).flexShrink(0)
        Column({ space: M.spaceXs }) {
          Text(item.label).fontSize(M.typeBody).fontColor($r('app.color.text_primary')).width('100%').maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (item.detail) Text(item.detail).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (item.kind === 'host' || item.kind === 'local') WorkbenchIcon({ name: 'chevron-right', iconSize: M.iconInline })
      }.width('100%')
    }.id('quick-switch-result-' + item.id).width('100%').constraintSize({ minHeight: M.rowMinHeight })
      .padding({ left: M.spaceMd, right: M.spaceMd, top: M.spaceSm, bottom: M.spaceSm }).borderRadius(M.controlRadius)
      .backgroundColor(index === this.selected ? $r('app.color.navigation_selected') : Color.Transparent)
      .accessibilityText(item.label).accessibilityDescription(item.detail)
      .hoverEffect(HoverEffect.Highlight).onFocus((): void => { this.selected = index; })
      .onClick((): void => this.choose(item))
  }
  build() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor($r('app.color.scrim')).onClick(this.onClose)
      Column() {
        PageHeader({ title: this.hostFilter === 'local' ? this.localized($r('app.string.chat_phone')) :
          this.hosts.find((host: HostProfile): boolean => host.id === this.hostFilter)?.name ?? this.localized($r('app.string.quick_switch_title')),
          level: 3, backVisible: !!this.hostFilter, backId: 'quick-switch-back', onBack: (): void => this.back(), accessory: this.closeButton })
        TextInput({ text: this.query, placeholder: this.localized($r('app.string.quick_switch_search')) }).id('quick-switch-search')
          .fontSize(M.typeBody).fontColor($r('app.color.text_primary')).height(M.touchSize).borderRadius(M.controlRadius)
          .backgroundColor($r('app.color.component_inset')).margin({ left: M.spaceMd, right: M.spaceMd, bottom: M.spaceSm })
          .width('90%').accessibilityText(this.localized($r('app.string.quick_switch_search')))
          .onChange((value: string, preview?: PreviewText): void => this.changed(value, preview))
          .onFocus((): void => { this.searchFocused = true; AppKeyboardFocus.claim(this.owner, 'switcher'); })
          .onBlur((): void => { this.searchFocused = false; AppKeyboardFocus.release(this.owner); this.keys.clear(); })
        if (!this.items().length) {
          Text($r('app.string.quick_switch_empty')).fontSize(M.typeBody).fontColor($r('app.color.text_secondary'))
            .width('100%').layoutWeight(1).textAlign(TextAlign.Center)
        } else {
          List({ scroller: this.scroller }) {
            ForEach(this.items(), (item: QuickSwitchItem, index: number) => {
              ListItem() { this.result(item, index) }
            }, (item: QuickSwitchItem, index: number): string => item.id + ':' + index + ':' + this.appLanguageRevision + ':' + this.entriesRevision)
          }.id('quick-switch-results').layoutWeight(1).width('100%').padding({ left: M.spaceSm, right: M.spaceSm })
            .scrollBar(BarState.Auto)
        }
        Text($r('app.string.quick_switch_keys_hint')).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
          .padding(M.spaceMd).width('100%')
      }.id('quick-switcher').width(Math.max(0, Math.min(M.formMaxWidth, this.viewportWidth - M.spaceSection)))
        .height(Math.max(M.touchSize, Math.min(M.quickSwitcherMaxHeight, this.viewportHeight - M.spaceSection)))
        .backgroundColor($r('app.color.panel_background')).borderRadius(M.surfaceRadius).clip(true)
        .onTouch((event: TouchEvent): void => event.stopPropagation())
        .onKeyPreIme((event: KeyEvent): boolean => this.handleKey(event))
    }.width('100%').height('100%')
  }
}
