import { HostProfile } from '../model/HostProfile';
import { ChatMessage, TaskSession, ToolKind } from '../model/WorkbenchModels';
import { WorkbenchIcon } from './WorkbenchIcon';

/** Conversation surface. Remote execution and permission decisions belong to the page. */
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
  onApproval: (allowed: boolean) => void = (_allowed: boolean): void => {};
  onOpenTool: (kind: ToolKind) => void = (_kind: ToolKind): void => {};
  onRestoreHeader: () => void = (): void => {};
  onToggleWorkspace: () => void = (): void => {};
  onOpenTasks: () => void = (): void => {};
  onVoice: () => void = (): void => {};

  @State private executionExpanded: boolean = false;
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
      this.executionExpanded = false;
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

  private hasExampleActivity(): boolean {
    return this.host.isDemo === true && this.task.id === 'demo-auth' && this.task.approval !== 'none';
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
  private executionRecord() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 5 }) {
          WorkbenchIcon({
            name: this.executionExpanded ? 'chevron-down' : 'chevron-right',
            iconSize: 14,
            color: $r('app.color.text_secondary')
          })
          Text(this.executionExpanded ? '收起执行记录' : '查看执行记录')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
          Blank()
          Text('示例')
            .fontSize(11)
            .fontColor($r('app.color.text_muted'))
        }
        .width('100%')
      }
      .width('100%')
      .height(44)
      .padding(0)
      .borderRadius(6)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.executionExpanded ? '收起示例执行记录' : '展开示例执行记录')
      .onClick((): void => {
        this.executionExpanded = !this.executionExpanded;
      })
      if (this.executionExpanded) {
        Column({ space: 5 }) {
          Text('读取 src/auth/callback.ts')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
          Text('检查重定向参数与回归用例')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
          Text('准备修改 2 个文件')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: 19, right: 8, bottom: 8 })
      }
    }
    .width('100%')
  }

  @Builder
  private approvalCard() {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: 'shield', iconSize: 17, color: $r('app.color.warning_color') })
        Text('需要你确认')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        if (this.host.isDemo === true) {
          Text('示例')
            .fontSize(11)
            .fontColor($r('app.color.text_muted'))
        }
      }
      .width('100%')
      Text(`在 ${this.host.name} 运行项目测试`)
        .width('100%')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
      Text(this.task.id === 'demo-auth' ? 'npm test -- auth-redirect' : 'npm test')
        .width('100%')
        .fontSize(12)
        .fontFamily('monospace')
        .fontColor($r('app.color.text_primary'))
        .padding({ left: 8, right: 8, top: 8, bottom: 8 })
        .borderRadius(6)
        .backgroundColor($r('app.color.app_background'))
        .copyOption(CopyOptions.InApp)
      Text(this.task.directory)
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
      Row({ space: 8 }) {
        Blank()
        Button('拒绝', { type: ButtonType.Normal })
          .height(44)
          .padding({ left: 16, right: 16 })
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .borderRadius(9)
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: $r('app.color.divider_color') })
          .onClick((): void => this.onApproval(false))
        Button('允许本次', { type: ButtonType.Normal })
          .height(44)
          .padding({ left: 16, right: 16 })
          .fontSize(13)
          .fontColor($r('app.color.accent_content'))
          .borderRadius(9)
          .backgroundColor($r('app.color.accent_color'))
          .onClick((): void => this.onApproval(true))
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 9, right: 9, top: 8, bottom: 8 })
    .borderRadius(12)
    .backgroundColor($r('app.color.raised_background'))
    .border({ width: 1, color: $r('app.color.divider_color') })
  }

  @Builder
  private changesLink() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'diff', iconSize: 18, color: $r('app.color.text_secondary') })
        Text(this.task.reviewed ? '已查看改动' : '文件改动')
          .fontSize(13)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text('2 文件')
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
        Text('+18')
          .fontSize(11)
          .fontColor($r('app.color.success_color'))
        Text('−4')
          .fontSize(11)
          .fontColor($r('app.color.error_color'))
        WorkbenchIcon({ name: 'chevron-right', iconSize: 15, color: $r('app.color.text_secondary') })
      }
      .width('100%')
    }
    .width('100%')
    .height(44)
    .padding({ left: 9, right: 9 })
    .borderRadius(10)
    .backgroundColor($r('app.color.raised_background'))
    .border({ width: 1, color: $r('app.color.divider_color') })
    .accessibilityText('查看示例文件改动，2 个文件，增加 18 行，删除 4 行')
    .onClick((): void => this.onOpenTool('diff'))
  }

  @Builder
  private composerMenu() {
    Menu() {
      MenuItem({ content: (this.host.isDemo === true ? '示例 · ' : '未连接 · ') + this.host.name }).enabled(false)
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
          .opacity(this.task.draft.trim().length === 0 ? 0.45 : 1)
          .enabled(this.task.draft.trim().length > 0)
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
              Text('从一个任务开始')
                .fontSize(17)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text('描述你希望 pi 完成的工作。')
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding({ top: 32, bottom: 24 })
          }
          ForEach(this.task.messages, (message: ChatMessage) => {
            this.message(message);
          }, (message: ChatMessage) => message.id)
          if (this.hasExampleActivity()) {
            this.executionRecord();
          }
          if (this.task.approval === 'pending') {
            this.approvalCard();
          } else if (this.task.approval === 'allowed' || this.task.approval === 'rejected') {
            Row({ space: 6 }) {
              WorkbenchIcon({
                name: this.task.approval === 'allowed' ? 'check' : 'close',
                iconSize: 14,
                color: $r('app.color.text_secondary')
              })
              Text(this.task.approval === 'allowed' ? '已允许本次操作' : '已拒绝本次操作')
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding({ top: 4, bottom: 4 })
          }
          if (this.hasExampleActivity()) {
            this.changesLink();
          }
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
