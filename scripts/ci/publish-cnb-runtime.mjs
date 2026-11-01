import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { CNB_RUNTIME_REPOSITORY, cnbRuntimeUrl, PREVIEW_RUNTIME_TAG, STABLE_RUNTIME_TAG } from '../runtime-distribution.mjs';

import { publicationFiles } from './runtime-assets.mjs';
import { TARGETS } from '../prepare-agent-runtime.mjs';

const marker = '<!-- agentgo-runtime-mirror -->';
const stableVersion = STABLE_RUNTIME_TAG;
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
function descriptorOf(result, preview) {
  return { releaseTag: result.manifest.releaseTag,
    files: publicationFiles(result.files, preview).map(({ name, sha256, size }) => ({ name, sha256, size })) };
}
function publicationBody(result, preview, commit) {
  if (preview && !/^[a-f0-9]{40}$/.test(commit ?? '')) throw Error('Preview mirror requires a commit identity');
  return `${marker}\n` + (preview ? `Rolling preview runtime. App source/base commit: ${commit}\n` :
    'Numbered stable runtime releases and their attachments are retained permanently.\n') +
    `<!-- agentgo-runtime-backup:${Buffer.from(JSON.stringify(descriptorOf(result, preview))).toString('base64')} -->\n`;
}
export function mirrorDescriptor(release) {
  const preview = release?.tag_name === PREVIEW_RUNTIME_TAG;
  if (!release || release.draft || release.prerelease !== preview || (!preview && !stableVersion.test(release.tag_name)) || !release.body?.includes(marker)) return null;
  const encoded = /<!-- agentgo-runtime-backup:([A-Za-z0-9+/=]+) -->/.exec(release.body)?.[1];
  if (!encoded || encoded.length > 8192) return null;
  try {
    const descriptor = JSON.parse(Buffer.from(encoded, 'base64').toString());
    const manifestName = preview ? /^manifest-[a-f0-9]{64}\.json$/ : /^manifest\.json$/;
    const fileCount = Object.keys(TARGETS).length + 1;
    if (!/^runtime-[a-f0-9]{64}$/.test(descriptor.releaseTag) || !Array.isArray(descriptor.files) || descriptor.files.length !== fileCount ||
      new Set(descriptor.files.map(file => file.name)).size !== fileCount || descriptor.files.filter(file => manifestName.test(file.name)).length !== 1 ||
      descriptor.files.some(file => (!manifestName.test(file.name) && !/^nervlet-remote-[A-Za-z0-9._-]+\.tar\.gz$/.test(file.name)) ||
        !/^[a-f0-9]{64}$/.test(file.sha256) || !Number.isSafeInteger(file.size) || file.size <= 0 || file.size > 250 * 1024 ** 2)) return null;
    return descriptor;
  } catch { return null; }
}
function sameCnbAsset(asset, file) {
  return asset && asset.size === file.size &&
    (!/^sha-?256$/i.test(asset.hash_algo ?? '') || asset.hash_value?.toLowerCase() === file.sha256);
}
export async function publishCnbRuntime({ api, directory, tag, result, commit, put = putCnbAsset, verify = verifyCnbPublicFile }) {
  const preview = tag === PREVIEW_RUNTIME_TAG;
  if (!preview && !stableVersion.test(tag)) throw Error('Invalid CNB runtime tag');
  const files = publicationFiles(result.files, preview);
  const route = '/releases/tags/' + encodeURIComponent(tag);
  let release = await api('GET', route);
  if (!release) release = (await listCnbReleases(api)).find(item => item.tag_name === tag);
  const body = publicationBody(result, preview, commit);
  if (release && (!release.body?.includes(marker) || release.prerelease !== preview)) throw Error('CNB runtime release is not owned by this workflow');
  if (release && !preview && release.body !== body) throw Error('Refusing to replace a different CNB runtime version');
  if (!release) release = await api('POST', '/releases', { tag_name: tag, target_commitish: 'HEAD', name: 'AgentGo Remote · ' + tag,
    body, draft: true, prerelease: preview, make_latest: 'false' });
  for (const file of files) {
    const existing = release.assets?.find(asset => asset.name === file.name);
    if (existing) { if (!sameCnbAsset(existing, file)) throw Error('CNB immutable asset differs: ' + file.name); continue; }
    if (!preview && !release.draft) throw Error('CNB published runtime is incomplete; refusing to overwrite it');
    const upload = await api('POST', `/releases/${encodeURIComponent(release.id)}/asset-upload-url`, { asset_name: file.name, size: file.size, overwrite: false, ttl: 0 });
    const confirmation = new URL(upload.verify_url, 'https://api.cnb.cool');
    const prefix = `/${CNB_RUNTIME_REPOSITORY}/-/releases/${encodeURIComponent(release.id)}/asset-upload-confirmation/`;
    if (confirmation.origin !== 'https://api.cnb.cool' || confirmation.username || confirmation.password || confirmation.hash ||
      !confirmation.pathname.startsWith(prefix)) throw Error('Invalid CNB upload confirmation address');
    await put(upload.upload_url, path.join(directory, file.sourceName));
    await api('POST', confirmation.pathname.slice(`/${CNB_RUNTIME_REPOSITORY}/-`.length) + '?ttl=0');
  }
  // Keep old preview files until the HAP is published. No deletion or same-name overwrite here.
  if (release.draft || preview) await api('PATCH', '/releases/' + encodeURIComponent(release.id), { body, draft: false, prerelease: preview, make_latest: 'false' });
  release = await api('GET', route);
  if (!mirrorDescriptor(release) || release.body !== body || (!preview && release.assets?.length !== files.length)) throw Error('CNB runtime publication not confirmed');
  for (const file of files) {
    if (!sameCnbAsset(release.assets.find(asset => asset.name === file.name), file)) throw Error('CNB runtime asset not confirmed');
    await verify(tag, file);
  }
  return release;
}
/** Called only after both mirrors and the matching HAP have been published. */
export async function pruneCnbPreviewRuntime({ api, result, commit }) {
  const body = publicationBody(result, true, commit), files = publicationFiles(result.files, true);
  const route = '/releases/tags/' + PREVIEW_RUNTIME_TAG;
  const release = await api('GET', route);
  if (!mirrorDescriptor(release) || release.tag_name !== PREVIEW_RUNTIME_TAG || release.body !== body)
    throw Error('CNB preview runtime changed; refusing to remove assets');
  for (const file of files) if (!sameCnbAsset(release.assets?.find(asset => asset.name === file.name), file))
    throw Error('CNB preview runtime asset not confirmed');
  const retired = release.assets.filter(asset => !files.some(file => file.name === asset.name));
  if (retired.some(asset => !/^(?:manifest-[a-f0-9]{64}\.json|nervlet-remote-[A-Za-z0-9._-]+-[a-f0-9]{12}\.tar\.gz)$/.test(asset.name)))
    throw Error('Unexpected asset in CNB rolling runtime release');
  for (const asset of retired) {
    const current = await api('GET', route);
    if (current?.body !== body || current.id !== release.id) throw Error('CNB preview runtime changed during cleanup');
    await api('DELETE', `/releases/${encodeURIComponent(release.id)}/assets/${encodeURIComponent(asset.id)}`);
  }
  return retired.length;
}
export async function listCnbReleases(api) {
  const releases = [];
  for (let page = 1; page <= 1000; page++) {
    const batch = await api('GET', `/releases?page=${page}&page_size=100`);
    if (!Array.isArray(batch)) throw Error('Cannot list CNB runtime releases');
    releases.push(...batch); if (batch.length < 100) return releases;
  }
  throw Error('Too many CNB runtime releases to inspect');
}
