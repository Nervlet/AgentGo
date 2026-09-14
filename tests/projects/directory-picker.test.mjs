import assert from 'node:assert/strict';
import test from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const { DirectoryPickerState, selectableDirectory, directoryParent } = loadEts('entry/src/main/ets/features/projects/model/DirectoryPickerState.ets');
const result = path => ({ path, entries: [], more: false });

test('directory browsing waits for a real readable path and allows an empty folder', async () => {
  let resolve; const changed = [];
  const state = new DirectoryPickerState({ directories: () => new Promise(r => resolve = r) }, view => changed.push(selectableDirectory(view)));
  const pending = state.open('~'); assert.equal(selectableDirectory(state.view), false);
  resolve(result('/home/dev')); await pending;
  assert.equal(selectableDirectory(state.view), true); assert.equal(state.view.path, '/home/dev'); assert.deepEqual(changed, [false, true]);
});
test('late navigation and closed picker results cannot replace the active selection', async () => {
  const pending = new Map(), changed = [];
  const state = new DirectoryPickerState({ directories: path => new Promise(r => pending.set(path, r)) }, view => changed.push(view.path));
  const a = state.open('/a'), b = state.open('/b'); pending.get('/b')(result('/b')); await b;
  pending.get('/a')(result('/a')); await a; assert.equal(state.view.path, '/b');
  const c = state.open('/c'); state.cancel(); const count = changed.length; pending.get('/c')(result('/c')); await c;
  assert.equal(changed.length, count);
});
test('failed reads clear selectable state and retry restores it', async () => {
  let fail = false;
  const state = new DirectoryPickerState({ async directories(path) { if (fail) throw Error('permission denied'); return result(path); } }, () => {});
  await state.open('/ok'); fail = true; await state.open('/restricted');
  assert.equal(selectableDirectory(state.view), false); assert.equal(state.view.error, 'permission denied');
  fail = false; await state.open(); assert.equal(state.view.path, '/restricted'); assert.equal(selectableDirectory(state.view), true);
});
test('pagination stays in the requested folder and resets when navigating', async () => {
  const calls = [];
  const state = new DirectoryPickerState({ async directories(path, limit) { calls.push([path, limit]); return result(path); } }, () => {});
  await state.open('/a'); await state.open('/a', true); await state.open('/b');
  assert.deepEqual(calls, [['/a', 500], ['/a', 1000], ['/b', 500]]);
});
test('parent navigation terminates at root and project-unsupported control characters cannot be selected', () => {
  assert.equal(directoryParent('/'), '/'); assert.equal(directoryParent('/a'), '/');
  assert.equal(directoryParent('/a/b/'), '/a'); assert.equal(directoryParent('~/a'), '~');
  for (const path of ['/bad\npath', '/bad\rpath', '/bad\0path', 'relative']) assert.equal(selectableDirectory({ ...result(path), loading: false, error: '' }), false);
});
