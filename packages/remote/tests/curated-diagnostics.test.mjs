import test from 'node:test';
import assert from 'node:assert/strict';
import { curatedErrorCode, curatedErrorMessage, curatedFailure } from '../src/curated-diagnostics.mjs';

test('curated failures classify known technical causes without retaining messages or command output', () => {
  const cases = [
    [{ code: 'ECONNRESET', message: 'private host' }, 'download-browser', 'PLUGIN_NETWORK_FAILED'],
    [{ cause: { code: 'ENOTFOUND' } }, 'prepare', 'PLUGIN_NETWORK_FAILED'],
    [{ name: 'TimeoutError' }, 'prepare', 'PLUGIN_NETWORK_FAILED'],
    [{ code: 'ENOSPC' }, 'files', 'PLUGIN_STORAGE_FULL'],
    [{ code: 'EPERM' }, 'files', 'PLUGIN_PERMISSION_FAILED'],
    [{ code: 'ENOENT' }, 'extract-browser', 'PLUGIN_COMMAND_MISSING'],
    [{ code: 'ENOENT' }, 'files', 'PLUGIN_RESOURCE_MISSING'],
    [Error('PLUGIN_INTEGRITY_FAILED'), 'download-browser', 'PLUGIN_INTEGRITY_FAILED'],
    [Object.assign(Error('DEPENDENCY_INSTALL_FAILED'), { diagnostic: 'token secret /private/path' }), 'dependencies', 'DEPENDENCY_INSTALL_FAILED'],
    [Error('unknown private host token password'), 'verify', 'PLUGIN_OPERATION_FAILED']
  ];
  for (const [error, stage, code] of cases) {
    const record = curatedFailure(error, stage);
    assert.equal(curatedErrorCode(error, stage), code); assert.equal(record.code, code); assert.equal(record.stage, stage);
    assert.deepEqual(Object.keys(record).sort(), ['code', 'id', 'occurredAt', 'platform', 'stage']);
    assert.match(record.id, /^[0-9a-f-]{36}$/); assert.ok(record.occurredAt > 0);
    assert.equal(JSON.stringify(record).includes('private'), false); assert.equal(curatedErrorMessage(error, stage).includes('private'), false);
    assert.ok(curatedErrorMessage(error, stage).includes(code));
  }
});

test('unrecognized stages are never persisted and separate real failures have distinct IDs', () => {
  const one = curatedFailure(Error('private'), '/home/private/path'), two = curatedFailure(Error('private'));
  assert.equal(one.stage, 'prepare'); assert.equal(one.code, 'PLUGIN_OPERATION_FAILED'); assert.notEqual(one.id, two.id);
});
