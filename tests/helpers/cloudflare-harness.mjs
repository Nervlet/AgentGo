import { loadEts } from './ets-loader.mjs';
export const cloudflareModels = loadEts('entry/src/main/ets/core/cloudflare/CloudflareModels.ets');
const { CloudflareService } = loadEts('entry/src/main/ets/core/cloudflare/CloudflareService.ets', { './CloudflareModels': cloudflareModels });
export function cloudflareHarness(saved = {}) {
  const disk = new Map(Object.entries(saved).map(([id, value]) => [id, structuredClone(value)]));
  const state = { corrupt: false, writeError: false, saves: 0, tests: 0 };
  const service = new CloudflareService({
    async load(id) { if (state.corrupt) throw new Error('broken file'); return structuredClone(disk.get(id) ?? new cloudflareModels.CloudflareConfig()); },
    async save(id, value) { if (state.writeError) throw new Error('disk full'); state.saves++; disk.set(id, structuredClone(value)); }
  });
  const runtime = { configure() {}, service: () => service,
    setHosts(hosts) { service.setTargets(hosts.filter(h => !h.removed).map(h => h.id)); },
    configureHost: (id, patch, revision) => service.configure(id, patch, revision),
    async test(id, revision) { state.tests++; const value = await service.get(id); if (!value.hasServiceToken || value.revision !== revision) throw new Error('invalid configuration'); return 'Tunnel 与 SSH 握手通过；尚未验证 SSH 登录'; }
  };
  return { service, runtime, disk, state };
}
