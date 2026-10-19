import { localized } from '../../../shared/i18n/Localization';
import { AgentResource } from '../../../core/agent/AgentProtocol';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { resourceItems } from '../model/ConversationResources';

@Component
export struct ComposerActions {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('onTaskChanged') taskId: string = '';
  @Prop actionsEnabled: boolean = true;
  @Prop localSession: boolean = false;
  @Prop showResources: boolean = true;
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
      if (this.alive && taskId === this.taskId && generation === this.generation) this.error = (error as Error).message || this.localized($r('app.string.chat_could_not_load_commands_try_again'));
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
      this.menuItem('image', this.localized($r('app.string.chat_photos_and_images')),
        this.localized(this.localSession ? $r('app.string.chat_stage_for_local_agent') : $r('app.string.chat_analyze_with_a_vision_model')), () => this.onAddImages())
      this.menuItem('file', this.localized($r('app.string.chat_upload_file')),
        this.localized(this.localSession ? $r('app.string.chat_stage_for_local_agent') : $r('app.string.chat_documents_code_and_other_files')), () => this.onAddFiles())
      if (this.showResources) {
        Divider().strokeWidth(0.5).color($r('app.color.component_border')).margin({ left: 8, right: 8, top: 3, bottom: 3 })
        this.menuItem('command', this.localized($r('app.string.chat_skills_and_commands')), this.localized($r('app.string.chat_from_the_current_host_and_project')), () => this.openResources())
      }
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
      .enabled(this.actionsEnabled).accessibilityText(this.localized($r('app.string.chat_insert_command_label'), item.name, item.description, item.command))
      .onClick(() => this.choose(item))
  }
  @Builder private picker() {
    Column({ space: 8 }) {
      Row() {
        Text($r('app.string.chat_skills_and_commands')).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'close', iconSize: 18 }) }
          .width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
          .accessibilityText(this.localized($r('app.string.chat_close_command_picker'))).onClick(() => this.pickerOpen = false)
      }.width('100%')
      List({ scroller: this.scroller, space: 8 }) {
        ListItem() {
          Column({ space: 8 }) {
            Text($r('app.string.chat_choose_a_command_to_insert_into_your_draft_then_edit_and_send_it')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
            Row({ space: 6 }) {
              WorkbenchIcon({ name: 'search', iconSize: 17, color: $r('app.color.text_muted') })
              TextInput({ text: this.query, placeholder: this.localized($r('app.string.chat_search_name_or_purpose')) }).layoutWeight(1).height(44).fontSize(13)
                .padding({ left: 0, right: 4 }).fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
                .backgroundColor(Color.Transparent).onChange((value: string) => this.query = value)
            }.width('100%').padding({ left: 10, right: 4 }).borderRadius(ComponentMetrics.controlRadius)
              .border({ width: 0.5, color: $r('app.color.component_border') }).backgroundColor($r('app.color.component_inset'))
            Scroll() {
              Row({ space: 2 }) { this.filter('all', this.localized($r('app.string.chat_all'))); this.filter('skill', 'Skills'); this.filter('prompt', this.localized($r('app.string.chat_commands'))) }
                .padding(2).backgroundColor($r('app.color.component_inset')).borderRadius(ComponentMetrics.controlRadius + 2)
            }.width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
          }.width('100%')
        }
        if (this.loading) {
          ListItem() {
            Row({ space: 8 }) { LoadingProgress().width(18).height(18); Text($r('app.string.chat_loading_project_resources')).fontSize(12).fontColor($r('app.color.text_secondary')) }
              .width('100%').height(112).justifyContent(FlexAlign.Center)
          }
        } else if (this.error) {
          ListItem() {
            Column({ space: 12 }) {
              Text(this.error).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
                .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
              Button(this.localized($r('app.string.chat_reload')), { type: ButtonType.Normal, stateEffect: false }).height(44).padding({ left: 18, right: 18 })
                .fontSize(12).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.component_highlight')).borderRadius(ComponentMetrics.controlRadius).onClick(() => this.reload())
            }.width('100%').padding({ top: 16, bottom: 16 })
          }
        } else if (this.items().length === 0) {
          ListItem() {
            Column({ space: 8 }) {
              WorkbenchIcon({ name: 'command', iconSize: 28, color: $r('app.color.text_muted') })
              Text(this.resources.length ? this.localized($r('app.string.chat_no_matching_commands')) : this.localized($r('app.string.chat_no_resources_available_for_this_host_and_project_yet'))).fontSize(13).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
              if (!this.resources.length) {
                Text($r('app.string.chat_supports_project_pi_skills_and_pi_prompts_and_pi_s_personal_resou')).fontSize(12).lineHeight(18)
                  .fontColor($r('app.color.text_muted')).textAlign(TextAlign.Center)
              }
            }.width('100%').padding({ top: 22, bottom: 22 })
          }
        } else {
          ForEach(this.items(), (item: AgentResource) => { ListItem() { this.resourceRow(item) } }, (item: AgentResource) => item.id)
        }
        ListItem() {
          Row() {
            Text($r('app.string.chat_from_the_current_host_and_project')).fontSize(12).fontColor($r('app.color.text_muted')).layoutWeight(1)
            Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'refresh', iconSize: 16, color: $r('app.color.text_secondary') }) }
              .width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius).enabled(!this.loading)
              .accessibilityText(this.localized($r('app.string.chat_refresh_resources'))).onClick(() => this.reload())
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
      .backgroundColor(Color.Transparent).enabled(this.actionsEnabled).accessibilityText(this.localized($r('app.string.chat_add_images_files_or_commands')))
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
