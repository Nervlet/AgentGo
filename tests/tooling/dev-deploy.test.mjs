import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { baselineMatches, deploymentInputs, digest, parseDeployArguments, planDeployment } from '../../scripts/dev-deploy-plan.mjs';

const component = 'entry/src/main/ets/shared/components/Example.ets';
const source = 'import { M } from "../Metrics";\n@Component\nexport struct Example {\n  @Prop label: string = "";\n  build() {\n    Text(this.label).opacity(1)\n  }\n}\n';

test('compatible UI body edits use patches; structural, new-file and non-UI edits require a baseline', () => {
  const old = { [component]: digest(source) };
  const plan = changed => planDeployment(old, { [component]: digest(changed) }, () => source, () => changed);
  assert.equal(plan(source.replace('opacity(1)', 'opacity(0.5)')).mode, 'hot');
  assert.equal(plan(source.replace('@Prop label', '@State label')).mode, 'full');
  assert.equal(plan(source.replace('../Metrics', '../Other')).mode, 'full');
  const multiline = source.replace('import { M } from "../Metrics";', 'import {\n  M\n} from "../Metrics";');
  assert.equal(planDeployment({ [component]: digest(multiline) }, { [component]: 'changed' },
    () => multiline, () => multiline.replace('../Metrics', '../Other')).mode, 'full');
  assert.equal(plan(source.replace('  build()', '  private value: number = 1;\n  build()')).mode, 'full');
  assert.equal(planDeployment({}, old).mode, 'full');
  assert.equal(planDeployment(old, {}).mode, 'full');
  assert.equal(planDeployment(old, old).mode, 'unchanged');
  assert.equal(planDeployment(undefined, old).mode, 'full');
  assert.equal(planDeployment(old, { [component]: 'changed' }, () => 'corrupt cache', () => source).mode, 'full');
  assert.equal(planDeployment(old, { [component]: 'changed' }, () => { throw new Error('missing cache'); }, () => source).mode, 'full');
  for (const file of ['entry/src/main/resources/base/element/string.json', 'entry/src/main/ets/pages/Index.ets',
    'entry/src/main/cpp/main.cpp', '#configuration']) {
    assert.equal(planDeployment({ ...old, [file]: 'a' }, { ...old, [file]: 'b' }).mode, 'full');
  }
});

test('external installs and application version changes invalidate the device baseline', () => {
  const installed = { updateTime: 100, versionCode: 1, uid: 200 };
  const state = { schema: 1, installed };
  assert.equal(baselineMatches(state, installed), true);
  for (const key of Object.keys(installed)) assert.equal(baselineMatches(state, { ...installed, [key]: 300 }), false);
  assert.equal(baselineMatches(undefined, installed), false);
  assert.equal(baselineMatches({ ...state, schema: 2 }, installed), false);
  assert.equal(baselineMatches({ schema: 1 }, {}), false);
});

test('ignored embedded assets participate in invalidation; test-only and docs edits do not', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-deploy-inputs-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const asset = 'entry/src/main/resources/rawfile/remote/runtime.tar.xz';
  for (const file of [asset, 'AppScope/app.json5', 'packages/remote/server.js', 'tests/example.test.mjs', 'README.md']) {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), 'original');
  }
  const files = ['AppScope/app.json5', 'packages/remote/server.js', 'tests/example.test.mjs', 'README.md'];
  const before = deploymentInputs(root, files);
  fs.writeFileSync(path.join(root, 'README.md'), 'changed');
  fs.writeFileSync(path.join(root, 'tests/example.test.mjs'), 'changed');
  assert.deepEqual(deploymentInputs(root, files), before);
  fs.writeFileSync(path.join(root, asset), 'changed');
  assert.notEqual(deploymentInputs(root, files)[asset], before[asset]);
  assert.ok(before['packages/remote/server.js']);
});

test('deployment requires an explicit device and cannot select a stable product', () => {
  assert.deepEqual(parseDeployArguments(['--target', '192.168.1.46:46587']),
    { target: '192.168.1.46:46587', full: false, stop: false });
  for (const args of [[], ['--target'], ['--target', '--full'], ['--target', 'device;touch'],
    ['--target', 'device', '--product', 'default'], ['--target', 'device', '--full', '--stop']]) {
    assert.throws(() => parseDeployArguments(args));
  }
});
