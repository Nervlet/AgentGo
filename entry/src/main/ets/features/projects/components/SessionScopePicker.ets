import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile } from '../../../core/workspace/WorkbenchModels';
import { IconButton } from '../../../shared/components/IconButton';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { localized } from '../../../shared/i18n/Localization';
import { plainEscape } from '../../../shared/model/AppKeyboard';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { matchingScopeGroups, ProjectHostGroup } from '../model/ProjectNavigation';

@Component
export struct SessionScopePicker {
  @Prop hosts: HostProfile[] = [];
  @Prop projects: ProjectProfile[] = [];
  @Prop scope: string = '';
  @Prop availableHeight: number = 0;
  onSelect: (scope: string) => void = (): void => {};
  onClose: () => void = (): void => {};
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('appAccentColor') private accent: ResourceColor = $r('app.color.text_primary');
  @StorageProp('appAccentBackground') private tint: ResourceColor = $r('app.color.component_highlight');
  @State private query: string = '';
  @State private expandedId: string = '';
  @State private hovered: string = '';
  private scroller: Scroller = new Scroller();
  private revealHost: string = '';

  aboutToAppear(): void {
    const selected = this.projects.find((item: ProjectProfile) => this.scope === 'project:' + item.id);
    this.expandedId = selected?.locations[0]?.hostId ?? '';
    this.revealHost = this.expandedId;
  }

  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  private search(value: string): void {
    this.revealHost = '';
    this.query = value;
    this.scroller.scrollEdge(Edge.Top);
  }

  private resultsHeight(): number {
    return Math.min(340, Math.max(M.touchSize, this.availableHeight - 280));
  }

  private toggleHost(id: string): void {
    this.expandedId = this.expandedId === id ? '' : id;
    this.revealHost = this.expandedId;
  }

  // Use the measured group height once, after expansion. Never follow manual scrolling.
  private revealGroup(group: ProjectHostGroup, area: Area): void {
    if (this.revealHost !== group.id || !this.expandedId || this.query.trim()) return;
    this.revealHost = '';
    const top = Number(area.position.y);
    const height = Number(area.height);
    const viewport = this.resultsHeight();
    const current = this.scroller.currentOffset().yOffset;
    let offset = Math.min(top, Math.max(current, top + height - viewport));
    const index = group.projects.findIndex((item: ProjectProfile) => 'project:' + item.id === this.scope);
    if (index >= 0) offset = Math.max(offset, top + (index + 2) * M.touchSize - viewport);
    if (Math.abs(offset - current) > 1) this.scroller.scrollTo({ xOffset: 0, yOffset: offset, animation: true });
  }

  @Builder private searchField() {
    Row() {
      WorkbenchIcon({ name: 'search', iconSize: M.iconInline, color: $r('app.color.text_muted') })
      TextInput({ text: this.query, placeholder: $r('app.string.wb_search_scope') })
        .id('scope-search').layoutWeight(1).height(M.touchSize).fontSize(M.typeBody)
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
        .backgroundColor(Color.Transparent).padding({ left: M.spaceSm, right: M.spaceXs })
        .onChange((text: string) => this.search(text))
        .onKeyPreIme((event: KeyEvent) => {
          if (!plainEscape(event)) return false;
          if (event.type === KeyType.Down) this.onClose();
          return true;
        })
      if (this.query) {
        IconButton({ buttonId: 'scope-reset-search', icon: 'close', iconSize: M.iconInline, subtleHover: true,
          label: this.localized($r('app.string.wb_clear_filter')), onAction: () => this.search('') })
      }
    }.width('100%').padding({ left: M.spaceMd }).borderRadius(M.controlRadius)
      .backgroundColor($r('app.color.component_inset')).margin({ bottom: M.spaceXs })
  }

  @Builder private option(id: string, value: string, icon: string, title: string, count: number = 0) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: M.spaceSm }) {
        WorkbenchIcon({ name: icon, iconSize: M.iconInline, color: this.scope === value ? this.accent : $r('app.color.text_muted') })
        Text(title).fontSize(M.typeBody).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor(this.scope === value ? this.accent : $r('app.color.text_primary'))
        if (this.scope === value) {
          WorkbenchIcon({ name: 'check', iconSize: M.iconInline, color: this.accent })
        } else if (count > 0) {
          Text(count.toString()).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
        }
      }.width('100%')
    }.id(id).width('100%').constraintSize({ minHeight: M.touchSize })
      .padding({ left: icon === 'folder' ? M.spaceMd + M.spaceXl : M.spaceMd, right: M.spaceMd })
      .borderRadius(M.controlRadius).hoverEffect(HoverEffect.None)
      .backgroundColor(this.scope === value ? this.tint : this.hovered === id ? $r('app.color.component_chip') : Color.Transparent)
      .onHover((over: boolean) => { this.hovered = over ? id : ''; })
      .accessibilityText(title).accessibilitySelected(this.scope === value).onClick(() => this.onSelect(value))
  }

  @Builder private hostRow(group: ProjectHostGroup) {
    Row() {
      Column() {
        this.option('scope-host-' + group.id, 'host:' + group.id, 'server', group.host.name, group.projects.length)
      }.layoutWeight(1)
      if (group.projects.length && !this.query.trim()) {
        IconButton({ buttonId: 'scope-expand-' + group.id, iconSize: M.iconInline, subtleHover: true,
          icon: this.expandedId === group.id ? 'chevron-down' : 'chevron-right',
          label: this.localized(this.expandedId === group.id ? $r('app.string.wb_hide_projects') :
            $r('app.string.wb_show_projects'), group.host.name),
          onAction: () => this.toggleHost(group.id) })
      }
    }.width('100%')
    if (this.query.trim() || this.expandedId === group.id) {
      ForEach(group.projects, (project: ProjectProfile) => {
        this.option('scope-project-' + project.id, 'project:' + project.id, 'folder', project.name)
      }, (project: ProjectProfile) => project.id + ':' + project.name)
    }
  }

  @Builder private results(groups: ProjectHostGroup[]) {
    if (!this.query.trim()) {
      this.option('scope-all', '', 'chat', this.localized($r('app.string.wb_all')))
      this.option('scope-local', 'local', 'globe', this.localized($r('app.string.chat_global_chat')))
      if (groups.length) {
        Divider().color($r('app.color.subtle_border')).margin({ top: M.spaceXs })
        Text($r('app.string.wb_scope_hosts')).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
          .width('100%').padding({ left: M.spaceMd, top: M.spaceMd, bottom: M.spaceXs })
      }
    } else if (!groups.length) {
      Text($r('app.string.quick_switch_empty')).fontSize(M.typeBody).fontColor($r('app.color.text_muted'))
        .padding(M.spaceXl)
    }
    ForEach(groups, (group: ProjectHostGroup) => {
      Column() {
        this.hostRow(group)
      }.width('100%').onAreaChange((_old: Area, area: Area) => this.revealGroup(group, area))
    }, (group: ProjectHostGroup) => group.id + ':' + group.host.name + ':' + this.query)
  }

  build() {
    Column() {
      this.searchField()
      Scroll(this.scroller) {
        Column() {
          this.results(matchingScopeGroups(this.hosts, this.projects, this.query))
        }.width('100%')
      }.width('100%').constraintSize({ maxHeight: this.resultsHeight() })
        .scrollBar(BarState.Auto).scrollBarWidth(2)
      Divider().color($r('app.color.subtle_border')).margin({ top: M.spaceXs, bottom: M.spaceXs })
      this.option('scope-tree', 'tree', 'tree', this.localized($r('app.string.wb_project_tree')))
    }.id('scope-picker').width('100%').padding(M.spaceSm).borderRadius(M.popupRadius)
      .backgroundColor($r('app.color.component_surface')).border({ width: 0.5, color: $r('app.color.component_border') })
  }
}
