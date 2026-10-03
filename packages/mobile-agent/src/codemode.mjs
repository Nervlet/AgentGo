import { CodemodeSandbox } from '@earendil-works/pi-codemode';
import { renderDeclarations } from '@earendil-works/pi-codemode/declarations';
import { validateToolArguments } from '@earendil-works/pi-ai';

export const codemodeDefinition = {
  name: 'codemode', label: '组合工具',
  description: '在隔离的 QuickJS 沙箱中运行 JavaScript，组合 App 和 MCP 工具。先 await tool_search({query:"关键词"}) 查看完整参数声明；ALL_TOOLS 仅包含名称和说明。用 await tools.name({...}) 调用，text(value) 输出结果。独立查询可用 Promise.allSettled；修改操作按依赖顺序 await。沙箱无网络、文件、process 或 require。必须等待每个工具；未等待的操作结果不确定。store/load 保存在当前全局会话，重启后可继续读取。最长 60 秒、每段最多 24 次工具调用。远程长任务返回 jobId 后另行查询，禁止重复下发。',
  parameters: { type: 'object', properties: { code: { type: 'string', minLength: 1, maxLength: 24000 } }, required: ['code'], additionalProperties: false }
};

/** The same catalog and native executor back direct calls and sandbox calls. */
export function createCodemode({ catalog, invoke, checkpoint, receipt, event, loadStore, saveStore, sandboxFactory = options => new CodemodeSandbox(options) }) {
  let store = {};
  return { ...codemodeDefinition, executionMode: 'sequential', async execute(id, { code }, signal) {
    await checkpoint();
    await receipt('tool.begin', id);
    if (loadStore) store = await loadStore();
    let count = 0;
    const definitions = catalog();
    const loaded = new Set();
    const pending = new Set();
    const tools = definitions.map(tool => ({ name: tool.name, description: tool.description, inputSchema: tool.parameters,
      async execute(args, context) {
        if (context.signal.aborted || signal?.aborted) throw new Error('已停止');
        if (!loaded.has(tool.name)) throw new Error('请先 tool_search 查看此工具的完整参数');
        if (++count > 24) throw new Error('脚本工具调用已达上限，请分段执行');
        const validated = validateToolArguments(tool, { name: tool.name, arguments: args });
        const childId = id + '.call-' + count;
        event('tool.started', { toolCallId: childId, toolName: tool.name, input: validated });
        const call = invoke(childId, tool, validated, context.signal);
        pending.add(call);
        try {
          const result = await call;
          event('tool.completed', { toolCallId: childId, toolName: tool.name, text: result, isError: false });
          try { return JSON.parse(result); } catch { return result; }
        } catch (error) {
          event('tool.completed', { toolCallId: childId, toolName: tool.name, text: error.message, isError: true });
          throw error;
        } finally { pending.delete(call); }
      }
    }));
    const sandbox = sandboxFactory({ tools, timeoutMs: 60000, memoryLimitBytes: 32 * 1024 * 1024,
      globals: [{ name: 'tool_search', async execute(args) {
        if (!args || typeof args.query !== 'string' || args.query.length > 200) throw new Error('tool_search 需要 query 字符串');
        const terms = args.query.toLowerCase().trim().split(/\s+/).filter(Boolean);
        const matches = definitions.filter(tool => terms.every(term => (tool.name + ' ' + tool.description + ' ' + (tool.group ?? '')).toLowerCase().includes(term))).slice(0, 12);
        for (const tool of matches) loaded.add(tool.name);
        return renderDeclarations(matches.map(tool => ({ name: tool.name, description: tool.description, inputSchema: tool.parameters })));
      } }]
    });
    let result;
    try {
      const execution = await sandbox.execute(code, { signal, store });
      // Finishing a script does not cancel already accepted native mutations. Their
      // durable receipts remain the source of truth; never retry the whole script.
      const unfinished = pending.size;
      if (execution.ok && !unfinished) {
        const next = { ...store, ...execution.storeWrites.set };
        for (const key of execution.storeWrites.delete) delete next[key];
        if (JSON.stringify(next).length <= 128000) {
          if (saveStore) await saveStore(next);
          store = next;
        }
      }
      const text = JSON.stringify({ ok: execution.ok && !unfinished, output: execution.output,
        value: execution.ok ? execution.value : undefined, calls: execution.calls,
        error: unfinished ? '有工具尚未返回。先查询当前状态，不要重复执行脚本。' : execution.ok ? undefined : execution.error.message });
      result = { content: [{ type: 'text', text: text.length <= 128000 ? text : '脚本输出超过 128 KB。请查询已执行工具的结果，并缩小输出范围；不要重复修改。' }],
        details: {}, isError: !execution.ok || unfinished > 0 };
    } catch (error) {
      result = { content: [{ type: 'text', text: error.message || '脚本执行失败，请先查询操作结果' }], details: {}, isError: true };
    } finally { await sandbox.close(); }
    await receipt('tool.end', id, result.content[0].text, result.isError);
    return result;
  } };
}
