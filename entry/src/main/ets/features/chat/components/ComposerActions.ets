import { AgentResource } from '../../../core/agent/AgentProtocol';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { resourceItems } from '../model/ConversationResources';

@Component
export struct ComposerActions {
  @Prop @Watch('onTaskChanged') taskId: string = '';
  @Prop actionsEnabled: boolean = true;
  @Prop availableWidth: number = 340;
  @Prop availableHeight: number = 700;
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @State private menuOpen: boolean = false;
  @State private pickerOpen: boolean = false;
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private resources: AgentResource[] = [];
  @State private query: string = '';
  @State private kind: string = 'all';
  private alive: boolean = true;
  private generation: number = 0;
  private displayedTaskId: string = '';
  private scroller: Scroller = new Scroller();
  onBeforeOpen: () => void = () => {};
  onAddFiles: () => void = () => {};
  onAddImages: () => void = () => {};
  onResources: () => Promise<AgentResource[]> = async () => [];
  onCommand: (command: string) => void = () => {};

  aboutToAppear(): void { this.alive = true; this.onTaskChanged(); }
  private onTaskChanged(): void {
    if (this.displayedTaskId === this.taskId) return;
    this.displayedTaskId = this.taskId; this.generation++;
    this.menuOpen = false; this.pickerOpen = false; this.loading = false;
    this.error = ''; this.resources = []; this.query = ''; this.kind = 'all';
  }
  aboutToDisappear(): void { this.alive = false; this.generation++; }
  private menuWidth(): number { return Math.max(200, Math.min(280, this.availableWidth - 16)); }
  private panelWidth(): number { return Math.max(240, Math.min(440, this.availableWidth - 16)); }
  private bodyHeight(): number { return Math.max(80, Math.min(520, this.availableHeight - 76)); }
  private items(): AgentResource[] { return resourceItems(this.resources, this.kind, this.query); }
  private async reload(): Promise<void> {
    if (!this.alive) return;
    const generation = ++this.generation; const taskId = this.taskId; this.loading = true; this.error = '';
    try {
      const resources = await this.onResources();
      if (this.alive && taskId === this.taskId && generation === this.generation) this.resources = resources;
    } catch (error) {
      if (this.alive && taskId === this.taskId && generation === this.generation) this.error = (error as Error).message || '命令加载失败，请重试';
    } finally { if (this.alive && taskId === this.taskId && generation === this.generation) this.loading = false; }
  }
  private openResources(): void { if (!this.actionsEnabled || !this.alive) return; this.menuOpen = false; this.pickerOpen = true; this.reload(); }
  private choose(item: AgentResource): void {
    if (!this.alive || !this.actionsEnabled || this.loading || !!this.error || !this.resources.some((resource: AgentResource) => resource.id === item.id && resource.command === item.command)) return;
    this.pickerOpen = false; this.onCommand(item.command);
  }
  @Builder private menuItem(icon: string, title: string, subtitle: string, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 10 }) {
        WorkbenchIcon({ name: icon, iconSize: 19, color: $r('app.color.text_primary') })
        Column({ space: 3 }) {
          Text(title).fontSize(13).fontColor($r('app.color.text_primary'))
          Text(subtitle).fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(2)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding({ left: 10, right: 10, top: 9, bottom: 9 })
    }.width('100%').constraintSize({ minHeight: 56 }).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
      .enabled(this.actionsEnabled).onClick(() => { if (!this.actionsEnabled) return; this.menuOpen = false; action(); })
  }
  @Builder private menu() {
    Column({ space: 2 }) {
      this.menuItem('image', '照片与图片', '直接交给支持视觉的模型', () => this.onAddImages())
      this.menuItem('file', '上传文件', '添加文档、代码或其他文件', () => this.onAddFiles())
      Divider().color($r('app.color.divider_color')).margin({ top: 4, bottom: 4 })
      this.menuItem('command', 'Skills 与快捷命令', '使用当前机器与项目的资源', () => this.openResources())
    }.width('100%').padding(5).borderRadius(14).backgroundColor($r('app.color.panel_background'))
      .border({ width: 1, color: $r('app.color.divider_color') })
  }
  @Builder private filter(value: string, label: string) {
    Button(label, { type: ButtonType.Normal, stateEffect: false }).height(44).constraintSize({ minWidth: 44 })
      .padding({ left: 12, right: 12 }).fontSize(12).borderRadius(10)
      .backgroundColor(this.kind === value ? $r('app.color.selected_background') : Color.Transparent)
      .fontColor(this.kind === value ? this.accent : $r('app.color.text_secondary'))
      .onClick(() => { this.kind = value; this.scroller.scrollToIndex(0); })
  }
  @Builder private resourceRow(item: AgentResource) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 10 }) {
        Stack() { WorkbenchIcon({ name: item.kind === 'skill' ? 'skill' : 'command', iconSize: 18, color: this.accent }) }
          .width(34).height(34).borderRadius(9).backgroundColor($r('app.color.selected_background'))
        Column({ space: 5 }) {
          Text(item.name).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (item.description) Text(item.description).fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.command).fontSize(11).fontFamily('monospace').fontColor(this.accent).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        WorkbenchIcon({ name: 'plus', iconSize: 16, color: $r('app.color.text_muted') })
      }.width('100%').padding({ top: 12, bottom: 12, left: 4, right: 4 }).alignItems(VerticalAlign.Top)
    }.width('100%').constraintSize({ minHeight: 76 }).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
      .enabled(this.actionsEnabled).accessibilityText(item.name + '，' + item.description + '，填入 ' + item.command)
      .onClick(() => this.choose(item))
  }
  @Builder private picker() {
    Column({ space: 8 }) {
      Row() {
        Text('Skills 与快捷命令').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'close', iconSize: 18 }) }
          .width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
          .accessibilityText('关闭命令选择').onClick(() => this.pickerOpen = false)
      }.width('100%')
      List({ scroller: this.scroller, space: 8 }) {
        ListItem() {
          Column({ space: 8 }) {
            Text('选中后填入草稿，编辑完成再发送。').fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
            Row({ space: 6 }) {
              WorkbenchIcon({ name: 'search', iconSize: 17, color: $r('app.color.text_muted') })
              TextInput({ text: this.query, placeholder: '搜索名称或用途' }).layoutWeight(1).height(44).fontSize(13)
                .padding({ left: 0, right: 4 }).backgroundColor(Color.Transparent).onChange((value: string) => this.query = value)
            }.width('100%').padding({ left: 10, right: 4 }).borderRadius(10).backgroundColor($r('app.color.raised_background'))
            Scroll() {
              Row({ space: 2 }) { this.filter('all', '全部'); this.filter('skill', 'Skills'); this.filter('prompt', '快捷命令') }
            }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
          }.width('100%')
        }
        if (this.loading) {
          ListItem() {
            Row({ space: 8 }) { LoadingProgress().width(18).height(18); Text('读取当前项目资源…').fontSize(12).fontColor($r('app.color.text_secondary')) }
              .width('100%').height(112).justifyContent(FlexAlign.Center)
          }
        } else if (this.error) {
          ListItem() {
            Column({ space: 12 }) {
              Text(this.error).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
                .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
              Button('重新加载', { type: ButtonType.Normal, stateEffect: false }).height(44).padding({ left: 18, right: 18 })
                .fontSize(12).fontColor(this.accent).backgroundColor($r('app.color.selected_background')).borderRadius(10).onClick(() => this.reload())
            }.width('100%').padding({ top: 16, bottom: 16 })
          }
        } else if (this.items().length === 0) {
          ListItem() {
            Column({ space: 8 }) {
              WorkbenchIcon({ name: 'command', iconSize: 28, color: $r('app.color.text_muted') })
              Text(this.resources.length ? '没有匹配的命令' : '当前机器与项目还没有可用资源').fontSize(13).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
              if (!this.resources.length) {
                Text('支持项目 .pi/skills 与 .pi/prompts，以及 Pi 的个人资源目录。').fontSize(11).lineHeight(17)
                  .fontColor($r('app.color.text_muted')).textAlign(TextAlign.Center)
              }
            }.width('100%').padding({ top: 22, bottom: 22 })
          }
        } else {
          ForEach(this.items(), (item: AgentResource) => { ListItem() { this.resourceRow(item) } }, (item: AgentResource) => item.id)
        }
        ListItem() {
          Row() {
            Text('来自当前机器与项目').fontSize(11).fontColor($r('app.color.text_muted')).layoutWeight(1)
            Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'refresh', iconSize: 16, color: $r('app.color.text_secondary') }) }
              .width(44).height(44).padding(0).backgroundColor(Color.Transparent).enabled(!this.loading)
              .accessibilityText('刷新资源列表').onClick(() => this.reload())
          }.width('100%')
        }
      }.width('100%').constraintSize({ maxHeight: this.bodyHeight() }).scrollBar(BarState.Auto)
    }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: 12 }).backgroundColor($r('app.color.panel_background'))
      .alignItems(HorizontalAlign.Start)
  }
  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      WorkbenchIcon({ name: 'plus', iconSize: 23, color: $r('app.color.text_primary') })
    }.id('composer-add-attachment').width(44).height(44).padding(0).borderRadius(12)
      .backgroundColor(Color.Transparent).enabled(this.actionsEnabled).accessibilityText('添加图片、文件或快捷命令')
      .onClick(() => { this.onBeforeOpen(); this.menuOpen = !this.menuOpen; })
      .bindPopup(this.menuOpen, { builder: this.menu, placement: Placement.Top, width: this.menuWidth(), popupColor: Color.Transparent,
        enableArrow: false, radius: 14, targetSpace: 8, autoCancel: true, focusable: true,
        onStateChange: (event) => { if (!event.isVisible) this.menuOpen = false; } })
      .bindSheet(this.pickerOpen, this.picker, { preferType: this.availableWidth < 520 ? SheetType.BOTTOM : SheetType.POPUP,
        width: this.panelWidth(), height: SheetSize.FIT_CONTENT, showClose: false, dragBar: false,
        backgroundColor: $r('app.color.panel_background'), maskColor: '#30000000', enableOutsideInteractive: false,
        onWillDismiss: (action: DismissSheetAction) => { this.pickerOpen = false; action.dismiss(); } })
  }
}
