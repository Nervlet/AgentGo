import { parseMarkdown } from '../../packages/chat-markdown/src/index.js';
import { loadEts } from './ets-loader.mjs';

export const conversationPresentation = loadEts('entry/src/main/ets/features/chat/model/ConversationPresentation.ets', {
  '../../../core/workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets')
});
export const presentationModel = loadEts('entry/src/main/ets/features/chat/model/MarkdownPresentation.ets', {
  './ConversationPresentation': conversationPresentation,
  '../../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets')
}, { Observed: value => value });
export const dataOperations = { ADD: 'add', DELETE: 'delete', CHANGE: 'change', RELOAD: 'reload' };
export function conversationListModel(parser = parseMarkdown) {
  return loadEts('entry/src/main/ets/features/chat/model/ConversationListData.ets', {
    './MarkdownPresentation': presentationModel,
    '../../../shared/model/ComponentMetrics': loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets'),
    './ToolDiffPresentation': loadEts('entry/src/main/ets/features/chat/model/ToolDiffPresentation.ets', {}, { Observed: value => value }),
    '../../../vendor/chat-markdown/index': { parseMarkdown: parser }
  }, { Observed: value => value, DataOperationType: dataOperations });
}
export const frameModel = loadEts('entry/src/main/ets/shared/model/FrameUpdate.ets', {
  '@kit.ArkUI': { FrameCallback: class {} }
});
