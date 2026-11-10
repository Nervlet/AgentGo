import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { createHash } from 'node:crypto';
import { createRequire } from 'node:module';
import { spawnSync } from 'node:child_process';
import { releasePlan, versionCode, checkedOutCommit, changelogSection, releaseNotes } from '../../scripts/ci/release-plan.mjs';
import { validateSdkSource, splitSourceUrl, mergeArchiveParts, fileSha256 } from '../../scripts/ci/setup-harmony.mjs';
import { validateSigningBundle, packSigning, stageSigning, validateProvision } from '../../scripts/ci/signing.mjs';
import { validateManifest, collectArtifact } from '../../scripts/ci/artifact.mjs';
import { loadPasswordDecoder } from '../../scripts/ci/sdk-passwords.mjs';
import { validateAssets, publishRelease, githubApi } from '../../scripts/ci/publish-release.mjs';
const require = createRequire(new URL('../../scripts/ci/package.json', import.meta.url));
const YAML = require('yaml');
const workflow = YAML.parse(fs.readFileSync(new URL('../../.github/workflows/harmony-release.yml', import.meta.url), 'utf8'));
const sha = 'a'.repeat(40);
const env = { GITHUB_EVENT_NAME: 'workflow_dispatch', GITHUB_REF: 'refs/heads/main', GITHUB_DEFAULT_BRANCH: 'main',
  GITHUB_SHA: sha, GITHUB_RUN_ID: '123', GITHUB_RUN_NUMBER: '9', GITHUB_RUN_ATTEMPT: '1' };
const plan = changes => releasePlan({ ...env, ...changes }, { versionName: '1.2.3', versionCode: 1002003 });
const tagged = () => plan({ GITHUB_EVENT_NAME: 'push', GITHUB_REF: 'refs/tags/v1.2.3' });
function temporary(t) { const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-ci-test-')); t.after(() => fs.rmSync(dir, { recursive: true, force: true })); return dir; }

test('default-branch pushes and manual builds roll Dev; exact stable version tags publish permanent versions', () => {
  assert.equal(plan().product, 'dev'); assert.equal(plan().tag, 'prerelease'); assert.equal(plan().versionName, '1.2.3-dev.9');
  assert.equal(plan().versionCode, 1002003); assert.equal(plan().buildMode, 'debug');
  assert.throws(() => releasePlan(env, { versionName: '1.2.3', versionCode: -1 }));
  assert.equal(plan({ GITHUB_RUN_NUMBER: '10' }).versionCode, plan().versionCode);
  assert.equal(tagged().product, 'default'); assert.equal(tagged().versionCode, 1002003); assert.equal(tagged().buildMode, 'release');
  assert.equal(tagged().environment, 'harmony-release'); assert.equal(plan().environment, 'harmony-dev');
  assert.equal(plan({ GITHUB_EVENT_NAME: 'push' }).tag, 'prerelease');
  for (const changes of [{ GITHUB_EVENT_NAME: 'push', GITHUB_REF: 'refs/heads/feature' }, { GITHUB_EVENT_NAME: 'pull_request' }, { GITHUB_REF: 'refs/heads/feature' },
    { GITHUB_SHA: 'untrusted-ref' }, { GITHUB_RUN_NUMBER: '1\nINJECT=x' }, { GITHUB_RUN_ATTEMPT: '0' },
    { GITHUB_EVENT_NAME: 'push', GITHUB_REF: 'refs/tags/prerelease' }]) assert.throws(() => plan(changes));
  for (const version of ['0.0.0', '01.2.3', '1.2', '1.2.3-rc.1', '1.2.3+build', '1.2.3\n', '1.1000.0', '1000.0.0', '1.2/3'])
    assert.throws(() => versionCode(version));
  assert.ok(versionCode('1.2.4') > versionCode('1.2.3')); assert.ok(versionCode('2.0.0') > versionCode('1.999.999'));
});

test('event identity peels annotated tags and rejects a checkout that no longer matches the event', t => {
  const cwd = temporary(t);
  const git = (...args) => {
    const result = spawnSync('git', ['-c', 'core.hooksPath=/dev/null', '-c', 'commit.gpgsign=false', '-c', 'tag.gpgsign=false',
      '-c', 'user.name=CI fixture', '-c', 'user.email=ci@example.com', ...args], { cwd, encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr); return result.stdout.trim();
  };
  git('init', '--initial-branch=main'); git('commit', '--allow-empty', '-m', 'fixture');
  const commit = git('rev-parse', 'HEAD'); git('tag', '-a', 'v1.2.3', '-m', 'annotated tag');
  const tag = git('rev-parse', 'refs/tags/v1.2.3'); assert.notEqual(tag, commit);
  assert.equal(checkedOutCommit(tag, cwd), commit); assert.equal(checkedOutCommit(commit, cwd), commit);
  git('commit', '--allow-empty', '-m', 'different source'); assert.throws(() => checkedOutCommit(tag, cwd), /Checkout does not match/);
  assert.throws(() => checkedOutCommit('--untrusted-option', cwd));
});

test('workflow signs main pushes and tags, excludes PRs, separates write permission and pins actions', () => {
  assert.deepEqual(Object.keys(workflow.on).sort(), ['push', 'workflow_dispatch']);
  assert.deepEqual(workflow.on.push, { branches: ['main'], tags: ['v*'] }); assert.equal(workflow.concurrency['cancel-in-progress'], false);
  assert.deepEqual(workflow.permissions, { contents: 'read' });
  assert.equal(workflow.jobs.build.permissions, undefined); assert.deepEqual(workflow.jobs.publish.permissions, { contents: 'write' });
  assert.equal(workflow.jobs.build['runs-on'], 'macos-15'); assert.match(workflow.jobs.build.environment, /needs.plan.outputs.environment/);
  assert.deepEqual(workflow.jobs.publish.needs, ['plan', 'build']);
  for (const job of Object.values(workflow.jobs)) for (const step of job.steps) if (step.uses) {
    assert.match(step.uses, /^actions\/[a-z-]+(?:\/(?:restore|save))?@[a-f0-9]{40}$/);
    if (step.uses.startsWith('actions/checkout@')) { assert.equal(step.with['persist-credentials'], false); assert.equal(step.with.ref, '${{ github.sha }}'); }
    if (step.uses.startsWith('actions/upload-artifact@')) assert.equal(step.with.path, 'release-assets/*');
    if (step.uses.startsWith('actions/cache')) assert.doesNotMatch(step.with.path, /signing|build-profile|entry\/build|^~\/$/);
  }
  const cleanup = workflow.jobs.build.steps.at(-1); assert.equal(cleanup.if, 'always()'); assert.match(cleanup.run, /agentgo-signing/);
  assert.ok(workflow.jobs.build.steps.some(step => step.run?.includes('scripts/ci/artifact.mjs')));
  assert.ok(workflow.jobs.publish.steps.some(step => step.run === 'node scripts/ci/publish-release.mjs'));
  assert.equal(workflow.concurrency.group, "agentgo-release-${{ startsWith(github.ref, 'refs/tags/v') && github.ref || 'prerelease' }}");
  assert.doesNotMatch(JSON.stringify(workflow), /publish-runtime|runtime-assets|RUNTIME_GITHUB_TOKEN|CNB_RELEASE_TOKEN/);
  assert.ok(workflow.jobs.build.steps.some(step => step.run?.includes('scripts/prepare-agent-runtime.mjs')));
  assert.ok(workflow.jobs.build.steps.some(step => step.run?.includes('tests/ssh/build-probe.mjs')));
  assert.doesNotMatch(JSON.stringify(workflow), /--compile-only|pull_request_target/);
});

test('SDK source requires HTTPS and an exact digest; file hashing detects changes', async t => {
  validateSdkSource('https://example.org/tools.zip', 'a'.repeat(64));
  for (const url of ['http://example.org/tools.zip', 'https://user:pass@example.org/tools.zip', 'https://example.org/#fragment', 'bad'])
    assert.throws(() => validateSdkSource(url, 'a'.repeat(64)));
  assert.throws(() => validateSdkSource('https://example.org/', 'latest'));
  const file = path.join(temporary(t), 'archive'); fs.writeFileSync(file, 'first'); const digest = await fileSha256(file);
  fs.writeFileSync(file, 'modified'); assert.notEqual(await fileSha256(file), digest);
});

test('mirrored split CLT archives are merged before the digest check', async t => {
  validateSdkSource('https://example.org/ohos-sdk-mac-arm64.zip.aa', 'a'.repeat(64));
  assert.deepEqual(splitSourceUrl('https://example.org/ohos-sdk-mac-arm64.zip.aa'),
    ['https://example.org/ohos-sdk-mac-arm64.zip.aa', 'https://example.org/ohos-sdk-mac-arm64.zip.ab']);
  assert.deepEqual(splitSourceUrl('https://example.org/commandline-tools-mac-arm64-26.0.0.851.zip'),
    ['https://example.org/commandline-tools-mac-arm64-26.0.0.851.zip']);
  const dir = temporary(t);
  const parts = ['aa', 'ab'].map((suffix, index) => { const file = path.join(dir, 'part.' + suffix); fs.writeFileSync(file, 'chunk-' + index); return file; });
  const merged = path.join(dir, 'merged.zip'), expected = path.join(dir, 'expected.zip');
  fs.writeFileSync(expected, 'chunk-0chunk-1');
  await mergeArchiveParts(parts, merged);
  assert.equal(await fileSha256(merged), await fileSha256(expected));
});

function signingFixture(t) {
  const dir = temporary(t), config = { name: 'dev', type: 'HarmonyOS', material: { storeFile: 'private/store.p12', certpath: 'cert.cer',
    profile: 'debug.p7b', keyAlias: 'test-alias', storePassword: 'ab'.repeat(32), keyPassword: 'cd'.repeat(32), signAlg: 'SHA256withECDSA' } };
  for (const name of ['private/store.p12', 'cert.cer', 'debug.p7b', 'private/material/fd/a/part', 'private/material/fd/b/part',
    'private/material/fd/c/part', 'private/material/ac/part', 'private/material/ce/part']) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true }); fs.writeFileSync(path.join(dir, name), 'synthetic-' + name);
  }
  const profile = { app: { products: [{ name: 'dev', signingConfig: 'dev' }], signingConfigs: [config] } };
  return { dir, profile, config, text: packSigning(profile, 'dev', dir) };
}

test('signing export preserves the encrypted passwords and all companion material with private staging permissions', t => {
  const h = signingFixture(t), bundle = validateSigningBundle(h.text), directory = path.join(h.dir, 'staging');
  assert.equal(bundle.storePassword, h.config.material.storePassword); assert.equal(Object.keys(bundle.files).length, 8);
  const config = stageSigning(bundle, directory); assert.equal(config.material.keyAlias, 'test-alias');
  assert.equal(fs.statSync(directory).mode & 0o777, 0o700);
  for (const name of Object.keys(bundle.files)) { assert.equal(fs.statSync(path.join(directory, name)).mode & 0o777, 0o600); }
  assert.equal(fs.readFileSync(config.material.storeFile, 'utf8'), 'synthetic-private/store.p12');
  assert.throws(() => stageSigning(bundle, directory));
});

test('malformed signing bundles, traversal, symlinks, unsupported signing and missing material are rejected', t => {
  const h = signingFixture(t), original = JSON.parse(h.text);
  for (const name of ['../outside', '/absolute', 'material/fd/../../outside', 'material/./file']) {
    assert.throws(() => validateSigningBundle(JSON.stringify({ ...original, files: { ...original.files, [name]: 'YQ==' } })));
  }
  assert.throws(() => validateSigningBundle('bad')); assert.throws(() => validateSigningBundle(' '.repeat(49153)));
  assert.throws(() => validateSigningBundle(JSON.stringify({ ...original, keyPassword: 'plaintext' })));
  const missing = structuredClone(original); delete missing.files['material/ce/part']; assert.throws(() => validateSigningBundle(JSON.stringify(missing)));
  const malformed = structuredClone(original); malformed.files['profile.p7b'] = 'not-base64'; assert.throws(() => validateSigningBundle(JSON.stringify(malformed)));
  h.config.material.signAlg = 'unknown'; assert.throws(() => packSigning(h.profile, 'dev', h.dir)); h.config.material.signAlg = 'SHA256withECDSA';
  fs.unlinkSync(path.join(h.dir, 'cert.cer')); fs.symlinkSync('debug.p7b', path.join(h.dir, 'cert.cer'));
  assert.throws(() => packSigning(h.profile, 'dev', h.dir), /regular file/);
});

test('debug and release profiles cannot be mixed and expired profiles never reach a build', () => {
  const profile = { type: 'debug', 'bundle-info': { 'bundle-name': plan().bundle }, validity: { 'not-after': 200 } };
  validateProvision(profile, plan(), 100_000);
  assert.throws(() => validateProvision(profile, tagged(), 100_000)); assert.throws(() => validateProvision(profile, plan(), 200_000));
  assert.throws(() => validateProvision({ ...profile, validity: undefined }, plan(), 0));
  assert.throws(() => validateProvision({ ...profile, validity: { 'not-after': Infinity } }, plan(), 0));
  assert.throws(() => validateProvision({ ...profile, validity: { 'not-after': 200, 'not-before': 150 } }, plan(), 100_000));
  validateProvision({ ...profile, type: 'release', 'bundle-info': { 'bundle-name': tagged().bundle } }, tagged(), 100_000);
});

test('SDK password decoder runs without loading Hvigor and redacts low-level error details', t => {
  const file = path.join(temporary(t), 'decoder.js');
  fs.writeFileSync(file, `const logger = require('./log/ohos-logger.js').OhosLogger.getLogger('Decipher');
    const { Buffer } = require('buffer');
    exports.DecipherUtil = { decryptPwd(directory, ciphertext, field) {
      if (field === 'invalid') logger.printErrorExit('invalid', ['must-not-leak']);
      if (field === 'crypto-error') throw Error('must-not-leak');
      return Buffer.from(ciphertext, 'hex').toString('utf8');
    } };`);
  const decode = loadPasswordDecoder(file);
  assert.equal(decode('/fixture', Buffer.from('synthetic-password').toString('hex'), 'storePassword'), 'synthetic-password');
  for (const field of ['invalid', 'crypto-error']) assert.throws(() => decode('/fixture', '00', field),
    error => /Cannot decrypt/.test(error.message) && !error.message.includes('must-not-leak'));
  fs.writeFileSync(file, `require('@ohos/hvigor');`); assert.throws(() => loadPasswordDecoder(file), /Unsupported SDK/);
});

function assets(t, p = plan()) {
  const dir = temporary(t), name = p.assetBase + '.hap', bytes = Buffer.from('synthetic publisher payload, not a device-installable HAP');
  const digest = createHash('sha256').update(bytes).digest('hex'); fs.writeFileSync(path.join(dir, name), bytes);
  fs.writeFileSync(path.join(dir, p.assetBase + '.sha256'), `${digest}  ${name}\n`);
  fs.writeFileSync(path.join(dir, p.assetBase + '.json'), JSON.stringify({ ...p, file: name, bytes: bytes.length, sha256: digest, signatureVerified: true }));
  return dir;
}

test('artifact collection validates embedded identity and invokes signature verification before copying anything', async t => {
  const dir = temporary(t), p = plan(), build = path.join(dir, 'entry/build/dev/outputs/dev'), output = path.join(dir, 'assets');
  fs.mkdirSync(build, { recursive: true });
  const manifest = { app: { bundleName: p.bundle, debug: true, versionName: p.versionName, versionCode: p.versionCode }, module: { name: 'entry' } };
  validateManifest(manifest, p);
  for (const change of [{ bundleName: tagged().bundle }, { debug: false }, { versionName: 'wrong' }, { versionCode: 1 }])
    assert.throws(() => validateManifest({ ...manifest, app: { ...manifest.app, ...change } }, p));
  fs.writeFileSync(path.join(build, 'module.json'), JSON.stringify(manifest));
  assert.equal(spawnSync('zip', ['-q', 'entry-dev-signed.hap', 'module.json'], { cwd: build }).status, 0);
  await assert.rejects(collectArtifact(p, dir, output, async () => { throw Error('bad signature'); }), /bad signature/);
  assert.equal(fs.existsSync(output), false);
  let verified = false; await collectArtifact(p, dir, output, async () => { verified = true; }); assert.equal(verified, true);
  assert.equal((await validateAssets(output, p)).length, 3);
});

test('publication rejects tampered payloads, wrong build provenance, symlinks and accidental secret files', async t => {
  const p = plan(), dir = assets(t, p);
  fs.writeFileSync(path.join(dir, 'build-profile.json5'), '{}'); await assert.rejects(validateAssets(dir, p)); fs.unlinkSync(path.join(dir, 'build-profile.json5'));
  await assert.rejects(validateAssets(dir, { ...p, sha: 'b'.repeat(40) }), /provenance/);
  const hap = path.join(dir, p.assetBase + '.hap'), original = fs.readFileSync(hap);
  fs.appendFileSync(hap, 'tampered'); await assert.rejects(validateAssets(dir, p), /checksum/); fs.writeFileSync(hap, original);
  const outside = path.join(temporary(t), 'outside.hap');
  fs.renameSync(hap, outside);
  fs.symlinkSync(outside, hap); await assert.rejects(validateAssets(dir, p), /regular/);
});

function apiFixture(p, previous = true) {
  const marker = '<!-- agentgo-release-workflow -->';
  let release = previous ? { id: 1, tag_name: p.tag, prerelease: p.preview, draft: false, body: marker + '\nold release', name: 'old' } : null;
  let ref = p.preview ? previous ? { object: { type: 'commit', sha: 'b'.repeat(40) } } : null : { object: { type: 'commit', sha: p.sha } };
  let list = previous ? [{ id: 10, name: 'AgentGo-dev-100-1-bbbbbbbb.hap' }, { id: 11, name: 'user-note.txt' }] : [];
  const calls = []; let next = 20;
  const h = { calls, fail: () => false, get release() { return release; }, set release(value) { release = value; }, get ref() { return ref; }, set ref(value) { ref = value; }, get assets() { return list; } };
  h.api = async (method, route, data, file) => {
    calls.push({ method, route, data, file }); if (h.fail(method, route)) throw Error('simulated API failure');
    if (method === 'GET' && route.startsWith('/releases/tags/')) return release?.draft ? null : release && { ...release };
    if (method === 'GET' && route.startsWith('/releases?')) return release ? [{ ...release }] : [];
    if (method === 'GET' && route.startsWith('/git/ref/')) return ref && structuredClone(ref);
    if (method === 'GET' && route.startsWith('/git/tags/')) return { object: { type: 'commit', sha: p.sha } };
    if (method === 'POST' && route === '/releases') { release = { ...data, id: 1 }; return { ...release }; }
    if (method === 'GET' && route.startsWith('/releases/1/assets?')) return list.map(item => ({ ...item }));
    if (method === 'POST' && route.startsWith('/releases/1/assets?')) { const item = { id: next++, name: new URL('https://example.org' + route).searchParams.get('name') }; list.push(item); return item; }
    if (method === 'DELETE' && route.startsWith('/releases/assets/')) { list = list.filter(item => item.id !== Number(route.split('/').at(-1))); return null; }
    if (method === 'PATCH' && route === '/releases/1') { release = { ...release, ...data }; return { ...release }; }
    if (method === 'PATCH' && route.startsWith('/git/refs/tags/') || method === 'POST' && route === '/git/refs') { ref = { object: { type: 'commit', sha: data.sha } }; return ref; }
    assert.fail(method + ' ' + route);
  };
  return h;
}
const publish = (h, p, directory) => publishRelease({ api: h.api, plan: p, directory, repository: 'owner/repo' });

test('rolling prerelease uploads completely before moving its tag and removing only older generated assets', async t => {
  const p = plan(), dir = assets(t, p), h = apiFixture(p);
  await publish(h, p, dir);
  assert.equal(h.release.draft, false); assert.equal(h.release.prerelease, true); assert.equal(h.release.make_latest, 'false');
  assert.equal(h.ref.object.sha, p.sha); assert.equal(h.assets.length, 4); assert.ok(h.assets.some(asset => asset.name === 'user-note.txt'));
  const operations = h.calls.map(call => call.method + ' ' + call.route);
  const move = operations.findIndex(value => value.startsWith('PATCH /git/refs'));
  assert.equal(h.calls.slice(0, move).filter(call => call.method === 'POST' && call.file).length, 3);
  const publishIndex = operations.indexOf('PATCH /releases/1');
  assert.ok(operations.findIndex(value => value.startsWith('DELETE')) > publishIndex);
});

test('failed upload keeps the last successful prerelease, assets and tag untouched', async t => {
  const p = plan(), dir = assets(t, p), h = apiFixture(p); const before = structuredClone({ release: h.release, assets: h.assets, ref: h.ref });
  h.fail = (method, route) => method === 'POST' && route.endsWith('.json');
  await assert.rejects(publish(h, p, dir), /simulated/);
  assert.deepEqual({ release: h.release, assets: h.assets, ref: h.ref }, before);
});

test('first manual publication creates one draft, then publishes it and creates the reserved tag', async t => {
  const p = plan(), h = apiFixture(p, false); await publish(h, p, assets(t, p));
  assert.equal(h.calls.filter(call => call.method === 'POST' && call.route === '/releases').length, 1);
  assert.equal(h.release.tag_name, 'prerelease'); assert.equal(h.release.draft, false); assert.equal(h.ref.object.sha, p.sha);
});

test('version releases verify both lightweight and annotated tags and never move or overwrite version tags', async t => {
  for (const annotated of [false, true]) {
    const p = tagged(), h = apiFixture(p, false), dir = assets(t, p);
    if (annotated) h.ref = { object: { type: 'tag', sha: 'c'.repeat(40) } };
    await publish(h, p, dir); assert.equal(h.release.prerelease, false); assert.equal(h.release.draft, false);
    assert.ok(!h.calls.some(call => call.method !== 'GET' && call.route.startsWith('/git/')));
    await assert.rejects(publish(h, p, dir), /already published/);
  }
});

test('deleted/moved tags, unrelated releases and reserved manual tags fail closed', async t => {
  const p = tagged();
  for (const ref of [null, { object: { type: 'commit', sha: 'b'.repeat(40) } }]) {
    const h = apiFixture(p, false); h.ref = ref; await assert.rejects(publish(h, p, assets(t, p)), /deleted or moved/);
    assert.ok(!h.calls.some(call => call.method !== 'GET'));
  }
  const manual = plan(), owned = apiFixture(manual); owned.release.body = 'Maintainer release';
  await assert.rejects(publish(owned, manual, assets(t, manual)), /not owned/);
  const reserved = apiFixture(manual, false); reserved.ref = { object: { type: 'commit', sha } };
  await assert.rejects(publish(reserved, manual, assets(t, manual)), /Reserved/);
});

test('uncertain publication leaves all payloads available rather than deleting a possibly published HAP', async t => {
  const p = plan(), h = apiFixture(p); h.fail = (method, route) => method === 'PATCH' && route === '/releases/1';
  await assert.rejects(publish(h, p, assets(t, p)), /simulated/);
  assert.equal(h.assets.length, 5); assert.ok(!h.calls.some(call => call.method === 'DELETE'));
});

test('GitHub API errors omit response bodies and credentials, and redirects are forbidden', async () => {
  let options;
  const api = githubApi('owner/repo', 'do-not-log-token', async (_url, input) => { options = input; return { ok: false, status: 403 }; });
  await assert.rejects(api('POST', '/releases', {}), error => /HTTP 403/.test(error.message) && !error.message.includes('do-not-log-token'));
  assert.equal(options.redirect, 'error'); assert.equal(options.headers.Authorization, 'Bearer do-not-log-token');
  assert.throws(() => githubApi('bad/repo/route', 'token'));
});

test('version releases take their notes from CHANGELOG.md and refuse a missing section', async t => {
  const text = '# Log\n\n## [未发布]\n\n## [1.2.3] - 2026-01-02\n\n### 修复\n\n- 一项修复\n\n## [1.2.2] - 2026-01-01\n\n旧版本\n';
  assert.equal(changelogSection(text, '1.2.3'), '### 修复\n\n- 一项修复');
  assert.equal(changelogSection(text, '1.2.2'), '旧版本');
  assert.throws(() => changelogSection(text, '1.2.4'), /缺少 1.2.4/);
  assert.throws(() => changelogSection(text, '1.2'), /缺少/);
  assert.throws(() => changelogSection('## [1.2.3] - 2026-01-02\n\n## [1.2.2] - 2026-01-01\n', '1.2.3'), /为空/);
  assert.equal(releaseNotes(plan()), '');
  const app = JSON.parse(fs.readFileSync(new URL('../../AppScope/app.json5', import.meta.url), 'utf8')).app;
  assert.ok(changelogSection(fs.readFileSync(new URL('../../CHANGELOG.md', import.meta.url), 'utf8'), app.versionName), 'the source version has release notes');
  const p = tagged(), dir = assets(t, p), h = apiFixture(p, false);
  await publishRelease({ api: h.api, plan: p, directory: dir, repository: 'owner/repo', notes: '### 修复\n\n- 一项修复' });
  assert.match(h.release.body, /### 修复\n\n- 一项修复/);
});
