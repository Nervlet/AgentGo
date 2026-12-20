import { WORKBENCH_DIVIDER_WIDTH } from '../../../app/navigation/WorkbenchLayout';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectWorkspace, ToolSession, terminalSessionNumber, toolSessionLabel } from '../../../core/workspace/WorkbenchModels';
import { IconButton } from '../../../shared/components/IconButton';
import { WindowHeader } from '../../../shared/components/WindowHeader';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { TerminalPane } from '../../terminal/components/TerminalPane';
import { TerminalDock, dockCanSplit } from '../model/TerminalDock';

@Component
export struct TerminalDockPane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop workspace: ProjectWorkspace;
  @Prop host: HostProfile | undefined = undefined;
  @Prop @Watch('revealSelection') dock: TerminalDock;
  @State private dragging: boolean = false;
  @State private hovered: boolean = false;
  @State private hoveredTab: string = '';
  @State private moreOpen: boolean = false;
  @State private headerWidth: number = 0;
  @Prop fullscreen: boolean = false;
  @Prop visible: boolean = false;
  @Prop busy: boolean = false;
  @Prop paneWidth: number = 0;
  @Prop paneHeight: number = 0;
  @Prop focusTarget: string = '';
  @Prop focusRequest: number = 0;
  onFocusHandled: (id: string, request: number) => void = () => {};
  onSelect: (id: string, focus: boolean) => void = () => {};
  onAdd: () => void = () => {};
  onHide: () => void = () => {};
  onFullscreen: () => void = () => {};
  onSplit: () => void = () => {};
  onEnd: (id: string) => void = () => {};
  onResize: (height: number) => void = () => {};
  onManageCredentials: (id: string, generation: number) => void = () => {};
  private tabs: Scroller = new Scroller();
  private tabFrame: FrameUpdate = new FrameUpdate();
  private startHeight: number = 0;
  private resizeFrame: FrameUpdate = new FrameUpdate();

  private label(resource: Resource, ...args: string[]): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  private title(id: string, compact: boolean = false): string {
    this.appLanguageRevision;
    const tab = this.workspace.tabs.find((item: ToolSession) => item.id === id);
    if (!tab) return '';
    const number = terminalSessionNumber(tab);
    return compact && Number.isFinite(number) ? String(number) : toolSessionLabel(tab);
  }

  private split(): boolean { return this.dock.pair.length === 2 && dockCanSplit(this.paneWidth); }
  // Preserve both web views when the tools pane temporarily narrows the chat.
  // Recreating the hidden view on expansion would steal the selected terminal's focus.
  private mountedIds(): string[] { return this.dock.pair.length === 2 ? this.dock.pair : [this.dock.selected]; }
  private shown(id: string): boolean { return this.split() || id === this.dock.selected; }

  private railWidth(): number {
    if (this.dock.ids.length < 2) return M.touchSize;
    // Leave room for the terminal in a narrow chat pane. Both tab targets still fit.
    return this.paneWidth < M.touchSize * 12 ? M.touchSize * 2 : M.touchSize * 3;
  }

  private headerSpace(): number {
    return (this.headerWidth || this.paneWidth) - M.spaceSm * 2;
  }

  private buttonSlots(): number {
    if (this.fullscreen) {
      const reserved = this.dock.ids.length > 1 ? M.touchSize * 2 : 0;
      return Math.max(1, Math.floor((this.headerSpace() - reserved) / M.touchSize));
    }
    const rows = Math.floor((this.paneHeight - M.spaceSm) / M.touchSize);
    if (this.dock.ids.length < 2) return Math.max(1, rows);
    // Only use a footer if at least two complete tab rows remain visible.
    return this.railWidth() / M.touchSize * (rows >= 4 ? 2 : 1);
  }

  private commands(): string[] {
    const items = ['add', 'fullscreen'];
    if (dockCanSplit(this.paneWidth)) items.push('split');
    return items.concat(['hide', 'end']);
  }

  private buttons(): string[] {
    const items = this.commands();
    const slots = this.buttonSlots();
    if (items.length > slots) return items.slice(0, slots - 1).concat(['more']);
    return items;
  }

  private overflow(): string[] {
    const items = this.commands();
    const slots = this.buttonSlots();
    return items.length > slots ? items.slice(slots - 1) : [];
  }

  private tabWidth(): number {
    if (!this.fullscreen) return this.railWidth();
    const available = this.headerSpace() - M.touchSize * this.buttons().length - M.spaceXs;
    return Math.min(M.touchSize * 3, Math.max(M.touchSize * 2, Math.floor(available / 2)));
  }

  private revealSelection(): void {
    this.tabFrame.cancel();
    if (this.dock.ids.length < 2) return;
    this.tabFrame.request(this.getUIContext(), () => {
      const index = this.dock.ids.indexOf(this.dock.selected);
      if (this.visible && index >= 0) this.tabs.scrollToIndex(index, false, ScrollAlign.AUTO);
    });
  }

  aboutToDisappear(): void {
    this.resizeFrame.cancel();
    this.tabFrame.cancel();
  }

  @Builder private grabber() {
    Stack() {
      Row().width('100%').height(WORKBENCH_DIVIDER_WIDTH).backgroundColor($r('app.color.workbench_divider'))
      Row().id('dock-grip').width(M.touchSize).height(this.hovered || this.dragging ? 4 : 3).borderRadius(M.chipRadius)
        .backgroundColor(this.dragging ? $r('app.color.text_primary') :
          this.hovered ? $r('app.color.workbench_secondary') : $r('app.color.workbench_muted'))
        .opacity(this.hovered || this.dragging ? 1 : 0.8)
    }.id('dock-resize').width('100%').height(M.spaceSm).zIndex(2)
      .accessibilityText(this.label($r('app.string.wb_dock_resize')))
      .hitTestBehavior(HitTestMode.Transparent)
      .responseRegion([{ width: '100%', height: M.spaceSm },
        { x: (this.paneWidth - 72) / 2, y: (M.spaceSm - M.touchSize) / 2, width: 72, height: M.touchSize }])
      .onHover((hovered: boolean) => { this.hovered = hovered; })
      .gesture(PanGesture({ direction: PanDirection.Vertical, distance: 2 })
        .onActionStart(() => { this.startHeight = this.paneHeight; this.dragging = true; })
        .onActionUpdate((event: GestureEvent) => {
          const height = this.startHeight - event.offsetY;
          this.resizeFrame.request(this.getUIContext(), () => this.onResize(height));
        })
        .onActionEnd((event: GestureEvent) => {
          this.resizeFrame.cancel(); this.dragging = false; this.onResize(this.startHeight - event.offsetY);
        })
        .onActionCancel(() => {
          this.resizeFrame.cancel();
          if (this.dragging) this.onResize(this.startHeight);
          this.dragging = false;
        }))
  }

  @Builder private terminalTab(id: string) {
    Stack() {
      Row().width(this.tabWidth() - M.spaceSm).height(M.workbenchActionSize - M.spaceXs).borderRadius(M.chipRadius)
        .backgroundColor($r('app.color.workbench_tab'))
        .opacity(this.dock.selected === id ? 1 : this.hoveredTab === id ? 0.55 : 0).hitTestBehavior(HitTestMode.None)
      Row() {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: M.spaceXs }) {
            if (this.tabWidth() >= M.touchSize * 2 + M.spaceSm) {
              WorkbenchIcon({ name: 'terminal-square', iconSize: M.iconInline,
                color: this.dock.selected === id ? $r('app.color.text_primary') : $r('app.color.workbench_secondary') })
            }
            Text(this.title(id, this.tabWidth() < M.touchSize * 3)).fontSize(M.typeCaption)
              .fontColor(this.dock.selected === id ? $r('app.color.text_primary') : $r('app.color.workbench_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          }.width('100%').justifyContent(FlexAlign.Center).padding({ left: M.spaceXs })
        }.id('dock-tab-' + id).layoutWeight(1).constraintSize({ minHeight: M.touchSize }).padding(0)
          .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.None)
          .accessibilityText(this.title(id)).accessibilitySelected(this.dock.selected === id)
          .onClick(() => this.onSelect(id, true))
        IconButton({ buttonId: 'dock-close-' + id, icon: 'close', iconSize: M.iconSmall, subtleHover: true, available: !this.busy,
          label: this.label($r('app.string.wb_end_terminal'), this.title(id)), onAction: () => this.onEnd(id) })
      }.width('100%')
    }.width('100%').height(M.touchSize).onHover((over: boolean) => {
      if (over || this.hoveredTab === id) this.hoveredTab = over ? id : '';
    })
  }

  @Builder private terminalTabs() {
    List({ scroller: this.tabs, space: this.fullscreen ? M.spaceXs : 0 }) {
      ForEach(this.dock.ids, (id: string) => {
        ListItem() { this.terminalTab(id) }.width(this.tabWidth()).constraintSize({ minHeight: M.touchSize })
      }, (id: string) => id)
    }.id('dock-tabs').listDirection(this.fullscreen ? Axis.Horizontal : Axis.Vertical).layoutWeight(1)
      .width(this.fullscreen ? '100%' : this.railWidth()).height(this.fullscreen ? M.touchSize : '100%')
      .edgeEffect(EdgeEffect.None).scrollBar(BarState.Auto)
      .onAppear(() => this.revealSelection()).onSizeChange(() => this.revealSelection())
  }

  private actionLabel(command: string): string {
    switch (command) {
      case 'add': return this.label($r('app.string.workspace_new_terminal'));
      case 'fullscreen': return this.label(this.fullscreen ? $r('app.string.workspace_exit_full_screen') :
        $r('app.string.workspace_show_current_tool_full_screen'));
      case 'split': return this.label(this.split() ? $r('app.string.wb_dock_single') :
        this.dock.ids.length === 1 ? $r('app.string.wb_dock_split_new') : $r('app.string.wb_dock_split'));
      case 'hide': return this.label($r('app.string.wb_dock_hide'));
      case 'end': return this.label($r('app.string.wb_end_terminal'), this.title(this.dock.selected));
      default: return this.label($r('app.string.wb_dock_more'));
    }
  }

  private actionIcon(command: string): string {
    switch (command) {
      case 'add': return 'plus';
      case 'fullscreen': return this.fullscreen ? 'restore-diagonal' : 'maximize-diagonal';
      case 'split': return 'split-columns';
      case 'hide': return 'chevron-down';
      case 'end': return 'trash';
      default: return 'more';
    }
  }

  private available(command: string): boolean {
    return !this.busy || command === 'hide' || command === 'fullscreen';
  }

  private perform(command: string): void {
    if (!this.visible || !this.available(command)) return;
    switch (command) {
      case 'add': this.onAdd(); break;
      case 'fullscreen': this.onFullscreen(); break;
      case 'split': this.onSplit(); break;
      case 'hide': this.onHide(); break;
      case 'end': this.onEnd(this.dock.selected); break;
    }
  }

  @Builder private overflowMenu() {
    Menu() {
      ForEach(this.overflow(), (command: string) => {
        MenuItem({ content: this.actionLabel(command) }).id('dock-menu-' + command)
          .enabled(this.available(command)).onClick(() => this.perform(command))
      }, (command: string) => command)
    }
  }

  // Read the current dimensions inside ForEach so a live resize also updates its children.
  private buttonGroup(group: string): string[] {
    const count = this.railWidth() / M.touchSize;
    if (group === 'top') return this.buttons().slice(0, count);
    if (group === 'bottom') return this.buttons().slice(count);
    return this.buttons();
  }

  @Builder private actions(group: string) {
    ForEach(this.buttonGroup(group), (command: string) => {
      if (command === 'more') {
        IconButton({ buttonId: 'dock-more', icon: 'more', iconSize: M.iconInline, subtleHover: true,
          label: this.actionLabel(command), onAction: () => { this.moreOpen = true; } })
          .bindMenu(this.moreOpen, this.overflowMenu, { placement: Placement.BottomRight, onDisappear: () => { this.moreOpen = false; } })
      } else {
        IconButton({ buttonId: 'dock-' + command, icon: this.actionIcon(command), iconSize: M.iconInline, subtleHover: true,
          selected: command === 'split' && this.split(), available: this.available(command),
          label: this.actionLabel(command), onAction: () => this.perform(command) })
      }
    }, (command: string) => command)
  }

  @Builder private sideRail() {
    Column() {
      if (this.dock.ids.length > 1) {
        Row() {
          this.actions('top')
        }.width('100%')
        this.terminalTabs()
        if (this.buttonGroup('bottom').length > 0) {
          Row() {
            this.actions('bottom')
          }.width('100%').justifyContent(FlexAlign.SpaceBetween)
        }
      } else {
        this.actions('all')
      }
    }.id('dock-rail').width(this.railWidth()).height('100%').clip(true)
  }

  @Builder private fullscreenHeader() {
    WindowHeader({ desktopHeight: M.touchSize, fillColor: $r('app.color.workbench_background') }) {
      Row() {
        if (this.dock.ids.length > 1) {
          this.terminalTabs()
        } else {
          Blank().layoutWeight(1)
        }
        this.actions('all')
      }.id('dock-header').width('100%').height(M.touchSize).padding({ left: M.spaceSm, right: M.spaceSm })
        .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.headerWidth = Number(size.width); })
    }
  }

  @Builder private body() {
    Row({ space: WORKBENCH_DIVIDER_WIDTH }) {
      ForEach(this.mountedIds(), (id: string) => {
        Column() {
          TerminalPane({ sessionId: id, host: this.host, directory: this.workspace.directory,
            visibleInWorkspace: this.visible && this.shown(id), focusRequest: this.focusTarget === id ? this.focusRequest : 0,
            onFocusHandled: (request: number) => this.onFocusHandled(id, request),
            onTerminalFocus: () => { if (this.shown(id) && id !== this.dock.selected) this.onSelect(id, false); },
            showStatusBar: false, insetContent: !this.fullscreen, onManageCredentials: this.onManageCredentials })
            .width('100%').layoutWeight(1)
        }.id('dock-terminal-' + id).height('100%').layoutWeight(1).clip(true)
          .visibility(this.shown(id) ? Visibility.Visible : Visibility.None)
      }, (id: string) => id)
    }.layoutWeight(1).height('100%').backgroundColor($r('app.color.terminal_control_background'))
  }

  build() {
    Column() {
      if (this.fullscreen) {
        this.fullscreenHeader()
      } else {
        this.grabber()
      }
      Row() {
        this.body()
        if (!this.fullscreen) {
          Divider().vertical(true).color($r('app.color.workbench_divider')).strokeWidth(WORKBENCH_DIVIDER_WIDTH)
          this.sideRail()
        }
      }.width('100%').layoutWeight(1)
    }.id('terminal-dock').height(this.fullscreen ? '100%' : this.paneHeight).width('100%').clip(true).backgroundColor($r('app.color.workbench_background'))
  }
}
