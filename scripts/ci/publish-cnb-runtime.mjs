import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { CNB_RUNTIME_REPOSITORY, CNB_HIGH_WATER_BYTES, CNB_LOW_WATER_BYTES, cnbRuntimeUrl } from '../runtime-distribution.mjs';

const marker = '<!-- agentgo-runtime-mirror -->';
const stableVersion = /^v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/;
export function cnbApi(repository, token, request = fetch) {
  if (repository !== CNB_RUNTIME_REPOSITORY || !token) throw Error('CNB runtime repository/token required');
  return async (method, route, data) => {
    if (!route.startsWith('/') || route.startsWith('//')) throw Error('Invalid CNB API route');
    const response = await request(`https://api.cnb.cool/${repository}/-${route}`, { method, redirect: 'error',
      headers: { Authorization: `Bearer ${token}`, Accept: 'application/json', 'Content-Type': 'application/json' },
      body: data ? JSON.stringify(data) : undefined, signal: AbortSignal.timeout(60_000) });
    if (response.status === 404 && ['GET', 'DELETE'].includes(method)) return null;
    if (!response.ok) throw Error(`CNB ${method} failed (HTTP ${response.status})`);
    const text = await response.text();
    return text ? JSON.parse(text) : null;
  };
}
function officialAddress(value) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password || url.port || url.hash ||
    !(url.hostname === 'cnb.cool' || url.hostname.endsWith('.cnb.cool') || url.hostname.endsWith('.myqcloud.com')))
    throw Error('Invalid CNB asset transfer address');
  return url;
}
export async function putCnbAsset(address, file, request = fetch) {
  const url = officialAddress(address);
  const response = await request(url, { method: 'PUT', redirect: 'error', body: fs.createReadStream(file), duplex: 'half',
    headers: { 'Content-Type': 'application/octet-stream', 'Content-Length': String(fs.statSync(file).size) }, signal: AbortSignal.timeout(900_000) });
  if (!response.ok) throw Error(`CNB asset upload failed (HTTP ${response.status})`);
  await response.body?.cancel();
}
/** A published mirror is useful only if an anonymous client can retrieve the exact bytes. */
export async function verifyCnbPublicFile(tag, file, request = fetch) {
  let address = cnbRuntimeUrl(tag, 'remote/' + file.name);
  for (let redirects = 0; redirects <= 5; redirects++) {
    officialAddress(address);
    const response = await request(address, { redirect: 'manual', headers: { 'Accept-Encoding': 'identity' }, signal: AbortSignal.timeout(900_000) });
    if (response.status >= 300 && response.status < 400) {
      const location = response.headers.get('location'); await response.body?.cancel();
      if (!location || redirects === 5) throw Error('Invalid CNB asset redirect');
      address = new URL(location, address).href; continue;
    }
    if (response.status !== 200 || !response.body) throw Error('CNB public runtime download is unavailable');
    const digest = createHash('sha256'); let size = 0;
    for await (const chunk of response.body) {
      size += chunk.length; if (size > file.size) throw Error('CNB public runtime exceeds manifest size'); digest.update(chunk);
    }
    if (size !== file.size || digest.digest('hex') !== file.sha256) throw Error('CNB public runtime checksum/size mismatch');
    return;
  }
}
function descriptorOf(result) { return { releaseTag: result.manifest.releaseTag, files: result.files }; }
export function mirrorDescriptor(release) {
  if (!release || release.draft || release.prerelease || !stableVersion.test(release.tag_name) || !release.body?.includes(marker)) return null;
  const encoded = /<!-- agentgo-runtime-backup:([A-Za-z0-9+/=]+) -->/.exec(release.body)?.[1];
  if (!encoded || encoded.length > 8192) return null;
  try {
    const descriptor = JSON.parse(Buffer.from(encoded, 'base64').toString());
    if (!/^runtime-[a-f0-9]{64}$/.test(descriptor.releaseTag) || !Array.isArray(descriptor.files) || descriptor.files.length !== 3 ||
      new Set(descriptor.files.map(file => file.name)).size !== 3 || !descriptor.files.some(file => file.name === 'manifest.json') ||
      descriptor.files.some(file => !/^(?:manifest\.json|nervlet-remote-[A-Za-z0-9._-]+\.tar\.gz)$/.test(file.name) ||
        !/^[a-f0-9]{64}$/.test(file.sha256) || !Number.isSafeInteger(file.size) || file.size <= 0 || file.size > 250 * 1024 ** 2)) return null;
    return descriptor;
  } catch { return null; }
}
function sameCnbAsset(asset, file) {
  return asset && asset.size === file.size &&
    (!/^sha-?256$/i.test(asset.hash_algo ?? '') || asset.hash_value?.toLowerCase() === file.sha256);
}
export async function publishCnbRuntime({ api, directory, tag, result, put = putCnbAsset, verify = verifyCnbPublicFile }) {
  if (!stableVersion.test(tag)) throw Error('Only numbered stable releases may use the CNB mirror');
  const route = '/releases/tags/' + encodeURIComponent(tag);
  let release = await api('GET', route);
  if (!release) release = (await listCnbReleases(api)).find(item => item.tag_name === tag);
  const descriptor = descriptorOf(result);
  const body = `${marker}\nGitHub is the permanent archive; this mirror may retire old versions.\n` +
    `<!-- agentgo-runtime-backup:${Buffer.from(JSON.stringify(descriptor)).toString('base64')} -->\n`;
  if (release && release.body !== body) throw Error('Refusing to replace a different CNB runtime version');
  if (!release) release = await api('POST', '/releases', { tag_name: tag, target_commitish: 'HEAD', name: 'AgentGo Remote · ' + tag,
    body, draft: true, prerelease: false, make_latest: 'legacy' });
  for (const file of result.files) {
    const existing = release.assets?.find(asset => asset.name === file.name);
    if (existing) { if (!sameCnbAsset(existing, file)) throw Error('CNB immutable asset differs: ' + file.name); continue; }
    if (!release.draft) throw Error('CNB published runtime is incomplete; refusing to overwrite it');
    const upload = await api('POST', `/releases/${encodeURIComponent(release.id)}/asset-upload-url`, { asset_name: file.name, size: file.size, overwrite: false, ttl: 0 });
    const confirmation = new URL(upload.verify_url, 'https://api.cnb.cool');
    const prefix = `/${CNB_RUNTIME_REPOSITORY}/-/releases/${encodeURIComponent(release.id)}/asset-upload-confirmation/`;
    if (confirmation.origin !== 'https://api.cnb.cool' || confirmation.username || confirmation.password || confirmation.hash ||
      !confirmation.pathname.startsWith(prefix)) throw Error('Invalid CNB upload confirmation address');
    await put(upload.upload_url, path.join(directory, file.name));
    await api('POST', confirmation.pathname.slice(`/${CNB_RUNTIME_REPOSITORY}/-`.length) + '?ttl=0');
  }
  if (release.draft) await api('PATCH', '/releases/' + encodeURIComponent(release.id), { draft: false, prerelease: false, make_latest: 'legacy' });
  release = await api('GET', route);
  if (!mirrorDescriptor(release) || release.assets?.length !== result.files.length) throw Error('CNB runtime publication not confirmed');
  for (const file of result.files) {
    if (!sameCnbAsset(release.assets.find(asset => asset.name === file.name), file)) throw Error('CNB runtime asset not confirmed');
    await verify(tag, file);
  }
  return release;
}
export async function listCnbReleases(api) {
  const releases = [];
  for (let page = 1; page <= 1000; page++) {
    const batch = await api('GET', `/releases?page=${page}&page_size=100`);
    if (!Array.isArray(batch)) throw Error('Cannot inspect CNB runtime capacity');
    releases.push(...batch); if (batch.length < 100) return releases;
  }
  throw Error('Too many CNB runtime releases to safely clean');
}
/** Count all release attachments, delete only owned stable mirrors with verified GitHub backups. */
export async function cleanupCnbRuntimes({ api, protectedTag, verifyBackup, reserveBytes = 0,
  highWater = CNB_HIGH_WATER_BYTES, lowWater = CNB_LOW_WATER_BYTES }) {
  if (!(lowWater > 0 && highWater > lowWater && Number.isSafeInteger(reserveBytes) && reserveBytes >= 0)) throw Error('Invalid CNB capacity policy');
  const releases = await listCnbReleases(api);
  let bytes = reserveBytes;
  for (const release of releases) for (const asset of release.assets ?? []) {
    if (!Number.isSafeInteger(asset.size) || asset.size < 0) throw Error('Unknown CNB asset size'); bytes += asset.size;
  }
  if (bytes <= highWater) return 0;
  const candidates = releases.filter(release => release.tag_name !== protectedTag && !release.is_latest && mirrorDescriptor(release))
    .filter(release => Number.isFinite(Date.parse(release.published_at ?? release.created_at)))
    .sort((a, b) => Date.parse(a.published_at ?? a.created_at) - Date.parse(b.published_at ?? b.created_at));
  let removed = 0;
  for (const release of candidates) {
    if (bytes <= lowWater) break;
    const descriptor = mirrorDescriptor(release);
    if (!descriptor || release.assets?.length !== descriptor.files.length ||
      !descriptor.files.every(file => sameCnbAsset(release.assets.find(asset => asset.name === file.name), file))) continue;
    if (!await verifyBackup(descriptor)) continue;
    // Re-read just before deletion; never delete attachments changed since the capacity snapshot.
    const current = await api('GET', '/releases/' + encodeURIComponent(release.id));
    if (!current || current.is_latest || current.tag_name === protectedTag || current.body !== release.body ||
      JSON.stringify(current.assets) !== JSON.stringify(release.assets)) continue;
    await api('DELETE', '/releases/' + encodeURIComponent(release.id));
    bytes -= descriptor.files.reduce((sum, file) => sum + file.size, 0); removed++;
  }
  if (bytes > lowWater) throw Error('CNB capacity cannot be safely reduced; inspect retained versions and other assets');
  return removed;
}
