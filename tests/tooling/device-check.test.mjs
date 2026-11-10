import test from 'node:test';
import assert from 'node:assert/strict';
import { parseArgs, layoutNodes, appErrors, SETTINGS_PAGES } from '../../scripts/device-check.mjs';

test('device check requires a target and keeps reports outside the repository by default', () => {
  assert.throws(() => parseArgs([]), /--target/);
  assert.throws(() => parseArgs(['--target']), /incomplete/);
  const options = parseArgs(['--target', '192.168.1.2:5555', '--no-connection']);
  assert.equal(options.connection, false); assert.equal(options.bundle, 'com.nervlet.agentgo.dev');
  assert.ok(!options.out.startsWith(process.cwd()));
  assert.ok(SETTINGS_PAGES.includes('network') && !SETTINGS_PAGES.includes('about'));
});
test('layout parsing taps the center of visible identified controls only', () => {
  const tree = { attributes: {}, children: [
    { attributes: { id: 'drawer-settings', bounds: '[10,20][110,60]' } },
    { attributes: { id: 'hidden', bounds: '[5,5][5,5]' } },
    { attributes: { bounds: '[0,0][9,9]' }, children: [{ attributes: { id: 'nested', text: 'x', bounds: '[0,0][2,4]' } }] }] };
  assert.deepEqual(layoutNodes(tree), [{ id: 'drawer-settings', text: '', x: 60, y: 40 }, { id: 'nested', text: 'x', x: 1, y: 2 }]);
});
test('log check groups this app\'s errors and fails only on crashes', () => {
  const log = ['11-09 22:23:20.225  7404  7404 E C03949/com.nervlet.agentgo.dev/AceSheet: radius 12 is not correct type',
    '11-09 22:23:20.725  7404  7404 E C03949/com.nervlet.agentgo.dev/AceSheet: radius 13 is not correct type',
    '11-09 22:23:21.000  7404  7404 I A00000/com.nervlet.agentgo.dev/App: fine',
    '11-09 22:23:21.000  1000  1000 E C01/other.app/x: unrelated'].join('\n');
  const result = appErrors(log, 'com.nervlet.agentgo.dev');
  assert.deepEqual(result.crashes, []); assert.equal(result.errors.length, 1); assert.equal(result.errors[0].count, 2);
  assert.equal(appErrors('E com.nervlet.agentgo.dev jscrash happened', 'com.nervlet.agentgo.dev').crashes.length, 1);
});
