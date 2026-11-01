import fs from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';

export const PLUGIN_IDS = ['web-access', 'browser-use'];
export const PLUGIN_ROOT = fileURLToPath(new URL('../../../plugins/', import.meta.url));
export const digest = bytes => createHash('sha256').update(bytes).digest('hex');
export const releaseDigest = entry => digest(JSON.stringify(entry));
export const releaseKey = entry => releaseDigest(entry).slice(0, 16);
export function approvedUrl(value, kind) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password || url.hash) throw Error('插件下载地址无效');
  const trusted = kind === 'chrome' ? url.hostname === 'storage.googleapis.com' && url.pathname.startsWith('/chrome-for-testing-public/') :
    kind === 'uv' && url.hostname === 'github.com' && url.pathname.startsWith('/astral-sh/uv/releases/download/');
  if (!trusted) throw Error('插件依赖下载源未获允许');
  return url.href;
}
export function validateCatalog(value) {
  if (!value || value.format !== 1 || value.adapter !== 1 || !Array.isArray(value.plugins) || value.plugins.length !== 2) throw Error('精选插件清单不兼容，需要更新 AgentGo');
  const seen = new Set();
  for (const entry of value.plugins) {
    if (!PLUGIN_IDS.includes(entry.id) || seen.has(entry.id)) throw Error('精选插件标识无效');
    seen.add(entry.id);
    const fields = ['id', 'name', 'upstream', 'upstreamVersion', 'files', ...(entry.id === 'browser-use' ? ['platforms'] : [])];
    if (Object.keys(entry).sort().join() !== fields.sort().join() || typeof entry.name !== 'string' || typeof entry.upstream !== 'string' || !/^\d+\.\d+\.\d+$/.test(entry.upstreamVersion)) throw Error('精选插件信息无效');
    const required = entry.id === 'web-access' ? ['package.json', 'package-lock.json'] : ['pyproject.toml', 'uv.lock', 'server.py'];
    if (!entry.files || Object.keys(entry.files).sort().join() !== required.sort().join()) throw Error('插件文件清单无效');
    for (const file of Object.values(entry.files)) {
      if (Object.keys(file).sort().join() !== 'sha256,size' || !/^[a-f0-9]{64}$/.test(file.sha256) || !Number.isSafeInteger(file.size) || file.size < 1 || file.size > 2 * 1024 * 1024) throw Error('插件文件校验信息无效');
    }
    if (entry.id === 'browser-use') {
      for (const platform of ['darwin-arm64', 'linux-x64', 'linux-arm64']) {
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
