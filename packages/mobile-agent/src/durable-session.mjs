import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { Harness, createRegistry, defineExtension, defineTool, defineTask, defineDoc, watchEvents } from '@earendil-works/pi-durable';
import { AssistantMessageEventStream } from '@earendil-works/pi-ai';
import { createCodemode, codemodeDefinition } from './codemode.mjs';
import manifest from '../../application/capabilities.json' with { type: 'json' };

const policies = new Map(manifest.capabilities.map(tool => [tool.name, tool]));
const ScriptState = defineDoc({ kind: 'agentgo.codemode', version: 1, scope: 'conversation', history: 'rewindable', fork: 'asOf', initial: () => ({ values: {} }) });
const ExecutionState = defineDoc({ kind: 'agentgo.execution', version: 1, scope: 'conversation', history: 'current', fork: 'copy', initial: () => ({ requestId: '', requests: [], calls: [], tools: [] }) });
const textResult = text => ({ content: [{ type: 'text', text }] });

/** One durable owner for a phone conversation. UI and HTTP transports are injected by the host. */
export async function openDurableSession({ storage, models, selection, instructions, catalog, invoke, lookup, event = () => {}, report = () => {} }) {
  const registry = createRegistry();
  let root, stream, closing;
  const listeners = new Set();
  const active = new Set(['codemode', ...catalog().filter(tool => tool.group === 'core').map(tool => tool.name)]);
  const state = { messages: [], tools: [] };
  let publication = Promise.resolve();
  const emit = async value => { for (const listener of listeners) await listener(value); };
  const safe = name => policies.get(name)?.readOnly === true;
  const consume = (kind, id, limit) => root.commit(async tx => {
    const document = await tx.doc(ExecutionState, root.id);
    if (id !== undefined && document[kind].includes(id)) return;
    if (document[kind].length >= limit) throw Error('本次执行已达上限，请继续发送消息');
    document[kind].push(id ?? document[kind].length + 1);
  }, context);
  const settle = (runtime, result, taskContext) => runtime.commit(() => ({ status: 'terminal', outcome: { status: 'completed', result } }), taskContext);
  const runNested = async (task, runtime, taskContext, recovering) => {
    const operationId = 'durable-' + task.id;
    let result;
    try {
      if (recovering && !safe(task.input.name)) {
        const receipt = await lookup(operationId);
        result = receipt?.state === 'completed' ? { text: receipt.result ?? '', error: !!receipt.error } :
          { text: '操作结果尚未确认，请查询原任务或当前状态，不要重复修改。', error: true };
      } else {
        await consume('calls', task.id, 80);
        result = { text: await invoke(operationId, task.input.name, task.input.args, taskContext.abortSignal), error: false };
      }
    } catch (error) {
      if (taskContext.abortSignal?.aborted) throw error;
      result = { text: error.message || '工具调用失败', error: true };
    }
    await settle(runtime, result, taskContext);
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
      const code = createCodemode({ catalog, checkpoint: async () => {}, receipt: async () => {}, event: () => {},
        loadStore: async () => (await api.snapshot(ScriptState, api.conversationId, taskContext))?.values ?? {},
        saveStore: values => api.commit(async tx => { (await tx.doc(ScriptState, api.conversationId)).values = values; }, taskContext),
        invoke: async (_id, tool, input) => {
          const id = await api.createTask(Invocation, { name: tool.name, args: input }, { ownership: { kind: 'task', taskId: api.taskId } }, taskContext);
          const callId = api.callId + '.task-' + id;
          calls.push({ taskId: id, toolName: tool.name });
          await api.details({ calls: [...calls] }, taskContext);
          event('tool.started', { toolCallId: callId, toolName: tool.name, input });
          const { outcome } = (await api.waitForTask(id, taskContext)).state;
          const result = outcome.status === 'completed' ? outcome.result : { text: '工具已中断，请先核对原任务', error: true };
          // Committed progress survives an interrupted script without replaying JavaScript.
          api.output(JSON.stringify({ operationId: 'durable-' + id, tool: tool.name, ...result }).slice(0, 8000) + '\n');
          event('tool.completed', { toolCallId: callId, toolName: tool.name, text: result.text, isError: result.error });
          if (result.error) throw Error(result.text);
          return result.text;
        } });
      return code.execute(api.callId, args, taskContext.abortSignal);
    }
  });
  const install = async () => {
    const tools = catalog().map(tool => defineTool({ name: tool.name, description: tool.description, parameters: tool.parameters,
      // The adapter is replay-safe: the native operation ledger gates every mutation by this stable task ID.
      replay: 'safe', executionMode: 'sequential',
      async execute(args, api, taskContext) {
        await consume('calls', api.taskId, 80);
        const result = await invoke('durable-' + api.taskId, tool.name, args, taskContext.abortSignal);
        if (tool.name === 'discover_tools') {
          const found = JSON.parse(result);
          for (const name of found.toolNames ?? []) active.add(name);
          await root.commit(async tx => { (await tx.doc(ExecutionState, root.id)).tools = [...active]; }, taskContext);
          await install();
        }
        return textResult(result);
      }
    }));
    registry.install(defineExtension({ name: 'agentgo', tasks: [Invocation], tools: [...tools, script], sections: [
      { key: 'agentgo', render: () => instructions }
    ] }));
    state.tools = [...tools, script].filter(tool => active.has(tool.name));
    if (root) await root.configure({ tools: state.tools }, context);
  };
  await install();
  // Provider invocation is the enforcement point. Upstream hooks report failures and continue by design.
  const streamSimple = (model, input, options) => {
    const output = new AssistantMessageEventStream();
    (async () => {
      try {
        await consume('requests', undefined, 20);
        for await (const value of models.streamSimple(model, input, options)) output.push(value);
        output.end();
      } catch (error) {
        const message = { role: 'assistant', content: [], api: model.api, provider: model.provider, model: model.id,
          timestamp: Date.now(), stopReason: 'error', errorMessage: error.message,
          usage: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } } };
        output.push({ type: 'error', reason: 'error', error: message }); output.end(message);
      }
    })();
    return output;
  };
  const harness = await Harness.open(storage, { models: { ...models, streamSimple, completeSimple: (...args) => streamSimple(...args).result() }, registry, onReport: report,
    settings: { toolExecution: 'sequential', retry: { enabled: false }, compaction: { reserveTokens: 4096, keepRecentTokens: 8000, backgroundTokens: 4096 } } }, context);
  try {
    root = await harness.root(context, { agent: { model: { provider: selection.provider, modelId: selection.modelId }, thinkingLevel: selection.thinkingLevel || 'off', tools: state.tools } });
    await root.configure({ model: { provider: selection.provider, modelId: selection.modelId }, thinkingLevel: selection.thinkingLevel || 'off', tools: state.tools }, context);
    state.messages = [...(await root.context(context)).messages];
    stream = await watchEvents(harness, root.id, context);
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
          if (value.type === 'tool_execution_end') {
            state.messages = [...(await root.context(context)).messages];
            const result = value.entry?.model?.find(message => message.role === 'toolResult');
            await emit({ ...value, result: result ?? textResult('工具执行已中断'), isError: !result || !!result.isError });
          }
          if (value.type === 'snapshot') {
            state.messages = [...(await root.context(context)).messages];
            await emit({ type: 'state_snapshot', value });
          }
        }
      })();
      await publication;
    });
    return { state, harness, root,
      subscribe(listener) { listeners.add(listener); return () => listeners.delete(listener); },
      async history() {
        const entries = []; let cursor;
        do { const page = await root.entries({}, 100, cursor, context); entries.push(...page.items); cursor = page.next; } while (cursor);
        return entries.reverse();
      },
      async submit(requestId, prompt, admitted = async () => {}) {
        const previous = await harness.snapshot(ExecutionState, root.id, context);
        if (previous?.requestId === requestId) for (const name of previous.tools) active.add(name);
        else await root.commit(async tx => {
          const document = await tx.doc(ExecutionState, root.id);
          Object.assign(document, { requestId, requests: [], calls: [], tools: [...active] });
        }, context);
        await install();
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
      stop: () => root.abort(context, { background: true }),
      refreshTools: install
    };
  } catch (error) { await harness.close(context).catch(() => {}); throw error; }
}
