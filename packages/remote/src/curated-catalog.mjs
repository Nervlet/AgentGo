import fs from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';

export const PLUGIN_IDS = ['web-access', 'browser-use'];
export const CATALOG_URL = 'https://raw.githubusercontent.com/Nervlet/AgentGo-runtime/main/plugins/catalog.json';
export const PLUGIN_ROOT = fileURLToPath(new URL('../../../plugins/', import.meta.url));
export const digest = bytes => createHash('sha256').update(bytes).digest('hex');
export function releaseDigest(entry) {
  const copy = structuredClone(entry);
  for (const file of Object.values(copy.files)) delete file.url;
  return digest(JSON.stringify(copy));
}
export const releaseKey = entry => entry.version + '-' + releaseDigest(entry).slice(0, 16);
export function versionCompare(a, b) {
  const numbers = value => { if (!/^\d+\.\d+\.\d+$/.test(value)) throw Error('插件版本无效'); return value.split('.').map(Number); };
  const x = numbers(a), y = numbers(b);
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return Math.sign(x[i] - y[i]);
  return 0;
}
export function approvedUrl(value, kind = 'release') {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password || url.hash) throw Error('插件下载地址无效');
  const trusted = kind === 'chrome' ? url.hostname === 'storage.googleapis.com' && url.pathname.startsWith('/chrome-for-testing-public/') :
    kind === 'uv' ? url.hostname === 'github.com' && url.pathname.startsWith('/astral-sh/uv/releases/download/') :
    (url.hostname === 'raw.githubusercontent.com' && url.pathname.startsWith('/Nervlet/AgentGo-runtime/')) ||
    (url.hostname === 'github.com' && url.pathname.startsWith('/Nervlet/AgentGo-runtime/releases/download/'));
  if (!trusted) throw Error('插件下载源不在精选发布仓库中');
  return url.href;
}
export function validateCatalog(value) {
  if (!value || value.format !== 1 || value.adapter !== 1 || !Array.isArray(value.plugins) || value.plugins.length !== 2) throw Error('精选插件清单不兼容，需要更新 AgentGo');
  const seen = new Set();
  for (const entry of value.plugins) {
    if (!PLUGIN_IDS.includes(entry.id) || seen.has(entry.id)) throw Error('精选插件标识无效');
    seen.add(entry.id); versionCompare(entry.version, '0.0.0'); versionCompare(entry.minRuntime, '0.0.0');
    if (entry.adapter !== 1 || typeof entry.upstreamVersion !== 'string' || typeof entry.releaseNotes !== 'string' || entry.releaseNotes.length > 2000) throw Error('精选插件信息无效');
    const required = entry.id === 'web-access' ? ['package.json', 'package-lock.json'] : ['package.json', 'pyproject.toml', 'uv.lock', 'server.py'];
    if (!entry.files || Object.keys(entry.files).sort().join() !== required.sort().join()) throw Error('插件文件清单无效');
    for (const file of Object.values(entry.files)) {
      if (!/^[a-f0-9]{64}$/.test(file.sha256) || !Number.isSafeInteger(file.size) || file.size < 1 || file.size > 2 * 1024 * 1024) throw Error('插件文件校验信息无效');
      if (file.url) approvedUrl(file.url);
    }
    if (entry.id === 'browser-use') {
      for (const platform of ['darwin-arm64', 'linux-x64']) {
        const target = entry.platforms?.[platform];
        if (!target) throw Error('浏览器插件缺少目标平台');
        for (const key of ['uv', 'chrome']) {
          if (!/^[a-f0-9]{64}$/.test(target[key]?.sha256)) throw Error('浏览器依赖校验信息无效');
          approvedUrl(target[key].url, key);
        }
        if (typeof target.chrome.executable !== 'string' || target.chrome.executable.startsWith('/') || target.chrome.executable.split('/').includes('..')) throw Error('浏览器路径无效');
      }
    }
  }
  return value;
}
export async function embeddedCatalog() { return validateCatalog(JSON.parse(await fs.readFile(PLUGIN_ROOT + '/catalog.json', 'utf8'))); }
