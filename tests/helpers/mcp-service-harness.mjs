import { randomUUID } from 'node:crypto';
import { loadEts } from './ets-loader.mjs';
export function mcpServiceHarness() {
  let disk = ''; const events = [];
  const { McpService, validateMcpUrl } = loadEts('entry/src/main/ets/core/mcp/McpService.ets', {
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID }, url: { URL } },
    '../credentials/HuksCredentialCipher': { HuksCredentialCipher: class { async open(record) { return Buffer.from(record.ciphertext, 'base64').toString(); } async seal(_id, text) { return { ciphertext: Buffer.from(text).toString('base64'), nonce: 'fixture' }; } } },
    '../credentials/DeviceCredentialStorage': { DeviceCredentialStorage: class {} },
    '../storage/SettingsFile': { readSettingsFile: () => disk, writeSettingsFile: (_path, value) => { disk = value; } }
  });
  McpService.configure({ filesDir: '/app' }); const service = McpService.manager(); service.subscribe(() => events.push('changed'));
  const vault = { unlocked: true, isUnlocked() { return this.unlocked; } };
  const requests = [], hosts = [{ id: 'ssh-1', name: 'Server', hostname: 'remote.test', port: 22, username: 'user', authentication: 'password' }];
  let remoteRequest = async () => { throw Error('远程未连接'); };
  const { DeviceMcpRuntime } = loadEts('entry/src/main/ets/core/mcp/DeviceMcpRuntime.ets', {
    './McpService': { McpService: { manager: () => service } },
    '../credentials/CredentialRuntime': { CredentialRuntime: { vault: () => vault } },
    '../network/NetworkProxyRemote': { NetworkProxyRemote: class {
      async request(host, method, params) { requests.push({ host, method, params }); return remoteRequest(host, method, params); }
      dispose() {}
    } }
  });
  DeviceMcpRuntime.configure({}); DeviceMcpRuntime.setHosts(hosts);
  return { service, validateMcpUrl, events, vault, device: DeviceMcpRuntime, hosts, requests,
    setRemoteRequest: handler => { remoteRequest = handler; } };
}
