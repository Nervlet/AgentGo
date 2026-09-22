import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ArchiveMachine, ArchiveLocation, archiveTree, archiveMatches, archiveUseSplit, archiveNavigationWidth, isArchivedSession, archiveLocationKey } from '../model/ArchiveTree';
@Component
export struct ArchivedSessionsPage {
  @Prop tasks: TaskSession[] = [];
  @Prop projects: ProjectProfile[] = [];
  @Prop hosts: HostProfile[] = [];
  @Prop availableWidth: number = 340;
  @Prop busy: boolean = false;
  @Prop error: string = '';
  @Prop @Watch('back') backRequest: number = 0;
  @State private query: string = '';
  @State private selectedKey: string = '';
  @State private selectedName: string = '';
  @State private selectedHost: string = '';
  @State private selectedDirectory: string = '';
  @State private selectedProjectId: string = '';
  @State private collapsed: string[] = [];
  @State private confirming: boolean = false;
  private navigationScroller: Scroller = new Scroller();
  private sessionScroller: ListScroller = new ListScroller();
  onRestore: (id: string) => void = () => {};
  onRestoreProject: (id: string) => void = () => {};
  onDelete: (id: string) => Promise<void> = async () => {};
  onClose: () => void = () => {};
  aboutToAppear(): void {
    if (this.split() && !this.selectedKey) {
      const machine = this.machines()[0];
      if (machine?.locations.length) this.select(machine.locations[0], machine);
      else this.selectGlobal();
    }
  }
  private split(): boolean { return archiveUseSplit(this.availableWidth); }
  private back(): void {
    if (this.busy || this.confirming) return;
    if (!this.split() && this.selectedKey) this.selectedKey = '';
    else this.onClose();
  }
  private allArchived(): TaskSession[] { return this.tasks.filter((t: TaskSession) => isArchivedSession(t, this.projects)); }
  private globalTasks(): TaskSession[] { return this.tasks.filter((t: TaskSession) => t.scope === 'global' && t.archived); }
  private matching(location: ArchiveLocation, hostName: string): TaskSession[] {
    return location.tasks.filter((t: TaskSession) => archiveMatches(t, this.query, hostName + ' ' + location.name));
  }
  private visibleLocation(location: ArchiveLocation, host: string): boolean {
    return this.matching(location, host).length > 0 ||
      (location.projectArchived && (host + ' ' + location.name + ' ' + location.directory).toLowerCase().includes(this.query.trim().toLowerCase()));
  }
  private machines(): ArchiveMachine[] {
    return archiveTree(this.hosts, this.projects, this.tasks).filter((m: ArchiveMachine) => m.locations.some((l: ArchiveLocation) => this.visibleLocation(l, m.name)));
  }
  private count(machine: ArchiveMachine): number { return machine.locations.reduce((n: number, l: ArchiveLocation) => n + this.matching(l, machine.name).length, 0); }
  private parentArchived(): boolean { return this.projects.some((p: ProjectProfile) => p.id === this.selectedProjectId && p.archived); }
  private sessions(): TaskSession[] {
    return this.allArchived().filter((t: TaskSession) => (this.selectedKey === 'global' ? t.scope === 'global' :
      t.scope !== 'global' && archiveLocationKey(t.hostId, t.projectId, t.directory) === this.selectedKey) && archiveMatches(t, this.query, this.selectedHost + ' ' + this.selectedName));
  }
  private select(location: ArchiveLocation, machine: ArchiveMachine): void {
    this.selectedKey = location.key; this.selectedName = location.name; this.selectedHost = machine.name;
    this.selectedDirectory = location.directory; this.selectedProjectId = location.projectId;
    try { this.sessionScroller.scrollTo({xOffset: 0, yOffset: 0}); } catch (_) {};
  }
  private selectGlobal(): void {
    this.selectedKey = 'global'; this.selectedName = '全局会话'; this.selectedHost = '此手机';
    this.selectedDirectory = ''; this.selectedProjectId = ''; try { this.sessionScroller.scrollTo({xOffset: 0, yOffset: 0}); } catch (_) {};
  }
  private async requestDelete(task: TaskSession): Promise<void> {
    if (this.busy || this.confirming) return;
    this.confirming = true;
    try {
      const global = task.scope === 'global';
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: '彻底删除此会话？',
        message: '「' + task.title + '」\n' + (global ? '全局会话 · 此手机' : this.selectedHost + ' / ' + task.project) +
          '\n\n' + (global ? '将删除手机上的聊天记录和 Agent 上下文，无法恢复。' : '将同时删除手机记录和远程 Pi 会话，无法恢复。项目代码文件保留；远程不可用时不会移除手机记录。'),
        buttons: [{text: '取消', color: '#888888'}, {text: '彻底删除', color: '#E36B70'}]
      });
      if (result.index === 1) await this.onDelete(task.id);
    } catch (_) { /* Dismissal is cancellation; operation errors are displayed by the owner. */ }
    finally { this.confirming = false; }
  }
  @Builder private iconAction(id: string, name: string, label: string, action: () => void, danger: boolean = false) {
    Button({type: ButtonType.Normal, stateEffect: false}) {
      WorkbenchIcon({name, iconSize: 17, strokeWidth: 1.4, color: danger ? $r('app.color.text_muted') : $r('app.color.text_secondary')})
    }.id(id).width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(8)
      .accessibilityText(label).enabled(!this.busy && !this.confirming).onClick(action)
  }
  @Builder private navigation() {
    Scroll(this.navigationScroller) {
      Column({space: 4}) {
        Text('远程机器').fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted')).width('100%').padding({left: 12, top: 8, bottom: 6})
        ForEach(this.machines(), (machine: ArchiveMachine) => {
          Button({type: ButtonType.Normal, stateEffect: false}) {
            Row({space: 8}) {
              WorkbenchIcon({name: 'server', iconSize: 15, strokeWidth: 1.4})
              Text(machine.name + (machine.removed ? ' · 已移除' : '')).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1).maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
              Text(this.count(machine).toString()).fontSize(11).fontColor($r('app.color.text_muted'))
              WorkbenchIcon({name: !this.query && this.collapsed.includes(machine.id) ? 'chevron-right' : 'chevron-down', iconSize: 13})
            }.width('100%')
          }.id('archive-machine-' + machine.id).height(44).width('100%').padding({left: 12, right: 12})
            .backgroundColor(Color.Transparent).onClick(() => {this.collapsed = this.collapsed.includes(machine.id) ? this.collapsed.filter((id: string) => id !== machine.id) : this.collapsed.concat([machine.id]);})
          if (this.query || !this.collapsed.includes(machine.id)) {
            ForEach(machine.locations.filter((l: ArchiveLocation) => this.visibleLocation(l, machine.name)), (location: ArchiveLocation) => {
              Button({type: ButtonType.Normal, stateEffect: false}) {
                Row({space: 8}) {
                  WorkbenchIcon({name: 'folder', iconSize: 15, strokeWidth: 1.4})
                  Column({space: 3}) {
                    Text(location.name).fontSize(13).fontColor($r('app.color.text_primary')).width('100%').maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
                    if (machine.locations.filter((l: ArchiveLocation) => l.projectId === location.projectId).length > 1)
                      Text(location.directory).fontSize(10).fontColor($r('app.color.text_muted')).width('100%').maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  Text(this.matching(location, machine.name).length.toString()).fontSize(11).fontColor($r('app.color.text_muted'))
                }.width('100%')
              }.id('archive-location-' + location.projectId + '-' + location.hostId).width('100%').constraintSize({minHeight: 44}).padding({left: 28, right: 12, top: 8, bottom: 8}).borderRadius(9)
                .backgroundColor(this.selectedKey === location.key ? $r('app.color.component_highlight') : Color.Transparent)
                .onClick(() => this.select(location, machine))
            }, (location: ArchiveLocation) => location.key)
          }
        }, (machine: ArchiveMachine) => machine.id)
        if (!this.machines().length) Text(this.query ? '没有匹配的项目' : '暂无项目会话归档').fontSize(12).fontColor($r('app.color.text_muted')).padding({left:12, top:10, bottom:14}).width('100%')
        Divider().strokeWidth(0.5).color($r('app.color.subtle_border')).margin({top:12, bottom:8})
        Button({type: ButtonType.Normal, stateEffect: false}) {
          Row() {
            Text('全局会话').fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Text(this.globalTasks().filter((t: TaskSession) => archiveMatches(t, this.query, '全局会话 此手机')).length.toString()).fontSize(11).fontColor($r('app.color.text_muted'))
            WorkbenchIcon({name:'chevron-right', iconSize:13})
          }.width('100%')
        }.id('archive-global').width('100%').height(44).padding({left:12,right:12}).borderRadius(9)
          .backgroundColor(this.selectedKey === 'global' ? $r('app.color.component_highlight') : Color.Transparent).onClick(() => this.selectGlobal())
      }.width('100%').padding({left:8,right:8,bottom:20}).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
  }
  @Builder private sessionRow(task: TaskSession) {
    Row({space: 4}) {
      Column({space: 6}) {
        Text(task.title || '未命名会话').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
        Text(task.messages.length ? task.messages[task.messages.length - 1].text.replace(/\s+/g,' ').slice(0,150) : '暂无消息')
          .fontSize(12).fontColor($r('app.color.text_muted')).width('100%').maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button('恢复', {type: ButtonType.Normal, stateEffect: false}).id('archive-restore-' + task.id).height(44).width(58).padding(0)
        .fontSize(12).fontColor($r('app.color.text_secondary')).backgroundColor(Color.Transparent).borderRadius(8)
        .enabled(!this.busy && !this.confirming && !this.parentArchived()).onClick(() => this.onRestore(task.id))
      this.iconAction('archive-delete-' + task.id, 'trash', '彻底删除会话 ' + task.title, () => {this.requestDelete(task);}, true)
    }.id('archived-session-' + task.id).width('100%').padding({top:12,bottom:12,left:4,right:0})
  }
  @Builder private content() {
    Column() {
      if (!this.selectedKey) {
        Column({space:12}) {
          WorkbenchIcon({name:'archive',iconSize:30,strokeWidth:1.3,color:$r('app.color.text_muted')})
          Text('选择归档位置').fontSize(16).fontColor($r('app.color.text_secondary'))
          Text('按机器和项目查找，或查看全局会话').fontSize(12).fontColor($r('app.color.text_muted'))
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Column({space:6}) {
          Text(this.selectedName).fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
          Text(this.selectedHost + ' · ' + this.sessions().length + ' 个归档会话').fontSize(12).fontColor($r('app.color.text_muted')).width('100%')
          if (this.selectedDirectory) Text(this.selectedDirectory).fontSize(11).fontColor($r('app.color.text_muted')).width('100%').maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).copyOption(CopyOptions.InApp)
          if (this.parentArchived()) {
            Row({space:8}) {
              Text('项目已归档，恢复项目后可恢复其中会话').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
              Button('恢复项目',{type:ButtonType.Normal,stateEffect:false}).height(44).fontSize(12).padding({left:10,right:10})
                .backgroundColor($r('app.color.component_highlight')).fontColor($r('app.color.text_primary')).borderRadius(8).enabled(!this.busy)
                .onClick(() => this.onRestoreProject(this.selectedProjectId))
            }.width('100%').padding({top:6})
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({top:18,bottom:14})
        Divider().strokeWidth(0.5).color($r('app.color.subtle_border'))
        List({scroller:this.sessionScroller}) {
          ForEach(this.sessions(), (task: TaskSession) => {ListItem(){this.sessionRow(task)}}, (task: TaskSession) => task.id)
          if (!this.sessions().length) ListItem() {
            Text(this.query ? '此位置没有匹配的会话' : '此位置的归档已清空').id('archive-empty').fontSize(13).fontColor($r('app.color.text_muted')).padding({top:32,bottom:32}).width('100%')
          }
        }.id('archive-session-list').width('100%').layoutWeight(1).divider({strokeWidth:0.5,color:$r('app.color.subtle_border')}).scrollBar(BarState.Auto)
      }
    }.width('100%').height('100%').padding({left:16,right:16})
  }
  build() {
    Column() {
      Row({space:4}) {
        this.iconAction('archive-back','chevron-left',!this.split() && this.selectedKey ? '返回归档位置' : '返回会话',() => this.back())
        Text('会话归档').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.allArchived().length.toString()).fontSize(12).fontColor($r('app.color.text_muted')).padding({right:16})
      }.width('100%').height(56)
      Row({space:8}) {
        WorkbenchIcon({name:'search',iconSize:16,strokeWidth:1.4})
        TextInput({text:this.query,placeholder:'搜索会话、机器或项目'}).id('archive-search').layoutWeight(1).height(44).padding(0).fontSize(13)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted')).onChange((v:string) => this.query=v)
      }.width('100%').padding({left:16,right:16}).backgroundColor($r('app.color.component_inset'))
      if (this.error) Text(this.error).id('archive-error').width('100%').padding(12).fontSize(12).lineHeight(18).fontColor($r('app.color.error_color'))
      if (this.busy) Text('正在处理，请稍候…').width('100%').padding({left:16,top:8,bottom:8}).fontSize(12).fontColor($r('app.color.text_secondary'))
      Row() {
        Column(){this.navigation()}.id('archive-navigation').width(this.split()?archiveNavigationWidth(this.availableWidth):(this.selectedKey?0:this.availableWidth)).height('100%')
          .visibility(this.split() || !this.selectedKey ? Visibility.Visible : Visibility.Hidden)
          .backgroundColor($r('app.color.sidebar_background')).border({width:{right:this.split()?0.5:0},color:$r('app.color.subtle_border')})
        Column(){this.content()}.id('archive-content').width(this.split()?this.availableWidth-archiveNavigationWidth(this.availableWidth):(this.selectedKey?this.availableWidth:0)).height('100%')
          .visibility(this.split() || this.selectedKey.length > 0 ? Visibility.Visible : Visibility.Hidden)
      }.width('100%').layoutWeight(1)
    }.id('archived-sessions-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
