import { HostProfile } from '../model/HostProfile';
import { ChatMessage, TaskSession, ToolKind } from '../model/WorkbenchModels';
import { WorkbenchIcon } from './WorkbenchIcon';

/** Local task notes and saved conversation history. Agent execution is deferred. */
@Component
export struct ConversationPane {
  @Prop
  @Watch('onTaskChanged')
  task: TaskSession;
  @Prop host: HostProfile;
  @Prop headerHidden: boolean = false;
  @Prop toolsOpen: boolean = false;
  onDraft: (value: string) => void = (_value: string): void => {};
  onSend: () => void = (): void => {};
  onOpenTool: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  onRestoreHeader: () => void = (): void => {};
  onToggleWorkspace: () => void = (): void => {};
  onOpenTasks: () => void = (): void => {};
  onVoice: () => void = (): void => {};

  private messageScroller: Scroller = new Scroller();
  private visibleTaskId: string = '';
  private visibleMessageCount: number = 0;
  private scrollTimer: number = -1;
  private scrollOffsets: Map<string, number> = new Map<string, number>();
  private restoringScroll: boolean = false;

  aboutToAppear(): void {
    this.onTaskChanged();
  }

  aboutToDisappear(): void {
    this.rememberScrollOffset();
    if (this.scrollTimer !== -1) {
      clearTimeout(this.scrollTimer);
      this.scrollTimer = -1;
    }
  }

  private onTaskChanged(): void {
    const switched = this.visibleTaskId !== this.task.id;
    if (switched) {
      this.rememberScrollOffset();
    }
    if (switched || this.visibleMessageCount !== this.task.messages.length) {
      this.visibleTaskId = this.task.id;
      this.visibleMessageCount = this.task.messages.length;
      const nextTaskId = this.task.id;
      const savedOffset = switched ? this.scrollOffsets.get(nextTaskId) : undefined;
      this.restoringScroll = true;
      if (this.scrollTimer !== -1) {
        clearTimeout(this.scrollTimer);
      }
      this.scrollTimer = setTimeout((): void => {
        if (this.visibleTaskId === nextTaskId) {
          if (typeof savedOffset === 'number') {
            this.messageScroller.scrollTo({ xOffset: 0, yOffset: savedOffset });
          } else {
            this.messageScroller.scrollEdge(Edge.Bottom);
          }
          this.restoringScroll = false;
        }
        this.scrollTimer = -1;
      }, 60);
    }
  }

  private rememberScrollOffset(): void {
    if (this.visibleTaskId.length > 0 && !this.restoringScroll) {
      this.scrollOffsets.set(this.visibleTaskId, this.messageScroller.currentOffset().yOffset);
    }
  }

  private insertDirectory(): void {
    const separator = this.task.draft.length > 0 && !this.task.draft.endsWith(' ') ? ' ' : '';
    this.onDraft(`${this.task.draft}${separator}@${this.task.directory} `);
  }

  @Builder
  private message(message: ChatMessage) {
    if (message.role === 'user') {
      Row() {
        Column({ space: 3 }) {
          Text(message.text)
            .width('100%')
            .fontSize(14)
            .lineHeight(21)
            .fontColor($r('app.color.text_primary'))
            .copyOption(CopyOptions.InApp)
          if (message.time.length > 0) {
            Text(message.time)
              .fontSize(11)
              .fontColor($r('app.color.text_muted'))
          }
        }
        .width('92%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .borderRadius(12)
        .backgroundColor($r('app.color.raised_background'))
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
    } else if (message.role === 'system') {
      Text(message.text)
        .width('100%')
        .fontSize(12)
        .lineHeight(18)
        .fontColor($r('app.color.text_secondary'))
        .padding({ top: 3, bottom: 3 })
        .copyOption(CopyOptions.InApp)
    } else {
      Column({ space: 5 }) {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: 'agent', iconSize: 16, color: $r('app.color.text_secondary') })
          Text('助手')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Blank()
          Text(message.time)
            .fontSize(11)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
        Text(message.text)
          .width('100%')
          .fontSize(14)
          .lineHeight(21)
          .fontColor($r('app.color.text_primary'))
          .copyOption(CopyOptions.InApp)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ top: 4, bottom: 4 })
    }
  }

  @Builder
  private composerMenu() {
    Menu() {
      MenuItem({ content: this.host.name }).enabled(false)
      MenuItem({ content: this.task.directory }).enabled(false)
      if (this.headerHidden) {
        MenuItem({ content: '显示顶部任务栏' }).onClick((): void => this.onRestoreHeader())
      }
      MenuItem({ content: '任务列表' }).onClick((): void => this.onOpenTasks())
      MenuItem({ content: '引用项目目录' }).onClick((): void => this.insertDirectory())
      MenuItem({ content: '浏览项目文件' }).onClick((): void => this.onOpenTool('tree'))
      MenuItem({ content: '打开终端' }).onClick((): void => this.onOpenTool('terminal'))
    }
  }

  @Builder
  private composer() {
    Column({ space: 0 }) {
      Column({ space: 0 }) {
        TextArea({
          text: this.task.draft,
          placeholder: this.task.approval === 'pending' ? '补充要求，或先确认上方操作…' : '描述任务，或补充你的想法…'
        })
          .width('100%')
          .height(42)
          .maxLines(3)
          .padding({ left: 10, right: 10, top: 8, bottom: 2 })
          .fontSize(14)
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_muted'))
          .backgroundColor(Color.Transparent)
          .borderRadius(12)
          .enterKeyType(EnterKeyType.NEW_LINE)
          .onChange((value: string): void => this.onDraft(value))
          .accessibilityText('任务消息输入框')
        Row({ space: 0 }) {
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'more', iconSize: 19, color: $r('app.color.text_secondary') })
          }.id('composer-more').width(44).height(44).padding(0)
            .backgroundColor(Color.Transparent).borderRadius(8)
            .accessibilityText('更多：主机信息、顶部和任务列表').bindMenu(this.composerMenu)
          Blank().layoutWeight(1)
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: this.toolsOpen ? 'panel-right-close' : 'panel-right', iconSize: 18,
              color: $r('app.color.text_secondary') })
          }.id('composer-workspace-toggle').width(44).height(44).padding(0)
            .backgroundColor(Color.Transparent).borderRadius(8)
            .accessibilityText(this.toolsOpen ? '收起工作区' : '恢复上次的工作区标签')
            .onClick((): void => this.onToggleWorkspace())
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'mic', iconSize: 19, color: $r('app.color.text_secondary') })
          }
          .width(44)
          .height(44)
          .padding(0)
          .backgroundColor(Color.Transparent)
          .borderRadius(8)
          .accessibilityText('语音输入')
          .onClick((): void => this.onVoice())
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: 'send', iconSize: 20, color: $r('app.color.accent_content') })
          }
          .width(44)
          .height(44)
          .padding(0)
          .backgroundColor($r('app.color.accent_color'))
          .borderRadius(11)
          .opacity(0.35)
          .enabled(false)
          .accessibilityText('发送消息')
          .onClick((): void => this.onSend())
        }
        .width('100%')
        .padding({ left: 2, right: 4, bottom: 4 })
      }
      .width('100%')
      .borderRadius(15)
      .backgroundColor($r('app.color.raised_background'))
      .border({ width: 1, color: $r('app.color.divider_color') })
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 6, bottom: 4 })
    .backgroundColor($r('app.color.app_background'))
  }

  build() {
    Column({ space: 0 }) {
      Scroll(this.messageScroller) {
        Column({ space: 6 }) {
          if (this.task.messages.length === 0) {
            Column({ space: 6 }) {
              WorkbenchIcon({ name: 'agent', iconSize: 24, color: $r('app.color.text_muted') })
              Text('任务草稿')
                .fontSize(17)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text('SSH 终端已可用。Agent 对话后续接入，草稿保存在本机。')
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding({ top: 32, bottom: 24 })
          }
          ForEach(this.task.messages, (message: ChatMessage) => {
            this.message(message);
          }, (message: ChatMessage) => message.id)

        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 10, right: 10, top: 8, bottom: 4 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
      .onScrollStop((): void => this.rememberScrollOffset())
      this.composer();
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.app_background'))
  }
}
