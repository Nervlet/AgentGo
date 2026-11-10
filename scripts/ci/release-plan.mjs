import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import JSON5 from 'json5';

export const PREVIEW_TAG = 'prerelease';
export function versionCode(version) {
  const match = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.exec(version);
  if (!match) throw Error('版本 tag 必须为 vMAJOR.MINOR.PATCH，例如 v1.2.3');
  const [major, minor, patch] = match.slice(1).map(Number);
  const code = major * 1_000_000 + minor * 1_000 + patch;
  if (minor > 999 || patch > 999 || !Number.isSafeInteger(code) || code < 1 || code >= 1_000_000_000)
    throw Error('版本超出编码范围：major < 1000，minor/patch <= 999，不能为 0.0.0');
  return code;
}
/** Release notes for one version from CHANGELOG.md; a version tag without them must not build. */
export function changelogSection(text, version) {
  const lines = text.split(/\r?\n/);
  const start = lines.findIndex(line => line.startsWith('## [' + version + '] - ') && /^\d{4}-\d{2}-\d{2}$/.test(line.slice(version.length + 8)));
  if (start < 0) throw Error('CHANGELOG.md 缺少 ' + version + ' 的发布说明');
  const end = lines.findIndex((line, index) => index > start && line.startsWith('## '));
  const notes = lines.slice(start + 1, end < 0 ? undefined : end).join('\n').trim();
  if (!notes) throw Error('CHANGELOG.md 中 ' + version + ' 的发布说明为空');
  return notes;
}
export function releaseNotes(plan, root = path.resolve(import.meta.dirname, '../..')) {
  return plan.preview ? '' : changelogSection(fs.readFileSync(path.join(root, 'CHANGELOG.md'), 'utf8'), plan.versionName);
}
export function releasePlan(env, app) {
  if (!/^[a-f0-9]{40}$/.test(env.GITHUB_SHA ?? '')) throw Error('Missing immutable commit SHA');
  for (const key of ['GITHUB_RUN_ID', 'GITHUB_RUN_NUMBER', 'GITHUB_RUN_ATTEMPT']) {
    if (!/^[1-9]\d*$/.test(env[key] ?? '') || !Number.isSafeInteger(Number(env[key]))) throw Error('Invalid ' + key);
  }
  let product, buildMode, tag, versionName, code;
  if (env.GITHUB_EVENT_NAME === 'workflow_dispatch' ||
    (env.GITHUB_EVENT_NAME === 'push' && env.GITHUB_DEFAULT_BRANCH && env.GITHUB_REF === 'refs/heads/' + env.GITHUB_DEFAULT_BRANCH)) {
    if (!env.GITHUB_DEFAULT_BRANCH || env.GITHUB_REF !== 'refs/heads/' + env.GITHUB_DEFAULT_BRANCH)
      throw Error('手动签名发布只允许仓库默认分支');
    versionCode(app.versionName);
    product = 'dev'; buildMode = 'debug'; tag = PREVIEW_TAG;
    versionName = `${app.versionName}-dev.${env.GITHUB_RUN_NUMBER}`;
    // Debug reinstalls already use the source versionCode. Do not jump it far ahead
    // of local builds: that would prevent returning from CI Dev to a local Dev HAP.
    code = app.versionCode;
    if (!Number.isInteger(code) || code < 1 || code > 2147483647) throw Error('Invalid source Dev versionCode');
  } else if (env.GITHUB_EVENT_NAME === 'push' && env.GITHUB_REF?.startsWith('refs/tags/v')) {
    tag = env.GITHUB_REF.slice('refs/tags/'.length);
    versionName = tag.slice(1); code = versionCode(versionName);
    product = 'default'; buildMode = 'release';
  } else throw Error('Only default-branch builds and version tag pushes may publish');
  const preview = product === 'dev';
  return { product, buildMode, tag, preview, versionName, versionCode: code,
    bundle: preview ? 'com.nervlet.agentgo.dev' : 'com.nervlet.agentgo',
    environment: preview ? 'harmony-dev' : 'harmony-release', sha: env.GITHUB_SHA,
    runId: env.GITHUB_RUN_ID, runNumber: env.GITHUB_RUN_NUMBER, attempt: env.GITHUB_RUN_ATTEMPT,
    assetBase: `AgentGo-${preview ? 'dev' : tag}-${env.GITHUB_RUN_ID}-${env.GITHUB_RUN_ATTEMPT}-${env.GITHUB_SHA.slice(0, 8)}` };
}
export function checkedOutCommit(eventSha, root) {
  if (!/^[a-f0-9]{40}$/.test(eventSha ?? '')) throw Error('Missing immutable event SHA');
  const resolve = ref => {
    const result = spawnSync('git', ['rev-parse', '--verify', ref], { cwd: root, encoding: 'utf8' });
    if (result.status !== 0 || !/^[a-f0-9]{40}$/.test(result.stdout.trim())) throw Error('Cannot resolve checked-out event commit');
    return result.stdout.trim();
  };
  // Annotated/signed tag objects must resolve to the commit actually compiled, not the tag object's SHA.
  const commit = resolve(eventSha + '^{commit}');
  if (resolve('HEAD') !== commit) throw Error('Checkout does not match the immutable event commit');
  return commit;
}
export function currentPlan(env = process.env, root = path.resolve(import.meta.dirname, '../..')) {
  return releasePlan({ ...env, GITHUB_SHA: checkedOutCommit(env.GITHUB_SHA, root) },
    JSON5.parse(fs.readFileSync(path.join(root, 'AppScope/app.json5'), 'utf8')).app);
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const plan = currentPlan();
  releaseNotes(plan);
  if (!process.env.GITHUB_OUTPUT) throw Error('GITHUB_OUTPUT required');
  for (const key of ['product', 'buildMode', 'tag', 'environment', 'sha', 'assetBase'])
    fs.appendFileSync(process.env.GITHUB_OUTPUT, `${key}=${plan[key]}\n`);
  console.log(`Release plan: ${plan.tag} / ${plan.product} / ${plan.versionName} (${plan.versionCode}) / ${plan.sha}`);
}
