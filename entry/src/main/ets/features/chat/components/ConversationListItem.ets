import { groupedSelectionCopy, localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ConversationAuthor } from './ConversationAuthor';
import { localized } from '../../../shared/i18n/Localization';
import { ConversationDetail } from './ConversationDetail';
import { AgentDetail } from '../../../core/agent/AgentProtocol';
import { ToolDiffView } from './ToolDiffView';
import { ConversationListRow } from '../model/ConversationListData';
import { ConversationMessage } from './ConversationMessage';
import { ConversationReplyActions } from './ConversationReplyActions';
import { ConversationProcess } from './ConversationProcess';
import { ConversationChangedFiles, ConversationChangedFile } from './ConversationChangedFiles';
import { RemoteReadState } from '../../workspace/components/RemoteReadState';
import { ConversationContentBlock } from './ConversationContentBlock';
import { MarkdownBlockView } from './MarkdownBlockView';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { ConversationError } from './ConversationError';
import { FeedbackTarget } from '../../settings/model/FeedbackTarget';

@Component
export struct ConversationListItem {
  @Prop groupedSelection: boolean = false;
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink row: ConversationListRow;
  @Prop forkEnabled: boolean = false;
  @Prop forkVisible: boolean = true;
  @Prop editVisible: boolean = false;
  @Prop editEnabled: boolean = false;
  @Prop failureCode: string = '';
  onAccounts: () => void = () => {};
  @Prop recovery: boolean = false;
  @Prop recoveryEnabled: boolean = false;
  onContinue: () => void = () => {};
  onEdit: () => void = () => {};
  onFork: () => void = () => {};
  onFeedback: (target: FeedbackTarget) => void = () => {};
  @Prop taskId: string = '';
  @Prop feedbackSendingId: string = '';
  @Prop feedbackSentIds: string[] = [];
  onReadDetail: (ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error(this.localized($r('app.string.chat_connect_to_the_chat_first'))); };
  onBeforeResize: () => void = () => {};
  onToggleProcess: () => void = () => {};
  onToggleFiles: () => void = () => {};
  onQuoteReply?: (text: string, side: boolean) => void;
  onLoadFiles: () => void = () => {};
  onOpenProcessFile: (path: string) => void = () => {};
  onContentChanged: () => void = () => {};
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToDisappear(): void { this.selections.dispose(); }
  private bottomGap(): number {
    if (this.row.kind === 'process' || this.row.kind === 'changedFiles') return 0;
    return this.row.kind === 'header' ? ComponentMetrics.spaceXs : 7;
  }

  build() {
    Column() {
      if (this.row.kind === 'message') {
        ConversationMessage({ groupedSelection: this.groupedSelection, message: this.row.message,
          editVisible: this.editVisible, editEnabled: this.editEnabled, onEdit: this.onEdit,
          forkEnabled: this.forkEnabled, forkVisible: this.forkVisible, onFork: () => this.onFork(),
          taskId: this.taskId, feedbackSendingId: this.feedbackSendingId, feedbackSentIds: this.feedbackSentIds,
          onFeedback: this.onFeedback, onReadDetail: this.onReadDetail, onBeforeResize: () => this.onBeforeResize() })
      } else if (this.row.kind === 'header') {
        ConversationAuthor({ message: this.row.message }).padding({ top: ComponentMetrics.spaceXs })
      } else if (this.row.kind === 'replyActions') {
        ConversationReplyActions({ message: this.row.message, recovery: this.recovery, onQuoteReply: this.onQuoteReply,
          recoveryEnabled: this.recoveryEnabled, onContinue: this.onContinue })
      } else if (this.row.kind === 'process' || this.row.kind === 'changedFiles') {
        Stack({ alignContent: this.row.kind === 'process' ? Alignment.BottomStart : Alignment.TopStart }) {
          if (this.row.kind === 'process') {
            ConversationProcess({ message: this.row.message, onToggle: () => this.onToggleProcess() })
          } else {
            ConversationChangedFiles({ count: this.row.message.changeCount, expanded: this.row.message.filesExpanded, onToggle: this.onToggleFiles })
          }
          if (this.row.linkedStep) {
            Row().width(1).height((ComponentMetrics.touchSize - ComponentMetrics.iconInline) / 2 - ComponentMetrics.spaceXs)
              .margin({ left: ComponentMetrics.iconInline / 2 - 0.5 }).backgroundColor($r('app.color.workbench_divider'))
              .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
          }
        }.width('100%')
      } else if (this.row.kind === 'changedFilesState') {
        RemoteReadState({ loading: this.row.message.filesLoading, error: this.row.message.filesError, onRetry: this.onLoadFiles })
      } else if (this.row.kind === 'changedFile' && this.row.changedFile) {
        ConversationChangedFile({ file: this.row.changedFile, onOpen: () => this.onOpenProcessFile(this.row.changedFile!.path) })
      } else if (this.row.kind === 'markdown' && this.row.markdown) {
        MarkdownBlockView({ groupedSelection: this.groupedSelection, block: this.row.markdown })
      } else if (this.row.kind === 'toolDiff' && this.row.diff) {
        ToolDiffView({ groupedSelection: this.groupedSelection, chunk: this.row.diff })
      } else if (this.row.kind === 'toolNote') {
        Text(this.row.text).width('100%').fontSize(ComponentMetrics.typeCaption).lineHeight(17).fontColor($r('app.color.text_muted'))
          .padding({ left: 8, right: 8, top: 2, bottom: 2 }).wordBreak(WordBreak.BREAK_ALL)
      } else if (this.row.kind === 'detail' && this.row.content) {
        ConversationDetail({ groupedSelection: this.groupedSelection, block: this.row.content, onRead: this.onReadDetail, onBeforeResize: this.onBeforeResize, onContentChanged: this.onContentChanged })
      } else if ((this.row.kind === 'content' || this.row.kind === 'textDetail') && this.row.content) {
        ConversationContentBlock({ groupedSelection: this.groupedSelection, block: this.row.content, onReadDetail: this.onReadDetail, detailsInline: false,
          previewVisible: this.row.kind === 'textDetail',
          onBeforeResize: () => this.onBeforeResize(), onContentChanged: () => this.onContentChanged() })
      } else if (this.row.kind === 'error') {
        ConversationError({ groupedSelection: this.groupedSelection, message: this.row.message, taskId: this.taskId, sendingId: this.feedbackSendingId,
          recovery: this.recovery, recoveryEnabled: this.recoveryEnabled, onContinue: this.onContinue,
          failureCode: this.failureCode, onAccounts: this.onAccounts,
          sentIds: this.feedbackSentIds, onFeedback: this.onFeedback, onBeforeResize: this.onBeforeResize,
          onContentChanged: this.onContentChanged })
      } else if (this.row.text) {
        Text(this.row.text, { controller: this.selections.controller() }).width('100%').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
          .fontFamily(this.row.kind === 'toolText' ? 'monospace' : 'HarmonyOS Sans')
          .fontColor(this.row.kind === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
          .copyOption(CopyOptions.LocalDevice)
          .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
          .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: this.row.inset ? 10 : 0, right: this.row.inset ? 2 : 0, bottom: this.bottomGap() })
      .border({ width: { left: this.row.inset ? 0.5 : 0 }, color: $r('app.color.subtle_border') })
  }
}
