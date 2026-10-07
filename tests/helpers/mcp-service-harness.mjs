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
  return { service, validateMcpUrl, events };
}
