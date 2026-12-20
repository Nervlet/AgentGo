import { localized } from '../../../shared/i18n/Localization';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { PageHeader } from '../../../shared/components/PageHeader';
import { SettingsCategory, SettingsDestination, settingsDestinations } from '../model/SettingsNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { AppKeyboardFocus, plainEscape, ShortcutKeyLatch, switcherKey } from '../../../shared/model/AppKeyboard';
import { SettingsAboutRow } from './SettingsAboutRow';

/** The same directory serves the split pane and the narrow settings root. */
@Component
export struct SettingsSidebar {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop @Watch('revealSelection') selected: SettingsCategory = 'general';
  @Prop compact: boolean = false;
  @Prop showLocalEnvironments: boolean = false;
  @Link query: string;
  @State private hovered: string = '';
  @State private cursor: number = -1;
  @State private focused: boolean = false;
  private composing: boolean = false;
  private owner: number = AppKeyboardFocus.nextOwner();
  private keys: ShortcutKeyLatch = new ShortcutKeyLatch();
  private scroller: Scroller = new Scroller();
  onSelect: (category: SettingsCategory) => void = (_category: SettingsCategory): void => {};
  onExit: () => void = (): void => {};

  private label(resource: Resource): string {
    this.appLanguageRevision;
    return localized(resource);
  }
  private rows(): SettingsDestination[] {
    this.appLanguageRevision;
    return settingsDestinations(this.showLocalEnvironments, this.query);
  }
  private highlight(entry: SettingsDestination, index: number): boolean {
    if (this.focused && this.cursor >= 0) return this.cursor === index;
    return !this.compact && this.selected === entry.category;
  }
  private focusSearch(): void {
    try { this.getUIContext().getFocusController().requestFocus('settings-search'); } catch { }
  }
  private updateQuery(value: string, preview?: PreviewText): void {
    this.query = value;
    this.composing = (preview?.value.length ?? 0) > 0;
    this.cursor = value.trim() ? 0 : -1;
    this.hovered = '';
    if (this.focused && value.length) AppKeyboardFocus.claim(this.owner, 'editor');
    else AppKeyboardFocus.release(this.owner);
    this.scroller.scrollToIndex(0);
  }
  private releaseSearch(): void {
    this.focused = false;
    this.composing = false;
    this.keys.clear();
    AppKeyboardFocus.release(this.owner);
  }
  private revealSelection(): void {
    if (this.compact || this.query.trim()) return;
    const index = this.rows().findIndex((row: SettingsDestination) => row.category === this.selected);
    if (index > 0) this.scroller.scrollToIndex(index, false, ScrollAlign.AUTO);
    else if (index === 0) this.scroller.scrollToIndex(0);
  }
  aboutToDisappear(): void { this.releaseSearch(); }

  private open(category: SettingsCategory): void {
    if (!this.compact) {
      if (this.query) this.updateQuery('');
      this.cursor = -1;
    }
    this.onSelect(category);
  }
  private choose(): void {
    const row = this.rows()[this.cursor < 0 && this.query.trim() ? 0 : this.cursor];
    if (row && !this.composing) this.open(row.category);
  }
  private handleSearchKey(event: KeyEvent): boolean {
    if (event.type === KeyType.Up) return this.keys.release(event.keyCode);
    if (event.type !== KeyType.Down || this.composing) return false;
    if (plainEscape(event) && this.query) {
      if (this.keys.press(event.keyCode)) this.updateQuery('');
      return true;
    }
    const action = switcherKey(event);
    if (!action) return false;
    const count = this.rows().length;
    if (!count) return false;
    if (action === 'choose') {
      if (this.keys.press(event.keyCode)) this.choose();
    } else {
      const start = this.cursor < 0 && action === 'previous' ? 0 : this.cursor;
      this.cursor = (start + (action === 'next' ? 1 : count - 1)) % count;
      this.scroller.scrollToIndex(this.cursor, false, ScrollAlign.AUTO);
    }
    return true;
  }

  @Builder private search() {
    Row({ space: M.spaceSm }) {
      WorkbenchIcon({ name: 'search', iconSize: M.iconInline, color: $r('app.color.text_secondary') })
      TextInput({ text: this.query, placeholder: this.label($r('app.string.settings_find')) }).id('settings-search')
        .layoutWeight(1).height(M.touchSize).padding(0).fontSize(M.typeBody)
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
        .backgroundColor(Color.Transparent).cancelButton({ style: CancelButtonStyle.INVISIBLE })
        .enterKeyType(EnterKeyType.Search).onSubmit((): void => this.choose())
        .onChange((value: string, preview?: PreviewText): void => this.updateQuery(value, preview))
        .onFocus((): void => {
          this.focused = true;
          if (this.query.trim() && this.cursor < 0) this.cursor = 0;
          if (this.query) AppKeyboardFocus.claim(this.owner, 'editor');
        })
        .onBlur((): void => this.releaseSearch())
        .onKeyPreIme((event: KeyEvent): boolean => this.handleSearchKey(event))
        .keyboardShortcut('f', [ModifierKey.CTRL], (): void => this.focusSearch())
      if (this.query.length) {
        IconButton({ icon: 'close', iconSize: M.iconInline, buttonId: 'settings-search-clear', subtleHover: true,
          label: this.label($r('app.string.settings_find_clear')), onAction: (): void => { this.updateQuery(''); this.focusSearch(); } })
      }
    }.width('100%').padding({ left: M.spaceMd, right: this.query.length ? 0 : M.spaceSm })
      .backgroundColor($r('app.color.settings_group')).borderRadius(M.controlRadius)
      .border({ width: 0.5, color: this.focused ? $r('app.color.text_muted') : $r('app.color.settings_divider') })
  }

  @Builder private item(entry: SettingsDestination, index: number) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: M.spaceMd }) {
        WorkbenchIcon({ name: entry.icon, iconSize: this.compact ? M.workbenchIcon : M.iconInline, strokeWidth: M.groupedIconStroke,
          color: this.highlight(entry, index) ? $r('app.color.text_primary') : $r('app.color.text_secondary') })
        Column() {
          Text(entry.title).fontSize(this.compact ? M.typeLabel : M.sessionTitle).width('100%')
            .fontColor(this.compact || this.highlight(entry, index) ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
            .fontWeight(this.highlight(entry, index) ? FontWeight.Medium : FontWeight.Regular)
          if (entry.detail) Text(entry.detail).width('100%').fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
        }.layoutWeight(1)
        if (this.compact) WorkbenchIcon({ name: 'chevron-right', iconSize: M.iconInline, color: $r('app.color.text_muted') })
      }.width('100%').padding({ left: M.spaceMd, right: M.spaceSm, top: M.spaceXs, bottom: M.spaceXs })
    }.id((this.compact ? 'settings-' : 'settings-nav-') + entry.category).width('100%').padding(0)
      .constraintSize({ minHeight: this.compact ? M.rowMinHeight : this.showLocalEnvironments ? M.settingsNavigationHeight : M.touchSize })
      .borderRadius(M.controlRadius).hoverEffect(HoverEffect.None)
      .backgroundColor(this.highlight(entry, index) ? $r('app.color.settings_selected') :
        this.hovered === entry.category ? $r('app.color.settings_hover') : Color.Transparent)
      .onHover((over: boolean): void => { this.hovered = over ? entry.category : ''; })
      .accessibilityText(entry.title + (entry.detail ? ', ' + entry.detail : '') +
        (!this.compact && this.selected === entry.category ? this.label($r('app.string.settings_selected_325')) : ''))
      .onClick((): void => this.open(entry.category))
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true, paintColor: $r('app.color.settings_navigation') })
      Column() {
        PageHeader({ settingsStyle: true, title: this.label($r('app.string.settings_settings_184')), level: 2, backVisible: true,
          backId: this.compact ? 'page-header-back' : 'settings-exit',
          backAccessibilityLabel: this.label($r('app.string.settings_exit_settings_and_return_to_workspace_614')), onBack: this.onExit })
        Column() { this.search() }.width('100%').padding({ left: M.spaceMd, right: M.spaceMd, top: M.spaceMd, bottom: M.spaceSm })
        List({ scroller: this.scroller }) {
          if (!this.rows().length) {
            ListItem() {
              Text(this.label($r('app.string.settings_find_empty'))).id('settings-search-empty').fontSize(M.typeBody)
                .fontColor($r('app.color.text_secondary')).padding(M.spaceLg).width('100%').textAlign(TextAlign.Center)
            }
          }
          ForEach(this.rows(), (entry: SettingsDestination, index: number) => {
            ListItem() {
              Column() {
                if (entry.heading) {
                  Text(entry.heading).fontSize(M.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted'))
                    .width('100%').padding({ left: M.spaceMd, top: this.compact ? M.spaceMd : M.spaceSm, bottom: M.spaceXs })
                }
                this.item(entry, index)
              }.width('100%')
            }
          }, (entry: SettingsDestination, index: number) => entry.category + ':' + index + ':' + entry.heading + ':' + entry.title + ':' + entry.detail)
        }.id('settings-nav-list').onAppear((): void => this.revealSelection()).width('100%').layoutWeight(1).scrollBar(BarState.Auto)
          .padding({ left: M.spaceSm, right: M.spaceSm, bottom: M.spaceSm })
        if (!this.query.trim()) {
          Column() {
            SettingsAboutRow({ rowId: this.compact ? 'settings-about' : 'settings-nav-about', compact: !this.compact,
              selected: !this.compact && this.selected === 'about', onOpen: (): void => this.open('about') })
          }.width('100%').padding(M.spaceSm).border({ width: { top: 0.5 }, color: $r('app.color.settings_divider') })
        }
      }.id(this.compact ? 'settings-overview' : 'settings-sidebar').width('100%').height('100%')
        .backgroundColor($r('app.color.settings_navigation'))
        .border({ width: { right: this.compact ? 0 : 0.5 }, color: $r('app.color.settings_divider') })
    }.width('100%').height('100%')
  }
}
