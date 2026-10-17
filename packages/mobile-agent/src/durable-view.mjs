import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { AgentDoc, LiveDoc, Harness, configure, createRegistry, defineDoc } from '@earendil-works/pi-durable';
import { Account, activeConversation } from './durable-branch.mjs';
import { createDurableHistory } from './durable-history.mjs';
import { findSubmission } from './durable-requests.mjs';
import { supportsFastMode } from '../../remote/src/fast-mode.mjs';

export function createDurableReader(harness, root, storage, cache) {
  const history = createDurableHistory(root, storage, cache);
  async function execution(requestId) {
    const inspection = await harness.inspect(context);
    const submission = requestId ? await findSubmission(storage, root.id, requestId, context) :
      inspection.submissions.at(-1) ?? await history.latestSubmission();
    // Pi's background maintenance (for example compaction) does not keep the user request running.
    const busy = inspection.tasks.some(task => !task.record.background) || inspection.submissions.length > 0;
    const status = busy ? 'running' : submission?.status === 'unanswered' ? submission.reason === 'aborted' ? 'interrupted' : 'failed' : 'idle';
    return { status, requestStatus: requestId ? submission?.status ?? 'missing' : undefined,
      reason: status === 'failed' && typeof submission?.detail === 'string' ? submission.detail : submission?.reason };
  }
  async function retired(receiptIds = []) {
    const ids = [];
    for (const id of receiptIds) {
      if (!/^durable-[1-9]\d*$/.test(id)) continue;
      const taskId = Number(id.slice(8)); if (!Number.isSafeInteger(taskId)) continue;
      const task = await harness.getTask(taskId, context);
      if (task?.kind === 'agentgo.tool-invocation' && task.state.status === 'terminal') ids.push(id);
    }
    return ids;
  }
  async function read({ selection, accountId, requestId, receiptIds, direction, cursor, entryId, navigation, offset, abort, detailRef, field, limit } = {}) {
    if (abort) await root.abort(context, { background: true });
    if (selection) {
      if (!accountId) throw Error('请选择可用的手机模型服务');
      if (selection.fastMode !== undefined && typeof selection.fastMode !== 'boolean') throw Error('Fast mode must be a boolean.');
      if (selection.fastMode && !supportsFastMode(selection)) throw Error('Fast mode is unavailable for this model.');
      await root.commit(async tx => {
        await configure(tx, root.id, { model: { provider: selection.provider, modelId: selection.modelId }, thinkingLevel: selection.thinkingLevel || 'off' });
        (await tx.doc(Account, root.id)).accountId = accountId;
        (await tx.doc(Account, root.id)).fastMode = selection.fastMode === true;
      }, context);
    }
    const agent = await harness.snapshot(AgentDoc, root.id, context);
    const account = await harness.snapshot(Account, root.id, context);
    const live = await harness.snapshot(LiveDoc, root.id, context);
    const page = detailRef ? {detail:await history.detail({detailRef,field,offset,limit})} :
      navigation ? { navigation: await history.navigation(requestId, offset, cursor) } : await history.page({ direction, cursor, entryId, requestId, live });
    return { accountId: account?.accountId ?? '', provider: agent?.model?.provider ?? '', modelId: agent?.model?.modelId ?? '', thinkingLevel: agent?.thinkingLevel ?? '',
      fastMode: account?.fastMode === true, ...page, execution: await execution(requestId), retiredReceipts: await retired(receiptIds) };
  }
  return { read, execution, track: history.track, async delta(requestId) { return { ...await history.delta(requestId, await harness.snapshot(LiveDoc, root.id, context)), execution: await execution(requestId) }; } };
}

/** Opening/configuring a viewer never enables scheduling. Only an explicit abort does. */
export async function readDurableView({ storage, models, cache, ...options }) {
  const harness = await Harness.open(storage, { models, registry: createRegistry() }, context);
  try {
    if (options.selection && !models.getModel(options.selection.provider, options.selection.modelId)) throw Error('请选择可用的手机模型服务');
    const root = await activeConversation(harness);
    return await createDurableReader(harness, root, storage, cache).read(options);
  } finally { await harness.close(context); }
}
