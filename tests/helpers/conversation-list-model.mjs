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

/** Keep all presentation caches on the same mutable locale during language-switch tests. */
export function localizedConversationModels(localeState, parser = parseMarkdown) {
  const globals = { Observed: value => value, __testLocaleState: localeState };
  const conversation = loadEts('entry/src/main/ets/features/chat/model/ConversationPresentation.ets', {
    '../../../core/workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets', {}, globals)
  }, globals);
  const clock = loadEts('entry/src/main/ets/shared/model/ClockTime.ets', {}, globals);
  const messages = loadEts('entry/src/main/ets/features/chat/model/MarkdownPresentation.ets', {
    './ConversationPresentation': conversation, '../../../shared/model/ClockTime': clock
  }, globals);
  const diff = loadEts('entry/src/main/ets/features/chat/model/ToolDiffPresentation.ets', {}, globals);
  const list = loadEts('entry/src/main/ets/features/chat/model/ConversationListData.ets', {
    './MarkdownPresentation': messages,
    '../../../shared/model/ComponentMetrics': loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets'),
    './ToolDiffPresentation': diff, '../../../vendor/chat-markdown/index': { parseMarkdown: parser }
  }, { ...globals, DataOperationType: dataOperations });
  const navigation = loadEts('entry/src/main/ets/features/chat/model/ConversationNavigation.ets', {
    '../../../shared/model/ClockTime': clock
  }, globals);
  return { conversation, messages, list, navigation };
}
