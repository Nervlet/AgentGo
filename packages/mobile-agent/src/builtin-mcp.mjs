import { McpClient, LATEST_PROTOCOL_VERSION, SUPPORTED_PROTOCOL_VERSIONS } from '@earendil-works/pi-mcp';
import manifest from '../../application/capabilities.json' with { type: 'json' };
import { toMcpToolDefinitions } from '../../application/tool-definitions.mjs';
import { validateToolArguments } from '@earendil-works/pi-ai';

const definitions = toMcpToolDefinitions(manifest);

/** The allowlist comes from the native build, not from a conversation or tool argument. */
export function modelPolicyTools(allowedModelProviders) {
  if (!allowedModelProviders) return definitions;
  const disableLogin = !allowedModelProviders.includes('openai-codex');
  return definitions.filter(tool => !disableLogin || tool.name !== 'set_model_account_hosts').map(tool => {
    if (!['configure_model_account', 'request_configuration'].includes(tool.name)) return tool;
    const inputSchema = structuredClone(tool.inputSchema);
    const fields = inputSchema.properties;
    if (fields.provider?.enum) fields.provider.enum = fields.provider.enum.filter(provider => allowedModelProviders.includes(provider));
    if (disableLogin && fields.kind?.enum) fields.kind.enum = fields.kind.enum.filter(kind => kind !== 'modelLogin');
    const description = disableLogin && tool.name === 'configure_model_account' ?
      'Create or update an available API-key model service. Specify an existing accountId or a listed provider. Reference a saved credentialId or use the native credential form; never ask for or pass API keys in chat. Carry expectedUpdatedAt for updates.' :
      tool.description;
    return { ...tool, inputSchema, description };
  });
}
export const LOCAL_SHELL_TOOL = 'local_shell';
export const DEVICE_BROWSER_TOOL = 'device_browser';
const browser = {
  name: DEVICE_BROWSER_TOOL,
  description: 'Use the dedicated ArkWeb pane in AgentGo to open, read, click, or screenshot a web page on this device. ' +
    'The pane opens on demand in the foreground chat. Take a snapshot before clicking, then inspect the page instead of repeating the click. ' +
    'Screenshots are included as images in the script result; use the artifact tools to present them. Never print image data.',
  inputSchema: { type: 'object', required: ['action'], additionalProperties: false, properties: {
    action: { type: 'string', enum: ['open', 'snapshot', 'click', 'screenshot'], description: 'The browser operation.' },
    url: { type: 'string', minLength: 1, maxLength: 2048, description: 'HTTP or HTTPS page address; open only.' },
    ref: { type: 'string', pattern: '^s\\d{1,12}-\\d{1,3}$', description: 'Clickable reference from the latest snapshot; click only.' }
  } },
  annotations: { readOnlyHint: false }
};
const shell = {
  name: LOCAL_SHELL_TOOL,
  description: 'Run a non-interactive Shell command on this HarmonyOS PC in the same local /workspace as the Files pane. ' +
    'Use relative paths. Only that workspace is mounted from the app. stdout and stderr are bounded. ' +
    'If the OS omits the exit code, verify the result rather than assuming success. ' +
    'Do not put credentials in shell commands. Use remote_exec instead when the user targets an SSH machine.',
  inputSchema: {
    type: 'object', required: ['command'], additionalProperties: false,
    properties: {
      command: { type: 'string', minLength: 1, maxLength: 8192, description: 'Shell command. It starts in the local workspace, not in the SSH project.' },
      timeoutSeconds: { type: 'integer', minimum: 1, maximum: 60, description: 'Maximum execution time in seconds (default 20).' }
    }
  },
  annotations: { readOnlyHint: false }
};

/** Production App-internal transport. The native executor owns authorization and operation receipts. */
export class BuiltinMcpTransport {
  #messages = new Set(); #errors = new Set(); #closes = new Set(); #calls = new Map();
  #state = 'idle'; #invoke; #definitions;
  constructor(invoke, { localShell = false, deviceBrowser = false, allowedModelProviders } = {}) {
    this.#invoke = invoke;
    this.#definitions = [...modelPolicyTools(allowedModelProviders), ...(localShell === true ? [shell] : []), ...(deviceBrowser === true ? [browser] : [])];
  }
  onMessage(listener) { this.#messages.add(listener); return () => this.#messages.delete(listener); }
  onError(listener) { this.#errors.add(listener); return () => this.#errors.delete(listener); }
  onClose(listener) { this.#closes.add(listener); return () => this.#closes.delete(listener); }
  async start() { if (this.#state !== 'idle') throw Error('内置 MCP 已启动或关闭'); this.#state = 'starting'; }
  async send(message) {
    if (this.#state === 'closed' || this.#state === 'idle') throw Error('内置 MCP 未连接');
    queueMicrotask(() => { void this.#handle(message).catch(error => {
      if (message.id !== undefined) this.#reply(message.id, undefined, { code: -32603, message: error.message });
      else for (const listener of this.#errors) listener(error);
    }); });
  }
  #reply(id, result, error) {
    if (this.#state === 'closed') return;
    const response = error ? { jsonrpc: '2.0', id, error } : { jsonrpc: '2.0', id, result };
    for (const listener of this.#messages) listener(response);
  }
  async #handle(message) {
    if (this.#state === 'closed') return;
    const { id, method, params = {} } = message;
    if (message.jsonrpc !== '2.0' || typeof method !== 'string') {
      if (id !== undefined) this.#reply(id, undefined, { code: -32600, message: 'Invalid request' });
      return;
    }
    if (method === 'notifications/initialized' && this.#state === 'initialized') { this.#state = 'ready'; return; }
    if (method === 'notifications/cancelled') { this.#calls.get(params.requestId)?.abort(); return; }
    if (id === undefined) return;
    if (method === 'initialize' && this.#state === 'starting') {
      this.#state = 'initialized';
      this.#reply(id, { protocolVersion: SUPPORTED_PROTOCOL_VERSIONS.includes(params.protocolVersion) ? params.protocolVersion : LATEST_PROTOCOL_VERSION,
        capabilities: { tools: {} }, serverInfo: { name: 'agentgo', version: '1.0.0' },
        instructions: 'AgentGo application capabilities. Use explicit target IDs. Query long-running tasks by their returned jobId; after reconnecting, check the original task before submitting again.' });
      return;
    }
    if (this.#state !== 'ready') { this.#reply(id, undefined, { code: -32000, message: 'MCP handshake incomplete' }); return; }
    if (method === 'ping') { this.#reply(id, {}); return; }
    if (method === 'tools/list') {
      const cursor = params.cursor ?? '0';
      if (typeof cursor !== 'string' || !/^(0|[1-9][0-9]*)$/.test(cursor) || Number(cursor) > this.#definitions.length) {
        this.#reply(id, undefined, { code: -32602, message: 'Invalid tool cursor' }); return;
      }
      const offset = Number(cursor), next = offset + 32;
      this.#reply(id, { tools: this.#definitions.slice(offset, next),
        ...(next < this.#definitions.length ? { nextCursor: String(next) } : {}) }); return;
    }
    if (method !== 'tools/call') { this.#reply(id, undefined, { code: -32601, message: 'Method not found' }); return; }
    const definition = this.#definitions.find(tool => tool.name === params.name);
    const callId = params._meta?.['agentgo/operationId'];
    if (!definition || typeof callId !== 'string' || !callId || callId.length > 200) {
      this.#reply(id, undefined, { code: -32602, message: 'Invalid App tool or operation ID' }); return;
    }
    const controller = new AbortController(); this.#calls.set(id, controller);
    try {
      const args = validateToolArguments({ ...definition, parameters: definition.inputSchema }, { name: definition.name, arguments: params.arguments ?? {} });
      const value = await this.#invoke(callId, definition.name, args, controller.signal);
      let structuredContent;
      try { structuredContent = { value: JSON.parse(value) }; } catch { /* Plain-text business result. */ }
      this.#reply(id, { content: [{ type: 'text', text: value }], ...(structuredContent ? { structuredContent } : {}), isError: false });
    } catch (error) {
      this.#reply(id, { content: [{ type: 'text', text: error.message || 'App 工具执行失败' }], isError: true });
    } finally { this.#calls.delete(id); }
  }
  async close() {
    if (this.#state === 'closed') return;
    this.#state = 'closed';
    for (const controller of this.#calls.values()) controller.abort();
    this.#calls.clear();
    for (const listener of this.#closes) listener();
    this.#messages.clear(); this.#errors.clear(); this.#closes.clear();
  }
}

export async function createBuiltinMcp(invoke, options) {
  const client = new McpClient({ name: 'AgentGo local agent', version: '1.0.0' });
  try {
    await client.connect(new BuiltinMcpTransport(invoke, options));
    const tools = await client.listTools();
    return { tools, async call(id, name, args, signal) {
      const result = await client.request('tools/call', { name, arguments: args, _meta: { 'agentgo/operationId': id } }, { signal });
      const text = result.content.filter(block => block.type === 'text').map(block => block.text).join('\n');
      if (result.isError) throw Error(text);
      return text;
    }, close: () => client.close() };
  } catch (error) { await client.close().catch(() => {}); throw error; }
}
