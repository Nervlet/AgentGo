import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { defineDoc } from '@earendil-works/pi-durable';

export const Account = defineDoc({ checkpointWhen: () => false, kind: 'agentgo.account', version: 1, scope: 'conversation', history: 'latest', fork: 'current', initial: () => ({ accountId: '', fastMode: false }) });
const Active = defineDoc({ checkpointWhen: () => false, kind: 'agentgo.active-conversation', version: 1, scope: 'session', initial: () => ({ conversationId: 0, requestId: '', entryId: '', prompt: '' }) });

/** An internal Pi branch keeps the same App task identity. The pointer and fork commit together. */
export async function activeConversation(harness, options) {
  const anchor = await harness.root(context, options);
  const active = await harness.snapshot(Active, context);
  const root = active?.conversationId ? await harness.conversation(active.conversationId, context) : anchor;
  if (!root) throw Error('会话上下文位置无效');
  return root;
}

export async function replaceLatestInput(harness, root, { entryId, requestId, prompt, agent }) {
  const active = await harness.snapshot(Active, context);
  if (active?.requestId === requestId) {
    if (active.entryId !== entryId || active.prompt !== prompt) throw Error('此请求标识已用于不同内容');
    return root;
  }
  const inspection = await harness.inspect(context);
  if (inspection.tasks.length || inspection.submissions.length) throw Error('请先停止当前任务再编辑');
  let selected, cursor;
  do {
    const page = await root.entries({}, 40, cursor, context);
    selected = page.items.find(entry => entry.model?.some(message => message.role === 'user'));
    cursor = page.next;
  } while (!selected && cursor);
  if (!selected || String(selected.id) !== entryId) throw Error('只能编辑最后一条用户消息，请刷新后重试');
  const parent = (await root.entries({ maxEntryId: selected.id - 1 }, 1, undefined, context)).items[0];
  const account = await harness.snapshot(Account, root.id, context);
  const options = { ownership: { kind: 'ownerless' }, agent, init: async (tx, id) => {
    Object.assign(await tx.doc(Active), { conversationId: id, requestId, entryId, prompt });
    (await tx.doc(Account, id)).accountId = account?.accountId ?? '';
    (await tx.doc(Account, id)).fastMode = account?.fastMode === true;
  } };
  return parent ? root.fork(parent.id, options, context) : harness.createConversation(options, context);
}
