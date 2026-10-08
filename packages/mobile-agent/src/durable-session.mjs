import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { Harness, createRegistry, defineExtension, defineTool, defineTask, defineDoc, watchEvents } from '@earendil-works/pi-durable';
import { createCodemode, codemodeDefinition } from './codemode.mjs';
import manifest from '../../application/capabilities.json' with { type: 'json' };
import { activeConversation, replaceLatestInput } from './durable-branch.mjs';
import { createDurableReader } from './durable-view.mjs';
import { imageRefs } from './durable-projection.mjs';

const policies = new Map(manifest.capabilities.map(tool => [tool.name, tool]));
const ScriptState = defineDoc({ kind: 'agentgo.codemode', version: 1, scope: 'conversation', history: 'rewindable', fork: 'asOf', initial: () => ({ values: {} }) });
const textResult = text => ({ content: [{ type: 'text', text }] });

/** One durable owner for a phone conversation. UI and HTTP transports are injected by the host. */
export async function openDurableSession({ storage, models, selection, instructions, catalog, invoke, lookup, cache, replacement, retire = async () => {}, report = () => {} }) {
  const registry = createRegistry();
  let root, stream, closing;
  const listeners = new Set();
  let toolOutputs = new Map();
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
  }, abort: (_task, runtime, taskContext) => runtime.commit(() => ({ status: 'terminal', outcome: { status: 'aborted' } }), taskContext) });

  const script = defineTool({ ...codemodeDefinition, replay: 'unsafe', executionMode: 'sequential',
    async execute(args, api, taskContext) {
      const calls = [];
      const code = createCodemode({ catalog,
        loadStore: async () => (await api.snapshot(ScriptState, api.conversationId, taskContext))?.values ?? {},
        saveStore: values => api.commit(async tx => { (await tx.doc(ScriptState, api.conversationId)).values = values; }, taskContext),
        invoke: async (tool, input) => {
          const id = await api.createTask(Invocation, { name: tool.name, args: input }, { ownership: { kind: 'task', taskId: api.taskId } }, taskContext);
          calls.push({ taskId: id, toolName: tool.name });
          await api.details({ calls: [...calls] }, taskContext);
          const { outcome } = (await api.waitForTask(id, taskContext)).state;
          const result = outcome.status === 'completed' ? outcome.result : { text: 'Tool interrupted; check the original task before proceeding.', error: true };
          // Committed progress survives an interrupted script without replaying JavaScript.
          api.output(JSON.stringify({ operationId: 'durable-' + id, tool: tool.name, ...result }).slice(0, 8000) + '\n');
          if (result.error) throw Error(result.text);
          return result.text;
        } });
      return code.execute(api.callId, args, taskContext.abortSignal);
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
    const reader = createDurableReader(harness, root, storage, cache);
    state.messages = [...(await root.context(context)).messages];
    stream = await watchEvents(harness, root.id, context);
    toolOutputs = new Map(stream.snapshot.tools.map(tool => [tool.callId, tool.output ?? '']));
    stream.start(async events => {
      publication = (async () => {
        for (const value of events) {
          if (value.type === 'message_start') await emit({ type: 'message_start', message: value.message });
          if (value.type === 'message_update') for (const change of value.changes) {
            if (change.type === 'text_delta' || change.type === 'thinking_delta') await emit({ type: 'message_update', assistantMessageEvent: change });
            else if (change.type === 'message') await emit({ type: 'message_replace', message: change.message });
          }
          if (value.type === 'message_end') {
            state.messages = [...(await root.context(context)).messages];
            for (const message of value.entry.model ?? []) await emit({ type: 'message_end', message });
          }
          if (value.type === 'tool_execution_start') await emit(value);
          if (value.type === 'tool_execution_update' && value.output) {
            const update = value.output;
            const output = 'set' in update ? update.set : (toolOutputs.get(value.toolCallId) ?? '').slice(update.trimStart ?? 0) + (update.append ?? '');
            toolOutputs.set(value.toolCallId, output);
            await emit({ ...value, partialResult: textResult(output) });
          }
          if (value.type === 'tool_execution_end') {
            toolOutputs.delete(value.toolCallId);
            state.messages = [...(await root.context(context)).messages];
            const result = value.entry?.model?.find(message => message.role === 'toolResult');
            const index=value.entry?.model?.indexOf(result);
            await emit({ ...value, result: result ?? textResult('Tool execution was interrupted.'), isError: !result || !!result.isError,
              content:imageRefs(result?.content,value.entry?.id,index,result?.toolCallId) });
          }
          if (value.type === 'snapshot') {
            toolOutputs = new Map(value.tools.map(tool => [tool.callId, tool.output ?? '']));
            state.messages = [...(await root.context(context)).messages];
            await emit({ type: 'state_snapshot', value });
          }
        }
      })();
      await publication;
    });
    return { state, harness, root, reader,
      subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
      async submit(requestId, prompt, admitted = async () => {}) {
        const submitted = await root.submit({ type: 'input', requestId, content: prompt }, context);
        await admitted();
        const settled = await submitted.wait(context);
        state.messages = [...(await root.context(context)).messages];
        await publication;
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
