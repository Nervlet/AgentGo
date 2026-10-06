import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { pathToFileURL, fileURLToPath } from 'node:url';

/** Load Pi's standard parser from the exact pinned SDK. Only user-owned machine
 * config is trusted; opening a project must not execute its stdio MCP commands. */
export async function mcpExtensionFactories(config, sdk) {
  const sdkDirectory = path.dirname(fileURLToPath(import.meta.resolve('@earendil-works/pi-coding-agent')));
  const { loadMcpConfig } = await import(pathToFileURL(path.join(sdkDirectory, 'extensions/mcp/config.js')).href);
  const agentDir = path.join(config.resourceHome ?? os.homedir(), '.pi', 'agent');
  const { McpOAuthCredentialStore } = await import(pathToFileURL(path.join(sdkDirectory, 'extensions/mcp/oauth.js')).href);
  const { FileAuthStorageBackend } = await import(pathToFileURL(path.join(sdkDirectory, 'core/auth-storage.js')).href);
  const file = path.join(agentDir, 'mcp.json');
  if (fs.existsSync(file) && fs.statSync(file).size > 256 * 1024) throw new Error('MCP configuration exceeds 256 KB');
  return [
    { name: 'agentgo-codemode', factory: sdk.createCodemodeExtension({ models: false }) },
    { name: 'agentgo-tool-search', factory: sdk.createToolSearchExtension() },
    { name: 'agentgo-mcp', factory: sdk.createMcpExtension({
      credentials: new McpOAuthCredentialStore(new FileAuthStorageBackend(path.join(agentDir, 'mcp-auth.json')), agentDir),
      logPath: path.join(agentDir, 'mcp.log'),
      loadConfig: () => {
        const loaded = loadMcpConfig({ agentDir, cwd: config.cwd, projectTrusted: false });
        if (loaded.errors.length) throw new Error('MCP configuration is invalid; check the machine mcp.json');
        // Managed services live in the daemon, so disposing a Pi run does not erase
        // its browser tabs. Never write or replace the user's machine mcp.json.
        if (process.env.AGENTGO_CURATED_MCP) {
          const managed = JSON.parse(process.env.AGENTGO_CURATED_MCP);
          for (const { id, directoryKey } of managed.plugins) loaded.servers.push({ name: 'agentgo_' + id.replaceAll('-', '_'), source: 'AgentGo curated plugins', scope: 'extension',
            config: { type: 'http', url: managed.baseUrl + '/' + id + '/' + encodeURIComponent(config.sessionId) + '?version=' + encodeURIComponent(directoryKey),
              headers: { Authorization: 'Bearer ' + managed.token }, exposure: 'codemode', timeout: 90,
              description: id === 'web-access' ? 'Search the web and read extracted page content.' : 'Control a headless browser; profile and tabs belong to this conversation.' } });
        }
        return loaded;
      },
      // An SSH worker cannot complete an interactive browser login from the phone.
      openUrl: () => { throw new Error('Authenticate this MCP server on the remote machine first, or configure its Authorization header.'); },
      startupWaitMs: 10000
    }) }
  ];
}
