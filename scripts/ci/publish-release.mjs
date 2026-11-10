import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { currentPlan, releaseNotes } from './release-plan.mjs';
import { fileSha256 } from './setup-harmony.mjs';

const marker = '<!-- agentgo-release-workflow -->';
export async function validateAssets(directory, plan) {
  const names = ['hap', 'sha256', 'json'].map(ext => plan.assetBase + '.' + ext);
  if (fs.readdirSync(directory).sort().join('\n') !== names.slice().sort().join('\n')) throw Error('Release payload must contain only the three expected public assets');
  for (const name of names) if (!fs.lstatSync(path.join(directory, name)).isFile()) throw Error('Release assets must be regular files');
  const manifest = JSON.parse(fs.readFileSync(path.join(directory, names[2]), 'utf8'));
  for (const [key, value] of Object.entries(plan)) if (manifest[key] !== value) throw Error('Release artifact provenance differs: ' + key);
  const digest = await fileSha256(path.join(directory, names[0]));
  if (manifest.signatureVerified !== true || manifest.file !== names[0] || manifest.sha256 !== digest ||
    manifest.bytes !== fs.statSync(path.join(directory, names[0])).size ||
    fs.readFileSync(path.join(directory, names[1]), 'utf8') !== `${digest}  ${names[0]}\n`) throw Error('Release asset checksum/size mismatch');
  return names;
}
export function githubApi(repository, token, request = fetch) {
  if (!/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(repository ?? '') || !token) throw Error('GitHub repository/token required');
  return async (method, route, data, file) => {
    const url = `https://${file ? 'uploads' : 'api'}.github.com/repos/${repository}${route}`;
    const response = await request(url, { method, redirect: 'error',
      headers: { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28',
        ...(file ? { 'Content-Type': 'application/octet-stream', 'Content-Length': String(fs.statSync(file).size) } : { 'Content-Type': 'application/json' }) },
      body: file ? fs.createReadStream(file) : data ? JSON.stringify(data) : undefined,
      ...(file ? { duplex: 'half' } : {}), signal: AbortSignal.timeout(file ? 900_000 : 60_000) });
    if (method === 'GET' && response.status === 404) return null;
    if (!response.ok) throw Error(`GitHub ${method} ${route.split('?')[0]} failed (HTTP ${response.status})`);
    return response.status === 204 ? null : response.json();
  };
}
export async function releaseByTag(api, tag) {
  const published = await api('GET', '/releases/tags/' + encodeURIComponent(tag));
  if (published) return published;
  // A failed prior attempt may have an unpublished draft, not visible through releases/tags.
  for (let page = 1; page <= 20; page++) {
    const releases = await api('GET', `/releases?per_page=100&page=${page}`);
    const found = releases.find(release => release.tag_name === tag);
    if (found) return found;
    if (releases.length < 100) return null;
  }
  throw Error('Too many releases to safely locate an existing draft');
}
async function tagRef(api, tag) { return api('GET', '/git/ref/tags/' + encodeURIComponent(tag)); }
export async function assertVersionTag(api, plan) {
  let object = (await tagRef(api, plan.tag))?.object;
  for (let depth = 0; object?.type === 'tag' && depth < 8; depth++) object = (await api('GET', '/git/tags/' + object.sha))?.object;
  if (object?.type !== 'commit' || object.sha !== plan.sha) throw Error('Version tag was deleted or moved; refusing to publish a mismatched commit');
}
export async function publishRelease({ api, plan, directory, repository, notes = '' }) {
  const names = await validateAssets(directory, plan);
  let release = await releaseByTag(api, plan.tag);
  if (release && (!release.body?.includes(marker) || (plan.preview && !release.prerelease)))
    throw Error('Refusing to overwrite a release not owned by this workflow');
  if (!plan.preview && release && !release.draft) throw Error('Version already published; use a new version tag rather than overwriting a release');
  if (!plan.preview) await assertVersionTag(api, plan);
  else if (!release && await tagRef(api, plan.tag)) throw Error('Reserved prerelease tag already exists without a workflow-owned release');
  const body = `${marker}\n<!-- agentgo-run:${plan.runId}:${plan.attempt} -->\n` +
    `## ${plan.preview ? 'AgentGo Dev · 滚动预发布' : 'AgentGo ' + plan.versionName}\n\n` +
    `- 包名：\`${plan.bundle}\`\n- 版本：\`${plan.versionName}\`（${plan.versionCode}）\n` +
    `- 构建：\`${plan.buildMode}\` / HarmonyOS arm64-v8a\n- 源码：${plan.sha}\n` +
    `- 工作流：https://github.com/${repository}/actions/runs/${plan.runId}\n\n` +
    (plan.preview ? '此预发布每次手动构建成功后更新。调试包仅供 Profile 授权设备使用，可与稳定版共存。\n\n' : '') +
    (notes ? notes + '\n\n' : '') +
    '请校验随附 SHA-256。GitHub 发布不等于 AppGallery 上架，也不绕过鸿蒙安装限制。\n';
  const metadata = { tag_name: plan.tag, target_commitish: plan.sha,
    name: plan.preview ? 'AgentGo Dev — Latest prerelease' : 'AgentGo ' + plan.versionName,
    body, prerelease: plan.preview, make_latest: plan.preview ? 'false' : 'legacy' };
  if (!release) release = await api('POST', '/releases', { ...metadata, draft: true });
  const oldAssets = [];
  for (let page = 1; ; page++) {
    const assets = await api('GET', `/releases/${release.id}/assets?per_page=100&page=${page}`);
    oldAssets.push(...assets);
    if (assets.length < 100) break;
    if (page >= 20) throw Error('Too many release assets');
  }
  const uploaded = [];
  let publicationAttempted = false;
  try {
    // Run/attempt-specific names avoid clobbering the last working HAP during upload.
    for (const name of names) {
      if (oldAssets.some(asset => asset.name === name)) throw Error('This exact build attempt already uploaded assets; rerun the workflow with a new attempt');
      uploaded.push(await api('POST', `/releases/${release.id}/assets?name=${encodeURIComponent(name)}`, undefined, path.join(directory, name)));
    }
    if (plan.preview) {
      const ref = await tagRef(api, plan.tag);
      if (ref) await api('PATCH', '/git/refs/tags/' + plan.tag, { sha: plan.sha, force: true });
      else await api('POST', '/git/refs', { ref: 'refs/tags/' + plan.tag, sha: plan.sha });
    } else await assertVersionTag(api, plan);
    publicationAttempted = true;
    await api('PATCH', '/releases/' + release.id, { ...metadata, draft: false });
  } catch (error) {
    // If publication acknowledgement was lost, retain all assets for inspection/retry.
    // Only a definite pre-publication failure permits removing this attempt's uploads.
    if (!publicationAttempted) for (const asset of uploaded) {
      try { await api('DELETE', `/releases/assets/${asset.id}`); } catch { /* Keep the previous release intact. */ }
    }
    throw error;
  }
  for (const asset of oldAssets) {
    if (!/^AgentGo-(?:dev|v\d+\.\d+\.\d+)-\d+-\d+-[a-f0-9]{8}\.(?:hap|sha256|json)$/.test(asset.name)) continue;
    try { await api('DELETE', `/releases/assets/${asset.id}`); }
    catch { console.warn('New release is published; an old CI asset could not be removed. Retry cleanup manually.'); }
  }
  return `https://github.com/${repository}/releases/tag/${plan.tag}`;
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const plan = currentPlan();
  const url = await publishRelease({ api: githubApi(process.env.GITHUB_REPOSITORY, process.env.GITHUB_TOKEN), plan,
    directory: path.resolve('release-assets'), repository: process.env.GITHUB_REPOSITORY, notes: releaseNotes(plan) });
  console.log(url);
  if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, `Published [${plan.tag}](${url}) from \`${plan.sha}\`.\n`);
}
