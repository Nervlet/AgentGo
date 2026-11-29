import { imageRefs, projectArtifact } from './durable-projection.mjs';

const textResult = text => ({ content: [{ type: 'text', text }] });

/** Translate Pi's current conversation view into the host's incremental UI protocol. */
export function createDurableEvents(root, initial, emit, context) {
  let cursor = initial.entries.at(-1)?.id ?? initial.before ?? 0;
  let generation, message;
  const tools = new Map();
  const remember = entry => {
    for (const item of entry.model ?? []) for (const call of Array.isArray(item.content) ? item.content : []) {
      if (call.type === 'toolCall') tools.set(call.id, { name: call.name, args: call.arguments });
    }
  };
  initial.entries.forEach(remember);
  for (const slot of initial.docs['pi.live']?.tools ?? []) {
    if (slot.status === 'done') tools.delete(slot.callId);
  }
  const startTool = async (id, name) => {
    const tool = tools.get(id) ?? { name };
    tools.set(id, tool);
    if (!tool.started) {
      tool.started = true;
      await emit({ type: 'tool_execution_start', toolCallId: id, toolName: tool.name, args: tool.args });
    }
    return tool;
  };
  const entry = async value => {
    remember(value);
    const artifact = projectArtifact(value, '');
    if (artifact) await emit({ type: 'artifact_presented', artifact });
    for (const [index, item] of (value.model ?? []).entries()) {
      if (item.role === 'assistant') {
        if (!message) await emit({ type: 'message_start', message: item });
        await emit({ type: 'message_end', message: item });
        message = undefined; generation = undefined;
      }
      if (item.role === 'toolResult') {
        const tool = await startTool(item.toolCallId, item.toolName);
        tool.done = true;
        await emit({ type: 'tool_execution_end', toolCallId: item.toolCallId, toolName: item.toolName,
          result: item, isError: !!item.isError, content: imageRefs(item.content, value.id, index, item.toolCallId) });
      }
    }
    cursor = value.id;
  };
  return async view => {
    // A slow subscriber can miss an entire window. Read only the missing range,
    // bounded by this revision, before consuming its newest entries.
    if (view.before > cursor) {
      let pageCursor;
      do {
        const page = await root.entries({ minEntryId: cursor + 1, maxEntryId: view.before, order: 'ascending' }, 100, pageCursor, context);
        for (const value of page.items) await entry(value);
        pageCursor = page.next;
      } while (pageCursor);
    }
    for (const value of view.entries) if (value.id > cursor) await entry(value);
    const live = view.docs['pi.live'] ?? {};
    const partial = live.generation?.message;
    if (partial) {
      const key = live.run?.taskId + ':' + live.generation.attempt;
      if (!message || generation !== key) await emit({ type: 'message_start', message: partial });
      else if (message !== partial) await emit({ type: 'message_replace', message: partial });
      generation = key; message = partial;
    } else { generation = undefined; message = undefined; }
    for (const slot of live.tools ?? []) {
      const tool = tools.get(slot.callId);
      if (tool?.done) continue;
      // Results seen on attachment are history; only active calls or new entries emit events.
      if (slot.status === 'done' && slot.entry && slot.entry <= (initial.entries.at(-1)?.id ?? initial.before ?? 0)) continue;
      const current = await startTool(slot.callId, slot.name);
      if (slot.output !== undefined && slot.output !== current.output) {
        current.output = slot.output;
        await emit({ type: 'tool_execution_update', toolCallId: slot.callId, toolName: slot.name, partialResult: textResult(slot.output) });
      }
      if (slot.status === 'done' && !current.done) {
        current.done = true;
        await emit({ type: 'tool_execution_end', toolCallId: slot.callId, toolName: slot.name,
          result: textResult('Tool execution was interrupted.'), isError: true });
      }
    }
    const active = new Set((live.tools ?? []).map(slot => slot.callId));
    for (const [id, tool] of tools) if (tool.done && !active.has(id)) tools.delete(id);
  };
}
