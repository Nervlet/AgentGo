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
test('creating one folder opens it for explicit selection and blocks another creation while waiting', async () => {
  const calls = []; let finish;
  const state = new DirectoryPickerState({
    async directories(path) { calls.push(['read', path]); return result(path); },
    createDirectory(parent, name) { calls.push(['create', parent, name]); return new Promise(resolve => { finish = resolve; }); }
  }, () => {});
  await state.open('/work');
  const pending = state.create('project');
  assert.equal(selectableDirectory(state.view), false);
  assert.equal(await state.create('second'), false);
  await state.open('/other');
  finish('/work/project'); assert.equal(await pending, true);
  assert.deepEqual(calls, [['read', '/work'], ['create', '/work', 'project'], ['read', '/work/project']]);
  assert.equal(state.view.path, '/work/project');
  assert.equal(selectableDirectory(state.view), true);
});

test('failed create stays in the current folder and closing the picker ignores a late completion', async () => {
  let finish; const reads = [];
  const state = new DirectoryPickerState({
    async directories(path) { reads.push(path); return result(path); },
    async createDirectory(_parent, name) {
      if (name === 'duplicate') throw new Error('name exists');
      return new Promise(resolve => { finish = resolve; });
    }
  }, () => {});
  await state.open('/work');
  assert.equal(await state.create('duplicate'), false);
  assert.equal(state.view.path, '/work');
  assert.equal(state.view.createError, 'name exists');
  state.clearCreateError(); assert.equal(state.view.createError, '');
  const pending = state.create('another'); state.cancel();
  finish('/work/another'); assert.equal(await pending, false);
  assert.deepEqual(reads, ['/work']);
});

test('parent navigation terminates at root and project-unsupported control characters cannot be selected', () => {
  assert.equal(directoryParent('/'), '/'); assert.equal(directoryParent('/a'), '/');
  assert.equal(directoryParent('/a/b/'), '/a'); assert.equal(directoryParent('~/a'), '~');
  for (const path of ['/bad\npath', '/bad\rpath', '/bad\0path', 'relative']) assert.equal(selectableDirectory({ ...result(path), loading: false, error: '' }), false);
});
