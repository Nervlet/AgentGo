import { CodemodeSandbox } from '@earendil-works/pi-codemode';
import { renderDeclarations } from '@earendil-works/pi-codemode/declarations';
import { validateToolArguments } from '@earendil-works/pi-ai';

export const codemodeDefinition = {
  name: 'codemode', label: '组合工具',
  description: 'The only entry point for App and MCP tools. Execute JavaScript in an isolated QuickJS sandbox. In every script, first await tool_search({query:"keywords"}) to inspect complete parameter declarations; ALL_TOOLS contains names and descriptions only. Invoke await tools.name({...}) and print results with text(value). Search App tools directly in the sandbox. For external MCP servers, first search for and call tools.discover_tools({group:"mcp"}); search and invoke discovered tools in the next script. Use Promise.allSettled for independent queries and await mutations in dependency order. The sandbox has no network, filesystem, process, or require. Await every tool; unawaited operations have uncertain outcomes. store/load persist in the current global session across restarts. Each script is limited to 60 seconds and 24 tool calls. Query long-running remote jobIds with wait_jobs/read_job rather than submitting them again.',
  parameters: { type: 'object', properties: { code: { type: 'string', minLength: 1, maxLength: 24000 } }, required: ['code'], additionalProperties: false }
};

/** App and MCP capabilities are discovered and invoked only inside the sandbox. */
export function createCodemode({ catalog, invoke, loadStore, saveStore, sandboxFactory = options => new CodemodeSandbox(options) }) {
  return { ...codemodeDefinition, executionMode: 'sequential', async execute(_id, { code }, signal) {
    const store = await loadStore();
    let count = 0;
    const images = [];
    function captureImages(value) {
      if (!value || typeof value !== 'object') return value;
      if (typeof value.resultJson === 'string') {
        value = { ...value, result: captureImages(JSON.parse(value.resultJson)), resultJson: undefined };
      }
      if (!Array.isArray(value.content)) return value;
      return { ...value, content: value.content.map(block => {
        if (block.type !== 'image') return block;
        if (!['image/png', 'image/jpeg', 'image/webp'].includes(block.mimeType) || typeof block.data !== 'string' ||
            block.data.length > 900000 || images.length >= 3 || !/^[A-Za-z0-9+/]*={0,2}$/.test(block.data)) return { type: 'text', text: 'Image exceeds the limit; reduce the screenshot area.' };
        images.push({ type: 'image', mimeType: block.mimeType, data: block.data });
        return { type: 'image', mimeType: block.mimeType, imageIndex: images.length - 1 };
      }) };
    }
    const definitions = catalog();
    const loaded = new Set();
    const pending = new Set();
    const tools = definitions.map(tool => ({ name: tool.name, description: tool.description, inputSchema: tool.parameters,
      async execute(args, context) {
        if (context.signal.aborted || signal?.aborted) throw new Error('Stopped.');
        if (!loaded.has(tool.name)) throw new Error('Use tool_search to inspect this tool\'s complete parameters first.');
        if (++count > 24) throw new Error('Tool call limit reached; continue in another script.');
        const validated = validateToolArguments(tool, { name: tool.name, arguments: args });
        const call = invoke(tool, validated, context.signal);
        pending.add(call);
        try {
          const result = await call;
          let value;
          try { value = JSON.parse(result); } catch { return result; }
          return captureImages(value);
        } finally { pending.delete(call); }
      }
    }));
    const sandbox = sandboxFactory({ tools, timeoutMs: 60000, memoryLimitBytes: 32 * 1024 * 1024,
      globals: [{ name: 'tool_search', async execute(args) {
        if (!args || typeof args.query !== 'string' || args.query.length > 200) throw new Error('tool_search requires a query string of at most 200 characters.');
        const terms = args.query.toLowerCase().trim().split(/\s+/).filter(Boolean);
        const matches = definitions.filter(tool => terms.every(term => (tool.name + ' ' + tool.description + ' ' + (tool.group ?? '')).toLowerCase().includes(term))).slice(0, 12);
        for (const tool of matches) loaded.add(tool.name);
        return renderDeclarations({ tools: matches.map(tool => ({ name: tool.name, description: tool.description, inputSchema: tool.parameters })) });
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
          await saveStore(next);
        }
      }
      const text = JSON.stringify({ ok: execution.ok && !unfinished, output: execution.output,
        value: execution.ok ? execution.value : undefined, calls: execution.calls,
        error: unfinished ? 'Some tools have not returned. Query their current state before proceeding; do not rerun the script.' : execution.ok ? undefined : execution.error.message });
      result = { content: [{ type: 'text', text: text.length <= 128000 ? text : 'Script output exceeds 128 KB. Query the executed tools\' results and reduce output; do not repeat mutations.' }, ...images],
        details: {}, isError: !execution.ok || unfinished > 0 };
    } catch (error) {
      result = { content: [{ type: 'text', text: error.message || 'Script execution failed; query operation results before proceeding.' }], details: {}, isError: true };
    } finally { await sandbox.close(); }
    return result;
  } };
}
