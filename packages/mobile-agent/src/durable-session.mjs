import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { Harness, GenerationTask, LiveDoc, createRegistry, defineExtension, defineTool, defineTask, defineDoc } from '@earendil-works/pi-durable';
import { createCodemode, codemodeDefinition } from './codemode.mjs';
import { DEVICE_BROWSER_TOOL } from './builtin-mcp.mjs';
import manifest from '../../application/capabilities.json' with { type: 'json' };
import { activeConversation, replaceLatestInput } from './durable-branch.mjs';
import { createDurableReader } from './durable-view.mjs';
import { createDurableEvents } from './durable-events.mjs';
import { recoveryRequestId } from './durable-requests.mjs';
import { imageRefs } from './durable-projection.mjs';
import { ARTIFACT_ENTRY, ARTIFACT_SCAN_LIMIT, artifactTools, deliverArtifact } from '../../remote/src/artifacts.mjs';

const artifactToolNames = new Set(artifactTools.map(tool => tool.name));

const policies = new Map(manifest.capabilities.map(tool => [tool.name, tool]));
const ScriptState = defineDoc({ checkpointWhen: () => false, kind: 'agentgo.codemode', version: 1, scope: 'conversation', history: 'rewindable', fork: 'asOf', initial: () => ({ values: {} }) });

/** One durable owner for a phone conversation. UI and HTTP transports are injected by the host. */
export async function openDurableSession({ storage, models, selection, instructions, catalog, invoke, lookup, cache, replacement, artifactScope, retire = async () => {}, report = () => {} }) {
  const registry = createRegistry();
  let root, stream, closing, artifactFloor;
  const listeners = new Set();
  const state = { messages: [], tools: [] };
  let publication = Promise.resolve();
  const emit = async value => { for (const listener of listeners) await listener(value); };
  const safe = name => policies.get(name)?.readOnly === true;
  const settle = (runtime, result, taskContext) => runtime.commit(() => ({ status: 'terminal', outcome: { status: 'completed', result } }), taskContext);
  const runNested = async (task, runtime, taskContext, recovering) => {
    const operationId = 'durable-' + task.id;
    let result;
    try {
      if (recovering && !safe(task.input.name)) {
        const receipt = await lookup(operationId);
        result = receipt?.state === 'completed' ? { text: receipt.result ?? '', error: !!receipt.error } :
          { text: 'The operation outcome is unconfirmed. Query the original job or current state; do not repeat mutations.', error: true };
      } else {
        result = { text: await invoke(operationId, task.input.name, task.input.args, taskContext.abortSignal), error: false };
      }
    } catch (error) {
      if (taskContext.abortSignal?.aborted) throw error;
      result = { text: error.message || 'Tool invocation failed.', error: true };
    }
    await settle(runtime, result, taskContext);
    // The Pi outcome is durable before the host may remove its native operation receipt.
    await retire(operationId).catch(report);
  };
  const Invocation = defineTask({ name: 'agentgo.tool-invocation', version: 1, initial: () => ({ phase: 'prepare' }), phases: {
    prepare: async (task, runtime, taskContext) => {
      await runtime.commit(() => ({ status: 'running', checkpoint: { phase: 'execute' } }), taskContext);
      await runNested(task, runtime, taskContext, false);
    },
    execute: (task, runtime, taskContext) => runNested(task, runtime, taskContext, true)
  }, abort: async (task, runtime, taskContext) => {
    // Pi also cancels children when an unsafe parent is interrupted on recovery.
    // Reconcile accepted mutations before retiring the child; never execute again.
    if (task.state.checkpoint.phase === 'execute' && !safe(task.input.name)) {
      const operationId = 'durable-' + task.id;
      const receipt = await lookup(operationId);
      if (receipt?.state === 'completed') {
        await settle(runtime, { text: receipt.result ?? '', error: !!receipt.error }, taskContext);
        await retire(operationId).catch(report);
        return;
      }
    }
    await runtime.commit(() => ({ status: 'terminal', outcome: { status: 'aborted' } }), taskContext);
  } });

  const script = defineTool({ ...codemodeDefinition, replay: 'unsafe', executionMode: 'sequential',
    async execute(args, api, taskContext) {
      const calls = [];
      const code = createCodemode({ catalog: () => [...artifactTools, ...catalog().filter(tool => !artifactToolNames.has(tool.name))],
        loadStore: async () => (await api.snapshot(ScriptState, api.conversationId, taskContext))?.values ?? {},
        saveStore: values => api.commit(async tx => { (await tx.doc(ScriptState, api.conversationId)).values = values; }, taskContext),
        invoke: async (tool, input) => {
          if (artifactToolNames.has(tool.name)) return JSON.stringify(await api.commit(async tx => {
            if (!artifactScope || artifactFloor === undefined || taskContext.abortSignal?.aborted) throw Error('The turn is not available.');
            const images = [], presented = new Set();
            const page = await tx.scanEntries({ conversationId: api.conversationId, minEntryId: artifactFloor }, ARTIFACT_SCAN_LIMIT);
            for (const entry of page.items) {
              if (entry.id < artifactFloor || ['pi.user', 'agentgo.recovery'].includes(entry.kind)) break;
              if (entry.kind === ARTIFACT_ENTRY) presented.add(entry.data.detailRef);
              for (const [index, item] of (entry.model ?? []).entries()) if (item.role === 'toolResult' && !item.isError) {
                for (const image of imageRefs(item.content, entry.id, index, item.toolCallId))
                  images.push({ ...image, toolName: item.toolName, label: 'Image block ' + image.detailRef.split(':').at(-1) });
              }
            }
            if (taskContext.abortSignal?.aborted) throw Error('The turn has stopped.');
            return deliverArtifact(tool.name, input, { images, presented, scope: artifactScope }, record => tx.appendEntry(api.conversationId,
              { kind: ARTIFACT_ENTRY, data: { ...record, createdAt: new Date().toISOString() } }));
          }, taskContext));
          const id = await api.createTask(Invocation, { name: tool.name, args: input }, { ownership: { kind: 'task', taskId: api.taskId } }, taskContext);
          calls.push({ taskId: id, toolName: tool.name });
          await api.details({ calls: [...calls] }, taskContext);
          const { outcome } = (await api.waitForTask(id, taskContext)).state;
          const result = outcome.status === 'completed' ? outcome.result : { text: 'Tool interrupted; check the original task before proceeding.', error: true };
          // Committed progress survives an interrupted script without replaying JavaScript.
          const progress = tool.name === DEVICE_BROWSER_TOOL && input.action === 'screenshot' && !result.error
            ? { text: 'Captured the browser screenshot.', error: false } : result;
          api.output(JSON.stringify({ operationId: 'durable-' + id, tool: tool.name, ...progress }).slice(0, 8000) + '\n');
          if (result.error) throw Error(result.text);
          return result.text;
        } });
      const result = await code.execute(api.callId, args, taskContext.abortSignal);
      return { output: result.content, details: result.details, isError: result.isError };
    }
  });
  state.tools = [script];
  registry.install(defineExtension({ name: 'agentgo', tasks: [Invocation], tools: state.tools, sections: [
    { key: 'agentgo', render: () => instructions }
  ] }));
  const harness = await Harness.open(storage, { models, registry, onReport: report,
    settings: { toolExecution: 'sequential', retry: { enabled: false }, compaction: { reserveTokens: 4096, keepRecentTokens: 8000, backgroundTokens: 4096 } } }, context);
  try {
    root = await activeConversation(harness, { agent: { model: { provider: selection.provider, modelId: selection.modelId }, thinkingLevel: selection.thinkingLevel || 'off', tools: state.tools } });
    await root.configure({ model: { provider: selection.provider, modelId: selection.modelId }, thinkingLevel: selection.thinkingLevel || 'off', tools: state.tools }, context);
    if (replacement) root = await replaceLatestInput(harness, root, { ...replacement, agent: { model: { provider: selection.provider, modelId: selection.modelId }, thinkingLevel: selection.thinkingLevel || 'off', tools: state.tools } });
    artifactFloor = ((await root.entries({}, 1, undefined, context)).items[0]?.id ?? 0) + 1;
    const reader = createDurableReader(harness, root, storage, cache);
    state.messages = [...(await root.context(context)).messages];
    stream = await root.watch(context);
    const publish = createDurableEvents(root, stream.value, emit, context);
    const startWatching = () => stream.start(async change => {
      if (change.kind === 'failed') throw change.error;
      publication = publish(change.value);
      await publication;
    });
    startWatching();
    // A watch folds pending changes while the UI is busy. Drain a fresh view before
    // returning settlement, so stopping the watch cannot drop the final tool/result.
    const flush = async () => {
      await stream.stop();
      await publication;
      stream = await root.watch(context);
      publication = publish(stream.value);
      await publication;
      startWatching();
    };
    return { state, harness, root, reader,
      subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
      async submit(requestId, prompt, admitted = async () => {}) {
        const submitted = await root.submit({ type: 'input', requestId, content: prompt }, context);
        await reader.track(requestId);
        await admitted();
        const settled = await submitted.wait(context);
        await reader.track(requestId);
        state.messages = [...(await root.context(context)).messages];
        await flush();
        return settled;
      },
      async recover(requestId, mode, revision, admitted = async () => {}) {
        if (!['continue', 'retry'].includes(mode) || !requestId) throw Error('The recovery request is missing a valid chat position.');
        const previous = await reader.execution();
        let id;
        await root.commit(async tx => {
          const existing = await tx.submissionByRequest(root.id, recoveryRequestId(requestId));
          if (existing) {
            const entry = await tx.entry(existing.entry);
            if (entry?.kind !== 'agentgo.recovery' || entry.data.mode !== mode || entry.data.revision !== revision) throw Error('此请求标识已用于不同内容');
            id = existing.id; return;
          }
          if (await tx.submissionByRequest(root.id, requestId)) throw Error('此请求标识已用于不同内容');
          if (!['failed', 'interrupted'].includes(previous.status)) throw Error('This chat has no unfinished model request to recover.');
          const live = await tx.doc(LiveDoc, root.id);
          if (live.run) throw Error('请先结束当前任务');
          const latest = (await tx.scanEntries({ conversationId: root.id }, 1)).items[0];
          if (!latest || String(latest.id) !== revision) throw Error('The chat has changed. Refresh it and try again.');
          // A submission tracks delivery/settlement only. Its entry carries no model message.
          const entry = await tx.appendEntry(root.id, { kind: 'agentgo.recovery', data: { mode, revision } });
          const submission = await tx.createSubmission({ conversationId: root.id, requestId: recoveryRequestId(requestId), type: 'input', status: 'placed', entry: entry.id });
          id = submission.id;
          live.run = { taskId: await tx.createTask(GenerationTask, {}, { ownership: { kind: 'conversation' }, conversationId: root.id }), inputs: [id], turns: 0 };
        }, context);
        await reader.track(requestId);
        await admitted();
        const settled = await (await harness.submission(id, context)).wait(context);
        await reader.track(requestId);
        state.messages = [...(await root.context(context)).messages];
        await flush();
        return settled;
      },
      close() {
        if (closing) return closing;
        // Seal commits synchronously before aborting HTTP or waiting for a slow UI observer.
        const sealed = harness.close(context); sealed.catch(() => {});
        closing = (async () => { await stream.stop(); await publication.catch(() => {}); await sealed; })();
        return closing;
      },
      async stopWatching() { await stream.stop(); await publication; },
      stop: () => root.abort(context, { background: true })
    };
  } catch (error) { await harness.close(context).catch(() => {}); throw error; }
}
