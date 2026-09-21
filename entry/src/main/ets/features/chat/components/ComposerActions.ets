import { AgentResource } from '../../../core/agent/AgentProtocol';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { resourceItems } from '../model/ConversationResources';

@Component
export struct ComposerActions {
  @Prop @Watch('onTaskChanged') taskId: string = '';
  @Prop actionsEnabled: boolean = true;
  @Prop availableWidth: number = 340;
  @Prop availableHeight: number = 700;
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
        Stack() { WorkbenchIcon({ name: icon, iconSize: 17, color: $r('app.color.text_secondary') }) }
          .width(30).height(30).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_chip'))
        Column({ space: 3 }) {
          Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(subtitle).fontSize(12).fontColor($r('app.color.text_muted')).maxLines(2)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding({ left: 8, right: 8, top: 8, bottom: 8 })
    }.width('100%').constraintSize({ minHeight: 56 }).padding(0).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
      .enabled(this.actionsEnabled).onClick(() => { if (!this.actionsEnabled) return; this.menuOpen = false; action(); })
  }
  @Builder private menu() {
    Column({ space: 2 }) {
      this.menuItem('image', '照片与图片', '交给视觉模型识别', () => this.onAddImages())
      this.menuItem('file', '上传文件', '文档、代码与其他文件', () => this.onAddFiles())
      Divider().strokeWidth(0.5).color($r('app.color.component_border')).margin({ left: 8, right: 8, top: 3, bottom: 3 })
      this.menuItem('command', 'Skills 与快捷命令', '来自当前机器与项目', () => this.openResources())
    }.width('100%').padding(5).borderRadius(ComponentMetrics.popupRadius).backgroundColor($r('app.color.component_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
      .shadow({ radius: 20, color: $r('app.color.component_shadow'), offsetY: 6 })
  }
  @Builder private filter(value: string, label: string) {
    Button(label, { type: ButtonType.Normal, stateEffect: false }).height(44).constraintSize({ minWidth: 44 })
      .padding({ left: 12, right: 12 }).fontSize(12).borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(this.kind === value ? $r('app.color.component_highlight') : Color.Transparent)
      .border({ width: this.kind === value ? 0.5 : 0, color: $r('app.color.component_border') })
      .fontColor(this.kind === value ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
      .onClick(() => { this.kind = value; this.scroller.scrollToIndex(0); })
  }
  @Builder private resourceRow(item: AgentResource) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 10 }) {
        Stack() { WorkbenchIcon({ name: item.kind === 'skill' ? 'skill' : 'command', iconSize: 17, color: $r('app.color.text_secondary') }) }
          .width(30).height(30).borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.component_chip'))
        Column({ space: 4 }) {
          Text(item.name).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (item.description) Text(item.description).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.command).fontSize(12).fontFamily('monospace').fontColor($r('app.color.text_secondary')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .backgroundColor($r('app.color.component_chip')).borderRadius(ComponentMetrics.chipRadius)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        WorkbenchIcon({ name: 'plus', iconSize: 16, color: $r('app.color.text_muted') })
      }.width('100%').padding({ top: 10, bottom: 10, left: 6, right: 6 }).alignItems(VerticalAlign.Top)
    }.width('100%').constraintSize({ minHeight: 76 }).padding(0).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
      .enabled(this.actionsEnabled).accessibilityText(item.name + '，' + item.description + '，填入 ' + item.command)
      .onClick(() => this.choose(item))
  }
  @Builder private picker() {
    Column({ space: 8 }) {
      Row() {
        Text('Skills 与快捷命令').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'close', iconSize: 18 }) }
          .width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
          .accessibilityText('关闭命令选择').onClick(() => this.pickerOpen = false)
      }.width('100%')
      List({ scroller: this.scroller, space: 8 }) {
        ListItem() {
          Column({ space: 8 }) {
            Text('选择命令填入草稿，编辑后发送。').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
            Row({ space: 6 }) {
              WorkbenchIcon({ name: 'search', iconSize: 17, color: $r('app.color.text_muted') })
              TextInput({ text: this.query, placeholder: '搜索名称或用途' }).layoutWeight(1).height(44).fontSize(13)
                .padding({ left: 0, right: 4 }).fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
                .backgroundColor(Color.Transparent).onChange((value: string) => this.query = value)
            }.width('100%').padding({ left: 10, right: 4 }).borderRadius(ComponentMetrics.controlRadius)
              .border({ width: 0.5, color: $r('app.color.component_border') }).backgroundColor($r('app.color.component_inset'))
            Scroll() {
              Row({ space: 2 }) { this.filter('all', '全部'); this.filter('skill', 'Skills'); this.filter('prompt', '快捷命令') }
                .padding(2).backgroundColor($r('app.color.component_inset')).borderRadius(ComponentMetrics.controlRadius + 2)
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
                .fontSize(12).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.component_highlight')).borderRadius(ComponentMetrics.controlRadius).onClick(() => this.reload())
            }.width('100%').padding({ top: 16, bottom: 16 })
          }
        } else if (this.items().length === 0) {
          ListItem() {
            Column({ space: 8 }) {
              WorkbenchIcon({ name: 'command', iconSize: 28, color: $r('app.color.text_muted') })
              Text(this.resources.length ? '没有匹配的命令' : '当前机器与项目还没有可用资源').fontSize(13).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
              if (!this.resources.length) {
                Text('支持项目 .pi/skills 与 .pi/prompts，以及 Pi 的个人资源目录。').fontSize(12).lineHeight(18)
                  .fontColor($r('app.color.text_muted')).textAlign(TextAlign.Center)
              }
            }.width('100%').padding({ top: 22, bottom: 22 })
          }
        } else {
          ForEach(this.items(), (item: AgentResource) => { ListItem() { this.resourceRow(item) } }, (item: AgentResource) => item.id)
        }
        ListItem() {
          Row() {
            Text('来自当前机器与项目').fontSize(12).fontColor($r('app.color.text_muted')).layoutWeight(1)
            Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'refresh', iconSize: 16, color: $r('app.color.text_secondary') }) }
              .width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius).enabled(!this.loading)
              .accessibilityText('刷新资源列表').onClick(() => this.reload())
          }.width('100%')
        }
      }.width('100%').constraintSize({ maxHeight: this.bodyHeight() }).scrollBar(BarState.Auto)
    }.width('100%').padding({ left: 12, right: 12, top: 6, bottom: 8 }).backgroundColor($r('app.color.component_surface'))
      .alignItems(HorizontalAlign.Start)
  }
  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Stack() { WorkbenchIcon({ name: 'plus', iconSize: 20, color: $r('app.color.text_primary') }) }
        .width(30).height(30).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor(this.menuOpen ? $r('app.color.component_highlight') : $r('app.color.component_chip'))
        .border({ width: 0.5, color: $r('app.color.component_border') })
    }.id('composer-add-attachment').width(44).height(44).padding(0).borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(Color.Transparent).enabled(this.actionsEnabled).accessibilityText('添加图片、文件或快捷命令')
      .onClick(() => { this.onBeforeOpen(); this.menuOpen = !this.menuOpen; })
      .bindPopup(this.menuOpen, { builder: this.menu, placement: Placement.Top, width: this.menuWidth(), popupColor: Color.Transparent,
        enableArrow: false, radius: ComponentMetrics.popupRadius, targetSpace: 8, autoCancel: true, focusable: true,
        onStateChange: (event) => { if (!event.isVisible) this.menuOpen = false; } })
      .bindSheet(this.pickerOpen, this.picker, { preferType: this.availableWidth < 520 ? SheetType.BOTTOM : SheetType.POPUP,
        width: this.panelWidth(), height: SheetSize.FIT_CONTENT, showClose: false, dragBar: false,
        backgroundColor: $r('app.color.component_surface'), maskColor: '#30000000', enableOutsideInteractive: false,
        onWillDismiss: (action: DismissSheetAction) => { this.pickerOpen = false; action.dismiss(); } })
  }
}
