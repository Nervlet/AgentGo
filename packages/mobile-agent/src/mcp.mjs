import { McpClient, StreamableHttpTransport } from '@earendil-works/pi-mcp';
import { createNativeFetch } from './transport.mjs';

/** MCP discovery is lazy and scoped to one run. Config and secrets stay native. */
export function createPhoneMcp(send, scope, servers = []) {
  const connections = [], definitions = [], registeredNames = new Set();
  let loading, closed = false;
  const connect = async () => {
    const statuses = await Promise.all(servers.filter(server => server.enabled).map(async server => {
      const transport = createNativeFetch(packet => send({ ...packet, kind: 'mcp.' + packet.kind, serverId: server.id, expectedRevision: server.revision }), scope,
        { timeoutMs: 65000, idNamespace: 'mcp-' + server.id + '-' });
      const client = new McpClient({ name: 'AgentGo', version: '1.0.0', requestTimeoutMs: 60000 });
      connections.push({ client, transport });
      try {
        if (closed) throw new Error('MCP is closed.');
        await client.connect(new StreamableHttpTransport({ url: server.url, fetch: transport.fetch, openGetStream: false, maxMessageBytes: 2 * 1024 * 1024, reconnect: { maxRetries: 0 } }));
        const tools = await client.listTools({ timeoutMs: 15000 });
        if (closed) throw new Error('MCP is closed.');
        if (tools.length > 200) throw new Error('MCP tool count exceeds its limit.');
        const names = new Set();
        for (const tool of tools) {
          if (typeof tool.name !== 'string' || tool.name.length > 160 || !tool.inputSchema || JSON.stringify(tool.inputSchema).length > 32000) continue;
          const name = 'mcp__' + server.id.slice(-8).replace(/-/g, '_') + '__' + tool.name.replace(/[^A-Za-z0-9_]/g, '_');
          if (name.length > 64 || registeredNames.has(name) || definitions.length >= 256) continue;
          names.add(name); registeredNames.add(name);
          definitions.push({ name, group: 'mcp', description: (server.name + ': ' + (tool.description ?? tool.name)).slice(0, 2000), parameters: tool.inputSchema,
            async call(args, signal) {
              const result = await client.callTool(tool.name, args, { signal, timeoutMs: 60000 });
              const text = JSON.stringify(result);
              if (text.length > 900000) throw new Error('MCP result is too large; narrow the query and do not repeat mutations.');
              return text;
            } });
        }
        return { id: server.id, name: server.name, connected: true, toolCount: names.size };
      } catch (error) { await client.close().catch(() => {}); transport.close(); return { id: server.id, name: server.name, connected: false, error: error.message }; }
    }));
    return { servers: statuses, toolNames: definitions.map(tool => tool.name), tools: definitions.map(({ name, description }) => ({ name, description })) };
  };
  return {
    definitions,
    discover: () => loading ??= connect(),
    receive: packet => { for (const connection of connections) connection.transport.receive(packet); },
    close() { closed = true; for (const { client, transport } of connections) { void client.close().catch(() => {}); transport.close(); } }
  };
}
